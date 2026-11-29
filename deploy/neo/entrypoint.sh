#!/bin/sh
# cosmic-agent container entrypoint, for a busybox image: cosmic carries its
# own git, TLS roots, HTTP and SQLite, so the image needs only a shell and
# busybox's applets. Unmask /proc for cosmic's sandbox, start the
# container's tailnet node, then run serve's reload loop
# (/work/serve-loop.sh) as the unprivileged user agent.
set -eu
for m in /proc/keys /proc/timer_list /proc/bus /proc/fs /proc/irq /proc/sys /sys/firmware; do
  umount "$m" 2>/dev/null || true
done
# The rootfs is the image's, so the user is made again in each new container.
id agent >/dev/null 2>&1 || adduser -D -H -u 1001 -h /work/home -s /bin/sh agent
mkdir -p /work/home /work/run
chown agent:agent /work/home /work/run
chmod 700 /work/home /work/run
mkdir -p /run/cosmic && chown agent:agent /run/cosmic && chmod 700 /run/cosmic
# The container's own tailnet node, as root, in userspace networking:
# tailnet peers reach `tailscale serve` here, but nothing in the container
# gets a route to the tailnet. Its state, and the serve config
# (https:443 -> unix:/run/cosmic/cosmic.sock), live on the volume.
mkdir -p /run/tailscale
/work/tailscale/bin/tailscaled --tun=userspace-networking \
  --statedir=/work/tailscale/state --socket=/run/tailscale/tailscaled.sock \
  >>/work/tailscale/tailscaled.log 2>&1 &
# no_new_privs, then agent's uid and gid: a non-root process holds no
# capabilities, and nothing it runs can gain them back.
exec setpriv --nnp chpst -u agent:agent \
  env -i HOME=/work/home USER=agent PATH=/bin:/usr/bin LANG=C.UTF-8 \
  /work/serve-loop.sh
