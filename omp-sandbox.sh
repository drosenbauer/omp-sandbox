#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# omp-sandbox — launch an OMP session inside a Docker sandbox
#
# Usage:
#   omp-sandbox <dir>           Mount <dir>, open OMP there
#   omp-sandbox <dir> <subdir>  Mount <dir>, open OMP in <dir>/<subdir>
#
# Required env var:
#   SANDBOX_HOME_MOUNT_PATH   Host path to persistent sandbox home, mounted
#                             at /home/bun in every container
#
# Optional env var:
#   OLLAMA_BASE_URL   In-container Ollama endpoint for locally hosted models
#                     (default: http://host.docker.internal:11434; see README)
#   OMP_DOCKER_BROKER_CONFIG  Allowlist for docker-broker-mcp; enables the
#                             broker sidecar when set (see README)
#   OMP_DOCKER_BROKER_DIR     docker-broker-mcp checkout
#                             (default: ~/code/docker-broker-mcp)
# ---------------------------------------------------------------------------

ARG1="${1:-}"
ARG2="${2:-}"

if [ -z "$ARG1" ]; then
  echo "Usage: omp-sandbox <dir> [subdir]"
  echo ""
  echo "  omp-sandbox /path/to/myproject"
  echo "      Mount myproject at /workspace/project and open OMP there."
  echo ""
  echo "  omp-sandbox /path/to/projects myproject"
  echo "      Mount projects dir at /workspace/projects and open OMP in"
  echo "      /workspace/projects/myproject."
  exit 1
fi

DOCKER_SANDBOX_HOME="${SANDBOX_HOME_MOUNT_PATH:-}"
if [ -z "$DOCKER_SANDBOX_HOME" ]; then
  echo "Error: SANDBOX_HOME_MOUNT_PATH is not set."
  echo ""
  echo "Add this to your ~/.zshrc or ~/.bashrc and reload:"
  echo '  export SANDBOX_HOME_MOUNT_PATH="$HOME/.omp-sandbox-home"'
  exit 1
fi

if [ ! -d "$ARG1" ]; then
  echo "Error: Directory not found: $ARG1"
  exit 1
fi

mkdir -p "$DOCKER_SANDBOX_HOME"
chmod 700 "$DOCKER_SANDBOX_HOME"
SANDBOX_HOME_ABS="$(cd "$DOCKER_SANDBOX_HOME" && pwd)"

if [ -n "$ARG2" ]; then
  if [ ! -d "$ARG1/$ARG2" ]; then
    echo "Error: Subdir '$ARG2' not found inside: $ARG1"
    echo ""
    echo "Available:"
    ls -1 "$ARG1"
    exit 1
  fi
  MOUNT_SRC="$(cd "$ARG1" && pwd)"
  MOUNT_DST="/workspace/projects"
  WORKDIR="/workspace/projects/$ARG2"
  CONTAINER_LABEL="$(basename "$ARG2")"
else
  MOUNT_SRC="$(cd "$ARG1" && pwd)"
  MOUNT_DST="/workspace/project"
  WORKDIR="/workspace/project"
  CONTAINER_LABEL="$(basename "$ARG1")"
fi

CONTAINER_NAME="omp-${CONTAINER_LABEL}-$$"

# ---------------------------------------------------------------------------
# Optional Docker broker (docker-broker-mcp). When OMP_DOCKER_BROKER_CONFIG
# points at an allowlist file, start a broker sidecar for this session and
# give the agent its URL and token. The agent can then start containers from
# that allowlist only, over MCP. Without it, the agent has no Docker access.
# ---------------------------------------------------------------------------
BROKER_ARGS=()
BROKER_NETWORK=""
if [ -n "${OMP_DOCKER_BROKER_CONFIG:-}" ]; then
  BROKER_SIDECAR="${OMP_DOCKER_BROKER_DIR:-$HOME/code/docker-broker-mcp}/bin/broker-sidecar.sh"
  if [ ! -x "$BROKER_SIDECAR" ]; then
    echo "Error: OMP_DOCKER_BROKER_CONFIG is set but $BROKER_SIDECAR isn't there."
    echo "Set OMP_DOCKER_BROKER_DIR to your docker-broker-mcp checkout."
    exit 1
  fi
  BROKER_SESSION="omp$$-$(printf '%s' "$CONTAINER_LABEL" | tr -c 'a-zA-Z0-9_.-' '-' | cut -c1-30)"
  BROKER_OUT="$("$BROKER_SIDECAR" up "$BROKER_SESSION" "$OMP_DOCKER_BROKER_CONFIG" "$CONTAINER_NAME")"
  # Stopping the broker removes every container it started for this session.
  trap '"$BROKER_SIDECAR" down "$BROKER_SESSION" >/dev/null 2>&1 || true' EXIT
  while IFS='=' read -r key value; do
    case "$key" in
      DOCKER_BROKER_NETWORK) BROKER_NETWORK="$value" ;;
      DOCKER_BROKER_URL) BROKER_ARGS+=(-e "DOCKER_BROKER_URL=$value") ;;
      DOCKER_BROKER_TOKEN) BROKER_ARGS+=(-e "DOCKER_BROKER_TOKEN=$value") ;;
    esac
  done <<<"$BROKER_OUT"
fi

# Created first, then started, so it can join the broker's control network
# in addition to the default bridge before OMP runs.
docker create --rm -it \
  --name "$CONTAINER_NAME" \
  --workdir "$WORKDIR" \
  --mount "type=bind,src=${MOUNT_SRC},dst=${MOUNT_DST}" \
  --mount "type=bind,src=${SANDBOX_HOME_ABS},dst=/home/bun" \
  --add-host=host.docker.internal:host-gateway \
  --security-opt=no-new-privileges \
  --cap-drop=ALL \
  --pids-limit=2048 \
  --memory=16g \
  --cpus=6 \
  -e "TERM=${TERM:-xterm-256color}" \
  -e "COLORTERM=${COLORTERM:-truecolor}" \
  -e FORCE_COLOR=1 \
  -e "OPENAI_API_KEY=${OPENAI_API_KEY:-}" \
  -e "ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:-}" \
  -e "GOOGLE_API_KEY=${GOOGLE_API_KEY:-}" \
  -e "OLLAMA_BASE_URL=${OLLAMA_BASE_URL:-http://host.docker.internal:11434}" \
  -e "LLAMA_CPP_BASE_URL=${LLAMA_CPP_BASE_URL:-http://host.docker.internal:9931}" \
  ${BROKER_ARGS[@]+"${BROKER_ARGS[@]}"} \
  omp-sandbox \
  omp >/dev/null

if [ -n "$BROKER_NETWORK" ]; then
  docker network connect "$BROKER_NETWORK" "$CONTAINER_NAME" || {
    docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1
    exit 1
  }
fi

docker start -ai "$CONTAINER_NAME"
