#!/bin/sh
set -eu

home=/home/node
agent_dir=/home/node/.pi/agent
seed_dir=/opt/pi/seed/agent
ssh_dir=/home/node/.ssh
host_key="$ssh_dir/ssh_host_ed25519_key"
auth_keys="$ssh_dir/authorized_keys"
tailscale_state=/var/lib/tailscale

# Everything runs as node (UID 1000); the home mount must be writable by node.
if [ ! -d "$home" ]; then
  echo "pi-entrypoint: $home does not exist" >&2
  exit 1
fi
if ! test -w "$home"; then
  echo "pi-entrypoint: $home is not writable by $(id -un) (UID $(id -u)); chown the host mount to 1000:1000" >&2
  exit 1
fi
chmod go-w "$home" 2>/dev/null || true

# Tailscale state dir is bind-mounted from the host; it must be writable by node.
if [ ! -d "$tailscale_state" ] || ! test -w "$tailscale_state"; then
  echo "pi-entrypoint: $tailscale_state is not writable by $(id -un) (UID $(id -u)); chown the host bind mount to 1000:1000" >&2
  exit 1
fi
mkdir -p /var/run/tailscale 2>/dev/null || true
rm -f /var/run/tailscale/tailscaled.sock /tmp/tailscaled.sock 2>/dev/null || true

# Seed the Pi agent dir on first start; never overwrite existing files.
install -d -m 0755 "$agent_dir"
if [ ! -e "$agent_dir/settings.json" ] && [ -f "$seed_dir/settings.json" ]; then
  cp -a "$seed_dir/settings.json" "$agent_dir/settings.json"
fi
if [ ! -d "$agent_dir/npm" ] && [ -d "$seed_dir/npm" ]; then
  cp -a "$seed_dir/npm" "$agent_dir/npm"
fi

# Remove stale Herdr sockets left over from a previous container run.
rm -f "$home"/.config/herdr/*.sock 2>/dev/null || true

# Install/refresh Herdr's Pi integration in the persisted agent dir.
mkdir -p "$agent_dir/extensions"
if ! herdr integration install pi; then
  echo "pi-entrypoint: warning: herdr pi integration install failed" >&2
fi

# SSH host key and authorized keys (all owned by node).
install -d -m 0700 "$ssh_dir"
chmod 0700 "$ssh_dir"
if [ -s "$host_key" ] && [ ! -r "$host_key" ]; then
  echo "pi-entrypoint: $host_key is not readable by $(id -un); chown it to 1000:1000" >&2
  exit 1
fi
if [ ! -s "$host_key" ]; then
  ssh-keygen -q -t ed25519 -N '' -C "pi-docker" -f "$host_key"
fi
chmod 0600 "$host_key"
if [ -e "$host_key.pub" ]; then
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
  chmod 0600 "$auth_keys"
fi

exec "$@"
