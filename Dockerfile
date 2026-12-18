# syntax=docker/dockerfile:1

# pi-docker (published as ghcr.io/mrleecha/pi-docker)
#
# Base: Node.js 26 on Debian 13 (trixie) slim.
# Runtime: Pi, Herdr TUI, OpenSSH, supervisor, and Pi extensions.
# Tailscale runs as a separate userspace sidecar (see compose.yaml).
#
# CI builds multi-arch (linux/amd64 + linux/arm64) images on GitHub Actions and
# publishes them to GHCR:
#   ghcr.io/mrleecha/pi-docker:latest
#
# Prepare the persistent home on the host once (UID/GID 1000 matches "node"):
#   sudo install -d -o 1000 -g 1000 -m 0750 /srv/pi/home
#
# Then use compose.yaml with the Tailscale userspace sidecar.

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
       gettext \
       gh \
       git \
       jq \
       openssh-server \
       procps \
       python3 \
       ripgrep \
       supervisor \
       util-linux \
       wget \
       yt-dlp \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/ssh/ssh_host_*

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

# Build-time seed agent dir lives outside /home/node so it is not hidden by the
# bind mount. It is owned by node, and copied into ~/.pi/agent on first start.
ENV HOME=/home/node
RUN mkdir -p /workspace /opt/pi/seed \
    && chown node:node /workspace /opt/pi/seed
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

# Auto-attach Herdr for interactive SSH logins as node. Herdr panes set
# HERDR_ENV=1, and non-interactive SSH commands do not trigger this.
RUN cat >> /etc/bash.bashrc <<'EOF'

# Open Herdr for interactive shell sessions of the node user.
if [ "$(id -un 2>/dev/null)" = "node" ] && [ -t 0 ] && [ -t 1 ] \
   && [ "${HERDR_ENV:-}" != "1" ] && command -v herdr >/dev/null 2>&1; then
  herdr
fi
EOF

COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY --chmod=0644 sshd_config /etc/ssh/sshd_config
COPY --chmod=0644 supervisord.conf /etc/supervisord.conf

# Everything runs as the unprivileged node user (UID/GID 1000); the image
# contains no root process at runtime. The default command starts supervisor.
USER node
WORKDIR /workspace

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisord.conf"]
