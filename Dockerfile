# syntax=docker/dockerfile:1

# ---------------------------------------------------------------------------
# Pinned versions. Bump these deliberately; nothing below floats.
# ---------------------------------------------------------------------------
ARG NODE_IMAGE=node:24.23.0-trixie-slim
ARG UV_IMAGE=ghcr.io/astral-sh/uv:0.13.13

FROM ${NODE_IMAGE} AS node
FROM ${UV_IMAGE} AS uv

# oven/bun:1-debian (Bun 1.4.4, Debian 13 trixie), pinned by digest.
FROM oven/bun:1-debian@sha256:93d5032fe06d163427822dc1598f420363759bb18155c9cc90eb1be05a64a19e

ARG GHIDRA_ZIP=ghidra_12.2_PUBLIC_20261016.zip
ARG GHIDRA_DIR=ghidra_12.2_PUBLIC
ARG GHIDRA_SHA256=2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67
ARG RADARE2_TAG=6.2.6
ARG OSV_SCANNER_VERSION=v2.7.1
ARG OMP_VERSION=19.4.8

USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV PATH=/usr/local/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash \
    unzip \
    binutils \
    llvm \
    ca-certificates \
    curl \
    git \
    git-lfs \
    ldap-utils \
    postgresql-client \
    redis-tools \
    openssh-client \
    ripgrep \
    fd-find \
    jq \
    less \
    nano \
    vim \
    tree \
    build-essential \
    python3 \
    python3-pip \
    python3-venv \
    python3-dev \
    socat \
    openjdk-25-jdk \
    golang \
    gdb \
    bison \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# Node 24 (@discourse/mcp requires >=24) and uv, copied from their official
# images instead of piping install scripts into a shell.
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -sf ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -sf ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx
COPY --from=uv /uv /uvx /usr/local/bin/

# Ghidra. The zip is bind-mounted for this step only, so it never lands in an
# image layer, and its checksum is verified before unpacking. The release
# ships a prebuilt decompiler for linux_x86_64 only; other architectures
# build it from source.
RUN --mount=type=bind,source=${GHIDRA_ZIP},target=/tmp/ghidra.zip \
    echo "${GHIDRA_SHA256}  /tmp/ghidra.zip" | sha256sum -c - \
 && unzip -q /tmp/ghidra.zip -d /opt/ \
 && case "$(uname -m)" in \
      x86_64) GHIDRA_OS=linux_x86_64 ;; \
      aarch64) GHIDRA_OS=linux_arm_64 ;; \
      *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac \
 && DECOMPILER=/opt/${GHIDRA_DIR}/Ghidra/Features/Decompiler \
 && if [ ! -x "$DECOMPILER/os/$GHIDRA_OS/decompile" ]; then \
      cd "$DECOMPILER/src/decompile/cpp" \
      && grep -o '[a-z]*_opt/' Makefile | sort -u | xargs mkdir -p \
      && make -j"$(nproc)" ARCH_TYPE= ghidra_opt sleigh_opt \
      && mkdir -p "$DECOMPILER/os/$GHIDRA_OS" \
      && cp ghidra_opt "$DECOMPILER/os/$GHIDRA_OS/decompile" \
      && cp sleigh_opt "$DECOMPILER/os/$GHIDRA_OS/sleigh" \
      && make clean; \
    fi

# radare2, built from a release tag and copied into /usr/local (--install),
# so nothing points back at the source tree.
RUN git clone --depth 1 --branch "${RADARE2_TAG}" https://github.com/radareorg/radare2 /tmp/radare2 \
 && cd /tmp/radare2 && sys/install.sh --install \
 && cd / && rm -rf /tmp/radare2

# Installed straight into /usr/local/bin so the bun user can run it.
RUN GOBIN=/usr/local/bin GOPATH=/tmp/go GOCACHE=/tmp/go-cache \
    go install "github.com/google/osv-scanner/v2/cmd/osv-scanner@${OSV_SCANNER_VERSION}" \
 && rm -rf /tmp/go /tmp/go-cache

# Install globally as root so the binary links into /usr/local/bin (root-writable).
# BUN_INSTALL=/usr/local → package in /usr/local/lib/bun, binary in /usr/local/bin.
RUN BUN_INSTALL=/usr/local bun install -g "@oh-my-pi/pi-coding-agent@${OMP_VERSION}"

# Anything the image needs at runtime must live outside /home/bun: the sandbox
# home is bind-mounted over that path and hides whatever the image put there.
ENV VIRTUAL_ENV=/opt/venv
RUN mkdir -p /workspace /home/bun/.omp /home/bun/.bun "$VIRTUAL_ENV" \
    && chown -R bun:bun /workspace /home/bun "$VIRTUAL_ENV"

USER bun

ENV HOME=/home/bun
ENV BUN_INSTALL=/home/bun/.bun
ENV GHIDRA_INSTALL_DIR=/opt/ghidra_12.2_PUBLIC
ENV GHIDRA_HOME=/opt/ghidra_12.2_PUBLIC
ENV PATH="$VIRTUAL_ENV/bin:/home/bun/.bun/bin:/usr/local/bin:/home/bun/.local/bin:$PATH"

RUN python3 -m venv "$VIRTUAL_ENV" \
 && pip install --no-cache-dir \
    pefile==2024.8.26 \
    r2pipe==2.1.0 \
    lief==1.0.0 \
    pyghidra==3.2.0

WORKDIR /workspace

CMD ["omp"]
