#!/bin/sh
set -eu

home=/home/node
agent_dir=/home/node/.pi/agent
seed_dir=/opt/pi/seed/agent
ssh_dir=/home/node/.ssh
host_key="$ssh_dir/ssh_host_ed25519_key"
auth_keys="$ssh_dir/authorized_keys"

# Home must be usable by node (UID 1000) and match OpenSSH StrictModes.
if [ ! -d "$home" ]; then
  echo "pi-entrypoint: $home does not exist" >&2
  exit 1
fi
home_uid="$(stat -c %u "$home")"
if [ "$home_uid" -ne 1000 ]; then
  echo "pi-entrypoint: $home must be owned by node (UID 1000), found UID $home_uid" >&2
  exit 1
fi
if ! runuser -u node -- test -w "$home"; then
  echo "pi-entrypoint: $home is not writable by node (UID 1000)" >&2
  exit 1
fi
chmod go-w "$home" 2>/dev/null || true

# Seed the Pi agent dir on first start; never overwrite existing files.
install -d -o node -g node -m 0755 "$agent_dir"
if [ ! -e "$agent_dir/settings.json" ] && [ -f "$seed_dir/settings.json" ]; then
  cp -a "$seed_dir/settings.json" "$agent_dir/settings.json"
fi
if [ ! -d "$agent_dir/npm" ] && [ -d "$seed_dir/npm" ]; then
  cp -a "$seed_dir/npm" "$agent_dir/npm"
fi
chown node:node "$(dirname "$agent_dir")" "$agent_dir" 2>/dev/null || true

# Remove stale Herdr sockets left over from a previous container run.
runuser -u node -- sh -c 'rm -f "$HOME"/.config/herdr/*.sock' 2>/dev/null || true

# Install/refresh Herdr's Pi integration in the persisted agent dir.
if ! runuser -u node -- env HOME="$home" PATH="/usr/local/bin:/usr/bin:/bin" sh -c '
  mkdir -p "$HOME/.pi/agent/extensions"
  herdr integration install pi
'; then
  echo "pi-entrypoint: warning: herdr pi integration install failed" >&2
fi

# SSH host key and authorized keys (host key persists in the home volume).
install -d -o node -g node -m 0700 "$ssh_dir"
chmod 0700 "$ssh_dir"
if [ ! -s "$host_key" ]; then
  ssh-keygen -q -t ed25519 -N '' -C "pi-docker" -f "$host_key"
fi
chown root:root "$host_key"
chmod 0600 "$host_key"
if [ -e "$host_key.pub" ]; then
  chown root:root "$host_key.pub"
  chmod 0644 "$host_key.pub"
fi

if [ ! -s "$auth_keys" ]; then
  if [ -n "${SSH_AUTHORIZED_KEYS:-}" ]; then
    printf '%s\n' "$SSH_AUTHORIZED_KEYS" > "$auth_keys"
  else
    echo "pi-entrypoint: warning: no $auth_keys and SSH_AUTHORIZED_KEYS is empty; SSH login will be unavailable" >&2
  fi
fi
if [ -e "$auth_keys" ]; then
  chown node:node "$auth_keys"
  chmod 0600 "$auth_keys"
fi

install -d -m 0755 /run/sshd

# Default command is supervisord (root). All other commands run as node.
case "${1:-}" in
  supervisord|/usr/bin/supervisord)
    exec "$@"
    ;;
  *)
    exec runuser -u node -- env \
      HOME="$home" \
      USER=node \
      LOGNAME=node \
      PI_CODING_AGENT_DIR="$agent_dir" \
      PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
      "$@"
    ;;
esac
