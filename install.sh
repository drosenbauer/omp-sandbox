#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$REPO_DIR/omp-sandbox.sh"

echo "=== OMP Sandbox Installer ==="
echo ""

# Check Docker is installed
if ! command -v docker &>/dev/null; then
  echo "Error: Docker not found in PATH."
  echo "Install Docker Desktop: https://www.docker.com/products/docker-desktop/"
  exit 1
fi

# Check Docker daemon is running
if ! docker info &>/dev/null; then
  echo "Error: Docker daemon is not running."
  echo "Start Docker Desktop and run this script again."
  exit 1
fi
echo "Docker: OK"
echo ""

# Prompt for persistent sandbox home directory
DEFAULT_SANDBOX_HOME="$HOME/.omp-sandbox-home"
echo "OMP, Bun, plugins, and agent skills store persistent data in a host"
echo "directory mounted as /home/bun in every container."
echo "Do NOT use your real home directory — keep sandbox state separate."
echo ""
printf "Sandbox home directory [%s]: " "$DEFAULT_SANDBOX_HOME"
read -r SANDBOX_HOME_INPUT || SANDBOX_HOME_INPUT=""
SANDBOX_HOME_INPUT="${SANDBOX_HOME_INPUT:-$DEFAULT_SANDBOX_HOME}"
# Expand leading ~ to $HOME (read does not perform tilde expansion)
SANDBOX_HOME_INPUT="${SANDBOX_HOME_INPUT/#\~/$HOME}"
mkdir -p "$SANDBOX_HOME_INPUT"
# Store an absolute path, and refuse locations that would hand the agent your
# real home directory or the whole disk.
SANDBOX_HOME_INPUT="$(cd "$SANDBOX_HOME_INPUT" && pwd -P)"
case "$SANDBOX_HOME_INPUT" in
  "/"|"$(cd "$HOME" && pwd -P)")
    echo "Error: $SANDBOX_HOME_INPUT can't be the sandbox home. Pick a separate directory."
    exit 1 ;;
esac
chmod 700 "$SANDBOX_HOME_INPUT"
echo "Using: $SANDBOX_HOME_INPUT"
echo ""

echo "[1/3] Building Docker image (omp-sandbox)..."
docker build -t omp-sandbox "$REPO_DIR"
echo "Done."
echo ""

echo "[2/3] Making launchers executable..."
chmod +x "$SCRIPT_PATH" "$REPO_DIR/omp-login.sh" "$REPO_DIR/omp-update.sh"
echo "Done."
echo ""

# Quote every value with %q so a path containing $, quotes or backticks is
# stored as text and never runs when the shell starts. Alias values are quoted
# twice because the shell parses them again when the alias expands.
q() { printf '%q' "$1"; }
SHELL_BLOCK="
# >>> OMP Sandbox >>>
export SANDBOX_HOME_MOUNT_PATH=$(q "$SANDBOX_HOME_INPUT")
alias omp-sandbox=$(q "$(q "$SCRIPT_PATH")")
alias omp-login=$(q "$(q "$REPO_DIR/omp-login.sh")")
alias omp-update=$(q "$(q "$REPO_DIR/omp-update.sh")")
# <<< OMP Sandbox <<<"

echo "[3/3] Writing shell integration..."
ADDED_TO=()
for RC in "$HOME/.zshrc" "$HOME/.bashrc"; do
  if [ -f "$RC" ]; then
    if grep -qF "# >>> OMP Sandbox >>>" "$RC"; then
      # Remove existing block, then rewrite with fresh values
      sed -i.bak '/# >>> OMP Sandbox >>>/,/# <<< OMP Sandbox <<</d' "$RC"
      rm -f "$RC.bak"
      printf '%s\n' "$SHELL_BLOCK" >> "$RC"
      echo "  $RC — updated."
    else
      printf '%s\n' "$SHELL_BLOCK" >> "$RC"
      echo "  $RC — added."
    fi
    ADDED_TO+=("$RC")
  fi
done
echo ""

echo "=== Installation complete ==="
echo ""

if [ ${#ADDED_TO[@]} -gt 0 ]; then
  echo "Next steps:"
  echo ""
  echo "  1. Reload your shell:"
  echo "       source ${ADDED_TO[0]}"
  echo ""
  echo "  2. Run:"
  echo '       omp-sandbox /path/to/myproject'
  echo '       omp-sandbox /path/to/projects myproject'
else
  echo "Neither ~/.zshrc nor ~/.bashrc found."
  echo "Add the following to your shell config manually:"
  echo ""
  printf '%s\n' "$SHELL_BLOCK"
fi
