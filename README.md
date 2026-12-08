# OMP Sandbox

A shareable Docker sandbox for [Oh My Pi](https://ohmypi.ai). Clone and run one command to get isolated OMP environment with one persistent sandbox home.

## Usage

```bash
# Single project — mounts myproject at /workspace/project
omp-sandbox /path/to/myproject

# Projects root + subdir — mounts projects at /workspace/projects, opens in myproject
omp-sandbox ~/dev/projects myproject
```

OMP opens immediately. For a bash shell instead:

```bash
docker run --rm -it \
  --mount "type=bind,src=$SANDBOX_HOME_MOUNT_PATH,dst=/home/bun" \
  omp-sandbox bash
```

---

## Installation

```bash
git clone <repo-url> ~/omp-sandbox-repo
cd ~/omp-sandbox-repo
./install.sh
```

Before running the installer, download the Ghidra 12.2 release zip (`ghidra_12.2_PUBLIC_20261016.zip`) from the [Ghidra releases page](https://github.com/NationalSecurityAgency/ghidra/releases) into the repo directory. It's too large for git, so it's ignored. The build checks its SHA-256 against the value pinned in the `Dockerfile`; when you move to a new Ghidra release, update `GHIDRA_ZIP`, `GHIDRA_DIR` and `GHIDRA_SHA256` together.

The installer checks that Docker is installed and running, asks for a persistent sandbox home directory (default `~/.omp-sandbox-home`), builds the image, and writes `SANDBOX_HOME_MOUNT_PATH` plus the `omp-sandbox`, `omp-login` and `omp-update` aliases into your shell config. It refuses your real home directory and `/`.

Reload: `source ~/.zshrc`.

---

## What `SANDBOX_HOME_MOUNT_PATH` is

This host directory is mounted at `/home/bun` in every container. It contains all sandbox-user state:

```text
.omp/       OMP memory, sessions, login state, MCP config
.bun/       Bun package cache, global installs, plugins
.agents/    Ponytail, Caveman, and other installed agent skills
```

Do not point it at real laptop home. Use separate directory such as `~/dev/omp_container_mounts`.

Full example `.zshrc` block written by `install.sh`:

```bash
# >>> OMP Sandbox >>>
export SANDBOX_HOME_MOUNT_PATH=/Users/you/dev/omp_container_mounts
alias omp-sandbox=/Users/you/omp-sandbox-repo/omp-sandbox.sh
alias omp-login=/Users/you/omp-sandbox-repo/omp-login.sh
alias omp-update=/Users/you/omp-sandbox-repo/omp-update.sh
# <<< OMP Sandbox <<<
```

### Move from separate OMP and Bun mounts

Stop running sandboxes first. New mount expects OMP state at `$SANDBOX_HOME_MOUNT_PATH/.omp` and Bun data at `$SANDBOX_HOME_MOUNT_PATH/.bun`.

If current OMP home already is `~/dev/omp_container_mounts/.omp`, no OMP copy is needed. Otherwise:

```bash
OLD_OMP_HOME="$HOME/.omp-sandbox-home"
SANDBOX_HOME="$HOME/dev/omp_container_mounts"
mkdir -p "$SANDBOX_HOME/.omp"
rsync -a "$OLD_OMP_HOME/" "$SANDBOX_HOME/.omp/"
```

If current Bun path already is `~/dev/omp_container_mounts/.bun`, no Bun copy is needed. If Bun still uses `omp-sandbox-bun` Docker volume:

```bash
SANDBOX_HOME="$HOME/dev/omp_container_mounts"
mkdir -p "$SANDBOX_HOME/.bun"
docker run --rm \
  --mount type=volume,src=omp-sandbox-bun,dst=/from,readonly \
  --mount "type=bind,src=$SANDBOX_HOME/.bun,dst=/to" \
  omp-sandbox bash -c 'cp -a /from/. /to/'
```

Run `./install.sh`, enter `$SANDBOX_HOME`, reload shell, restart sandbox. On native Linux, sandbox-home directory must be writable by container's `bun` user.

---

## Copying existing MCP keys

If you already have MCP keys in `~/.omp/mcp-keys/` on the host:

```bash
mkdir -p "$SANDBOX_HOME_MOUNT_PATH/.omp/mcp-keys"
rsync -av --delete ~/.omp/mcp-keys/ "$SANDBOX_HOME_MOUNT_PATH/.omp/mcp-keys/"
chmod -R go-rwx "$SANDBOX_HOME_MOUNT_PATH/.omp"
```

If `mcp.json` references absolute host paths (e.g. `~/.omp/mcp-keys/...`), change them to `/home/bun/.omp/mcp-keys/...` in the sandbox copy.

---


## Updating OMP

OMP updates persist in `$SANDBOX_HOME_MOUNT_PATH/.bun`:

```bash
omp-update
```

This updates OMP only. To pick up new versions of the tools baked into the image, bump the pinned versions at the top of the `Dockerfile` and rerun `./install.sh`.


## Installing plugins

Plugins installed with `bun install -g` go into `/home/bun/.bun` and persist in sandbox home.

Spin up shell:

```bash
docker run --rm -it \
  --mount "type=bind,src=$SANDBOX_HOME_MOUNT_PATH,dst=/home/bun" \
  omp-sandbox bash
```

Then inside:

```bash
bun install -g @some/omp-plugin
```

Exit shell. Plugin is available in every subsequent `omp-sandbox` session.

---

## Using locally hosted Ollama models

`omp` treats a locally running Ollama server as a keyless model provider — no `/login` needed;
models just appear once Ollama answers. The connection runs in the **opposite direction** from
the OAuth bridging below: the container dials *out* to Ollama on the host, so no `-p` /
`--publish` is involved and nothing new is exposed by default.

**How it works:** every `omp-sandbox` container runs with
`--add-host=host.docker.internal:host-gateway`, so `host.docker.internal` always resolves to the
host machine (Docker Desktop on macOS/Windows already provides that name; the flag is what makes
it resolve on native Linux Docker too). What the container can reach there depends on the platform:

- **Docker Desktop (macOS/Windows):** connections to `host.docker.internal` are forwarded to the
  host's `127.0.0.1`. Ollama's default bind works as is. Don't rebind it to `0.0.0.0`; that only
  exposes it to your LAN.
- **Native Linux Docker:** the container arrives on the bridge interface, so a service bound to
  `127.0.0.1` is out of reach. Rebind Ollama beyond loopback and restart it:

```bash
# Linux (systemd)
sudo systemctl edit ollama
#   [Service]
#   Environment="OLLAMA_HOST=0.0.0.0:11434"
sudo systemctl daemon-reload && sudo systemctl restart ollama
```

Then launch as usual — no new flags to remember:

```bash
omp-sandbox ~/dev/myproject
```

Inside OMP, Ollama's discovered models are selectable right away with `/model`.

**Overriding the endpoint.** `omp-sandbox.sh` forwards `OLLAMA_BASE_URL` the same way it forwards
`OPENAI_API_KEY` and friends: left unset, it defaults to `http://host.docker.internal:11434`
inside the container. Export it on the host to point elsewhere instead — a non-default port, a
remote machine, an Ollama container on a shared Docker network:

```bash
export OLLAMA_BASE_URL="http://192.168.1.50:11434"
omp-sandbox ~/dev/myproject
```

**Security note (Linux).** `OLLAMA_HOST=0.0.0.0` binds every interface on the host, not just the
Docker bridge. Ollama's API has no auth by default, so anything on your LAN can reach it too. To
scope it down, bind Ollama to the bridge gateway IP instead (check it with
`docker network inspect bridge`, usually `172.17.0.1`) so only containers and the host itself can
reach it. Or firewall it: `sudo ufw allow in on docker0 to any port 11434 proto tcp`.

---

## Letting agents start containers (docker-broker-mcp)

The sandbox never gets the Docker socket. Instead, it can run a [docker-broker-mcp](https://github.com/drosenbauer/docker-broker-mcp/) sidecar for each session. The agent uses it over MCP to start containers, but only from templates in an allowlist you control. Containers run on isolated per-POC networks that the agent can reach. They have no internet access unless their template sets `internet: true`. Those containers get HTTP(S) access through a filtering proxy that refuses private, host and IPv6 destinations. Templates with a `files` block accept init files such as SQL or LDIF. The agent uploads them with `curl` to `$DOCKER_BROKER_URL` with `/mcp` replaced by `/files`, using `$DOCKER_BROKER_TOKEN`, then references the returned `file_id`. The agent is told to use only throwaway demo secrets and data.

1. Build the broker image and create an allowlist outside the sandbox home and your projects:

   ```bash
   cd ~/code/docker-broker-mcp
   docker build -t docker-broker-mcp .
   mkdir -p ~/.config/docker-broker
   cp config.example.yaml ~/.config/docker-broker/config.yaml
   ```

2. Turn it on in your shell config:

   ```bash
   export OMP_DOCKER_BROKER_CONFIG="$HOME/.config/docker-broker/config.yaml"
   # export OMP_DOCKER_BROKER_DIR="$HOME/code/docker-broker-mcp"   # if checked out elsewhere
   ```

3. Tell omp about the server in `$SANDBOX_HOME_MOUNT_PATH/.omp/agent/mcp.json`:

   ```json
   {
     "mcpServers": {
       "docker-broker": {
         "type": "http",
         "url": "${DOCKER_BROKER_URL}",
         "headers": { "Authorization": "Bearer ${DOCKER_BROKER_TOKEN}" },
         "timeout": 600000
       }
     }
   }
   ```

When `omp-sandbox` starts, it brings up a broker for the session and attaches the OMP container to the broker's private control network. It also passes in a per-session URL and token. When OMP exits, the broker is stopped, and every container and network it started is removed.

Emergency stop from the host, covering all sessions:

```bash
~/code/docker-broker-mcp/bin/broker-sidecar.sh all-stop
```

If `OMP_DOCKER_BROKER_CONFIG` is unset, no broker runs and the MCP entry above fails to connect. Remove the entry if you don't use the broker.

---

## Security model

Mounted into the container:
- Project dir(s) — read/write
- `SANDBOX_HOME_MOUNT_PATH` → `/home/bun` — read/write, persistent sandbox-only home

Not mounted: real laptop home, `~/.ssh`, `~/.config/gcloud`, `~/.aws`, Docker socket. With the optional broker, the agent can start allowlisted containers through MCP but still has no Docker socket (see "Letting agents start containers").

Caps dropped (`--cap-drop=ALL`), `--security-opt=no-new-privileges`, pids/memory/CPU limited. Override the limits with `OMP_SANDBOX_MEMORY` (default `16g`), `OMP_SANDBOX_CPUS` (default 6, capped at what Docker has) and `OMP_SANDBOX_PIDS` (default `2048`).

API keys (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`) are passed in only when they're exported on the host, and by name, so their values never appear on the `docker` command line. The agent can still read them inside the container, and the container has unrestricted outbound internet access.

**The agent can reach services on your host.** Every container gets `--add-host=host.docker.internal:host-gateway`, a route *out* to the host machine (used for reaching locally hosted Ollama; see "Using locally hosted Ollama models"). No inbound ports are published by default. What's reachable over that route depends on the platform:

- **Docker Desktop (macOS/Windows):** `host.docker.internal` is forwarded to the host's `127.0.0.1`, so the agent can reach **every service listening on your host's localhost**: local databases, dev servers, admin consoles, other tools' local APIs. Docker Desktop provides this name even without the flag, so dropping it doesn't close the path. Stop or add authentication to anything sensitive you run on localhost while a session is open.
- **Native Linux Docker:** only services bound beyond loopback (`0.0.0.0` or the bridge IP) are reachable.

---

## Browser OAuth login (Claude Pro/Max, ChatGPT, etc.)

Use `omp-login` instead of `omp-sandbox` when you need to authenticate a subscription provider. It bridges the OAuth callback port so the browser redirect reaches OMP directly — no second terminal, no paste needed.

```bash
# Default: Anthropic
omp-login

# Other providers
omp-login openai-codex
omp-login gemini-cli
```

Inside OMP, run `/login <provider>`. Approve in your browser — the callback hits OMP and login completes automatically. Credentials are saved to `/home/bun/.omp` and persist across sessions.

**How it works:** OMP's callback server binds to `127.0.0.1:<port>` (loopback). Docker's `-p` can only reach `0.0.0.0`. `omp-login.sh` runs `socat` inside the container to bridge `0.0.0.0:<port+1> → 127.0.0.1:<port>`, then publishes `127.0.0.1:<port>:<port+1>` so the host browser's redirect flows through. The port is published on the host's loopback only, so other machines on your network can't reach the callback.

Supported providers and their ports:

| Provider | Port |
|---|---|
| `anthropic` | 54545 |
| `openai-codex` | 1455 |
| `gemini-cli` | 8085 |
| `antigravity` | 51121 |
| `gitlab` | 8080 |
| `devin` | 59653 |

After logging in, exit and start your normal session with `omp-sandbox`.
