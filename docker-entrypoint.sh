#!/bin/sh
set -eu

home="${HOME:-/home/node}"
agent_dir="${PI_CODING_AGENT_DIR:-$home/.pi/agent}"
seed_dir=/opt/pi/seed/agent

if ! mkdir -p "$agent_dir" 2>/dev/null; then
  echo "pi-entrypoint: cannot create $agent_dir; make the mounted home writable by UID $(id -u) (e.g. chown -R 1000:1000 /srv/pi/home)" >&2
  exit 1
fi

if [ ! -e "$agent_dir/settings.json" ] && [ -f "$seed_dir/settings.json" ]; then
  cp "$seed_dir/settings.json" "$agent_dir/settings.json"
fi

if [ ! -d "$agent_dir/npm" ] && [ -d "$seed_dir/npm" ]; then
  cp -a "$seed_dir/npm" "$agent_dir/npm"
fi

exec "$@"
