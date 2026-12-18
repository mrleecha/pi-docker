# syntax=docker/dockerfile:1

# hyscom/pi (published as ghcr.io/mrleecha/pi-docker)
#
# Base: Node.js 26 on Debian 13 (trixie) slim.
# Includes: latest pi, pi-courier, pi-web-access, pi-hindsight, pi-open-tui, pi-rename.
#
# CI builds multi-arch (linux/amd64 + linux/arm64) images on GitHub Actions and
# publishes them to GHCR:
#   ghcr.io/mrleecha/pi-docker:latest
#
# Local build (optional):
#   docker build -t hyscom/pi .
#
# Prepare the persistent home on the host once (UID/GID 1000 matches "node"):
#   sudo install -d -o 1000 -g 1000 -m 0750 /srv/pi/home
#
# Run (interactive pi TUI):
#   docker run --rm -it --name pi \
#     --env-file .env \
#     -v /srv/pi/home:/home/node \
#     -v "$PWD:/workspace" \
#     ghcr.io/mrleecha/pi-docker:latest
#
# Run pi-courier as an always-on Matrix bridge:
#   docker run -d --name pi-matrix --restart unless-stopped \
#     --env-file pi-courier.env \
#     -v /srv/pi/home:/home/node \
#     ghcr.io/mrleecha/pi-docker:latest pi-courier run
#
# All runtime state under /home/node (.pi, .config, .local, .hindsight, ...) is
# persisted in /srv/pi/home. On first start the entrypoint seeds the baked
# /opt/pi/seed/agent into ~/.pi/agent without overwriting existing files; after
# that the host home is authoritative. Update extensions in an existing home:
#   docker run --rm -v /srv/pi/home:/home/node ghcr.io/mrleecha/pi-docker:latest pi update --extensions

FROM node:26-trixie-slim

ARG PI_VERSION=latest
ARG PI_COURIER_VERSION=latest

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# Runtime tools for Pi's built-in tools and extensions.
# ffmpeg / yt-dlp can be added here if pi-web-access video frame extraction is needed.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       bash \
       ca-certificates \
       curl \
       git \
       jq \
       procps \
       python3 \
       ripgrep \
    && rm -rf /var/lib/apt/lists/*

# Pi itself: no install scripts (matches the official Pi Dockerfile).
# pi-courier: its postinstall downloads and verifies the Matrix E2EE native
# library, and the native module/protobufjs scripts must be allowed on npm >= 11.
RUN npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
    && npm install -g \
       --allow-scripts=pi-courier,@matrix-org/matrix-sdk-crypto-nodejs,protobufjs \
       "pi-courier@${PI_COURIER_VERSION}" \
    && npm cache clean --force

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
    && pi-courier -v \
    && pi list \
    && npm cache clean --force

# Runtime agent dir is under the persistent home (bind-mounted /srv/pi/home).
ENV PI_CODING_AGENT_DIR=/home/node/.pi/agent

# First-run seed of the baked agent dir into the mounted home.
COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
WORKDIR /workspace

# Default command: interactive pi. Override with e.g. `pi-courier run`.
CMD ["pi"]
