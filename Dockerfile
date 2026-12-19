# syntax=docker/dockerfile:1

# pi-docker (published as ghcr.io/mrleecha/pi-docker)
#
# Base: Node.js 26 on Debian 13 (trixie) slim.
# Runtime: Pi, Herdr TUI, OpenSSH, Tailscale (userspace), supervisor, Pi extensions.
# Everything in this image runs as the unprivileged node user (UID 1000).
#
# CI builds multi-arch (linux/amd64 + linux/arm64) images on GitHub Actions and
# publishes them to GHCR:
#   ghcr.io/mrleecha/pi-docker:latest
#
# Prepare the persistent directories on the host once (UID/GID 1000 matches "node"):
#   sudo install -d -o 1000 -g 1000 -m 0750 /srv/pi/home /srv/pi/tailscale
#
# Then use compose.yaml (bind-mounted home + Tailscale state).

FROM tailscale/tailscale:v1.106.6 AS tailscale
FROM node:26-trixie-slim

ARG PI_VERSION=latest
ARG HERDR_VERSION=latest
ARG TARGETARCH

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# Runtime tools for Pi's built-in tools, extensions, SSH/Herdr and GitHub CLI.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       bash \
       ca-certificates \
       curl \
       ffmpeg \
       fontconfig \
       gettext \
       gh \
       git \
       jq \
       openssh-server \
       procps \
       python3 \
       ripgrep \
       supervisor \
       unzip \
       util-linux \
       vim \
       wget \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/ssh/ssh_host_*

# Tailscale static binaries (userspace mode inside the container).
COPY --from=tailscale /usr/local/bin/tailscale /usr/local/bin/tailscale
COPY --from=tailscale /usr/local/bin/tailscaled /usr/local/bin/tailscaled
COPY --from=tailscale /usr/local/bin/containerboot /usr/local/bin/containerboot

# Pi itself: no install scripts (matches the official Pi Dockerfile).
RUN npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
    && npm cache clean --force

# Herdr TUI binary (checksum-verified, Linux x86_64 / aarch64).
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) herdr_asset=linux-x86_64 ;; \
      arm64) herdr_asset=linux-aarch64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL https://herdr.dev/latest.json -o /tmp/herdr.json; \
    if [ "${HERDR_VERSION}" = "latest" ]; then \
      herdr_url="$(jq -r --arg a "${herdr_asset}" '.assets[$a] // empty' /tmp/herdr.json)"; \
      herdr_sha="$(jq -r --arg a "${herdr_asset}" '.sha256[$a] // empty' /tmp/herdr.json)"; \
      herdr_ver="$(jq -r '.version' /tmp/herdr.json)"; \
    else \
      herdr_url="$(jq -r --arg v "${HERDR_VERSION}" --arg a "${herdr_asset}" '.releases[$v].assets[$a] // empty' /tmp/herdr.json)"; \
      herdr_sha="$(jq -r --arg v "${HERDR_VERSION}" --arg a "${herdr_asset}" '.releases[$v].sha256[$a] // empty' /tmp/herdr.json)"; \
      herdr_ver="${HERDR_VERSION}"; \
    fi; \
    test -n "${herdr_url}" && test -n "${herdr_sha}" && test "${herdr_sha}" != "null"; \
    curl -fsSL "${herdr_url}" -o /tmp/herdr; \
    echo "${herdr_sha}  /tmp/herdr" | sha256sum -c -; \
    install -m 0755 /tmp/herdr /usr/local/bin/herdr; \
    test "$(/usr/local/bin/herdr --version | awk '{print $NF}')" = "${herdr_ver}"; \
    rm -f /tmp/herdr /tmp/herdr.json

# System fonts: Helix Mono (preferred monospace) and Maple Mono NF CN (fallback).
RUN set -eu; \
    curl -fsSL "https://github.com/HelixDB/helix-mono/releases/download/v1.0/HelixMono-1.0.zip" -o /tmp/helix-mono.zip; \
    echo "f163b110b1d9fd87fcf5fed69fd20491b8b46170bffd93d4e1db0df5548fdb80  /tmp/helix-mono.zip" | sha256sum -c -; \
    curl -fsSL "https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF-CN.zip" -o /tmp/maple-mono.zip; \
    echo "af913b6322905348b3f50e4397fedc35b3a880db5effcce7969003051dcd3e94  /tmp/maple-mono.zip" | sha256sum -c -; \
    rm -rf /tmp/helix-mono /tmp/maple-mono; \
    mkdir -p /tmp/helix-mono /tmp/maple-mono; \
    unzip -q /tmp/helix-mono.zip -d /tmp/helix-mono; \
    unzip -q /tmp/maple-mono.zip -d /tmp/maple-mono; \
    install -d /usr/share/fonts/truetype/helix-mono /usr/share/fonts/truetype/maple-mono-nf-cn; \
    install -m 0644 /tmp/helix-mono/HelixMono/ttf/*.ttf /usr/share/fonts/truetype/helix-mono/; \
    install -m 0644 /tmp/maple-mono/*.ttf /usr/share/fonts/truetype/maple-mono-nf-cn/; \
    install -m 0644 /tmp/helix-mono/HelixMono/OFL.txt /usr/share/doc/fonts-helix-mono-OFL.txt; \
    install -m 0644 /tmp/maple-mono/LICENSE.txt /usr/share/doc/fonts-maple-mono-nf-cn-LICENSE.txt; \
    fc-cache -f >/dev/null; \
    rm -rf /tmp/helix-mono /tmp/maple-mono /tmp/helix-mono.zip /tmp/maple-mono.zip

# Build-time seed agent dir lives outside /home/node so it is not hidden by the
# bind mount. It is owned by node, and copied into ~/.pi/agent on first start.
ENV HOME=/home/node
RUN mkdir -p /workspace /opt/pi/seed /var/lib/tailscale /var/run/tailscale \
    && chown node:node /workspace /opt/pi/seed /var/lib/tailscale /var/run/tailscale
USER node

ENV PI_CODING_AGENT_DIR=/opt/pi/seed/agent
RUN pi install npm:pi-web-access \
    && pi install npm:pi-hindsight \
    && pi install npm:pi-open-tui \
    && pi install npm:pi-rename

# Build-time sanity check.
RUN pi --version \
    && herdr --version \
    && pi list \
    && npm cache clean --force

# Runtime agent dir is under the persistent home (bind-mounted /srv/pi/home).
ENV PI_CODING_AGENT_DIR=/home/node/.pi/agent

USER root

# Shell conveniences: colored ls, ~/.local/bin on PATH, /workspace login cwd, Herdr.
# Herdr panes set HERDR_ENV=1; non-interactive SSH commands do not trigger this.
RUN cat >> /etc/bash.bashrc <<'EOF'

alias ls='ls --color=auto'

if [ -d "$HOME/.local/bin" ]; then
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH="$HOME/.local/bin:$PATH"; export PATH ;;
  esac
fi

# Start interactive node shell sessions in /workspace and open Herdr.
if [ "$(id -un 2>/dev/null)" = "node" ]; then
  case $- in
    *i*)
      [ -d /workspace ] && cd /workspace
      if [ -t 0 ] && [ -t 1 ] && [ "${HERDR_ENV:-}" != "1" ] \
         && command -v herdr >/dev/null 2>&1; then
        herdr
      fi
      ;;
  esac
fi
EOF

COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY --chmod=0755 tailscale-entrypoint.sh /usr/local/bin/tailscale-entrypoint.sh
COPY --chmod=0644 sshd_config /etc/ssh/sshd_config
COPY --chmod=0644 supervisord.conf /etc/supervisord.conf
COPY --chmod=0644 fonts.conf /etc/fonts/conf.d/99-pi-fonts.conf
COPY --chmod=0644 vimrc.local /etc/vim/vimrc.local

# Everything runs as the unprivileged node user (UID/GID 1000); the image
# contains no root process at runtime. The default command starts supervisor.
USER node
WORKDIR /workspace

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisord.conf"]
