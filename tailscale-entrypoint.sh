#!/bin/sh
set -eu

# Run the official containerboot in the background, then apply the fixed
# serve mapping once tailscale is running:
#   tailnet port 2222 -> 127.0.0.1:2222 (sshd in the shared network namespace)
/usr/local/bin/containerboot &
boot_pid=$!

trap 'kill -TERM "$boot_pid" 2>/dev/null || true' TERM INT

while kill -0 "$boot_pid" 2>/dev/null; do
  if tailscale ip -4 >/dev/null 2>&1; then
    if tailscale serve --bg --tcp=2222 127.0.0.1:2222; then
      break
    fi
  fi
  sleep 2
done

set +e
wait "$boot_pid"
status=$?
exit "$status"
