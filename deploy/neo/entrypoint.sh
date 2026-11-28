#!/bin/sh
# cosmic-agent container entrypoint: unmask /proc for cosmic's sandbox,
# then run serve's reload loop (/work/serve-loop.sh) as the unprivileged user agent.
set -eu
for m in /proc/keys /proc/timer_list /proc/bus /proc/fs /proc/irq /proc/sys /sys/firmware; do
  umount "$m" 2>/dev/null || true
done
id agent >/dev/null 2>&1 || useradd -u 1001 -d /work/home -s /bin/bash agent
if ! command -v git >/dev/null || ! command -v curl >/dev/null; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git curl ca-certificates xz-utils >/dev/null
fi
chown agent:agent /work/home
mkdir -p /run/cosmic && chown agent:agent /run/cosmic && chmod 700 /run/cosmic
chmod 700 /work/home
# The container's own tailnet node (neo-cosmic), as root, in userspace
# networking: tailnet peers reach `tailscale serve` here, but nothing in the
# container gets a route to the tailnet. Its state, and the serve config
# (https:443 -> unix:/run/cosmic/cosmic.sock), live on the volume.
mkdir -p /run/tailscale
/work/tailscale/bin/tailscaled --tun=userspace-networking \
  --statedir=/work/tailscale/state --socket=/run/tailscale/tailscaled.sock \
  >>/work/tailscale/tailscaled.log 2>&1 &
exec setpriv --reuid=agent --regid=agent --init-groups --inh-caps=-all --bounding-set=-all \
  env -i HOME=/work/home USER=agent PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 \
  /work/serve-loop.sh
