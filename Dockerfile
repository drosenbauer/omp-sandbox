FROM oven/bun:1-debian

USER root

ENV DEBIAN_FRONTEND=noninteractive
ENV PATH=/usr/local/bin:$PATH

RUN mkdir -p /opt

COPY ghidra_12.2_PUBLIC_20261016.zip /opt/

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
    build-essential \
    bison \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# Install Node 24 via NodeSource — apt ships Node 18 on bookworm, but
# @discourse/mcp requires >=24.
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

RUN curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh

RUN unzip /opt/ghidra_12.2_PUBLIC_20261016.zip -d /opt/ \
 && cd /opt/ghidra_12.2_PUBLIC/Ghidra/Features/Decompiler/src/decompile/cpp \
 && grep -o '[a-z]*_opt/' Makefile | sort -u | xargs mkdir -p \
 && make -j"$(nproc)" ARCH_TYPE= ghidra_opt sleigh_opt \
 && mkdir -p ../../../os/linux_arm_64 \
 && cp ghidra_opt ../../../os/linux_arm_64/decompile \
 && cp sleigh_opt ../../../os/linux_arm_64/sleigh

RUN git clone https://github.com/radareorg/radare2 && radare2/sys/install.sh

RUN go install github.com/google/osv-scanner/v2/cmd/osv-scanner@latest

RUN mkdir -p /workspace /home/bun/.omp /home/bun/.bun \
    && chown -R bun:bun /workspace /home/bun

# Install globally as root so the binary links into /usr/local/bin (root-writable).
# BUN_INSTALL=/usr/local → package in /usr/local/lib/bun, binary in /usr/local/bin.
RUN BUN_INSTALL=/usr/local bun install -g @oh-my-pi/pi-coding-agent

USER bun

ENV HOME=/home/bun
ENV BUN_INSTALL=/home/bun/.bun
ENV PATH=/home/bun/.bun/bin:/usr/local/bin:/home/bun/.local/bin:$PATH
ENV GHIDRA_INSTALL_DIR=/opt/ghidra_12.2_PUBLIC
ENV GHIDRA_HOME=/opt/ghidra_12.2_PUBLIC

ENV VIRTUAL_ENV=/home/bun/.venv
RUN python3 -m venv $VIRTUAL_ENV
ENV PATH="$VIRTUAL_ENV/bin:$PATH"

RUN pip install --no-cache-dir pefile r2pipe lief pyghidra

WORKDIR /workspace

CMD ["omp"]
