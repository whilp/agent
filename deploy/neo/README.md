# cosmic agent serve on neo, in an Apple container

How `cosmic agent serve` runs on neo (an arm64 Mac): in a Linux VM made by
Apple's `container` (1.7.1), reached at https://neo-cosmic.taild731e.ts.net
and signed in by Tailscale identity.

Why a container: cosmic's Linux sandbox, and Tailscale. The Mac's
Tailscale (the standalone app, a Network Extension) cannot connect to a
unix socket ("connect: operation not permitted"), and serve trusts the
Tailscale-User-Login header only on one. So the container runs its own
tailscaled, as its own node.

## Files

- No scripts: the container runs `/work/releases/live agent serve
  --supervise ...` (below) as uid 1001, with no capabilities. The
  supervisor keeps tailscaled up in userspace networking (state in
  /work/tailscale/state) and runs serve, all as that user. The container
  starts with Apple's /proc masks cleared, so cosmic's sandbox can mount a
  /proc of its own as a user that is not root.
  It starts serve again when it exits (`touch /work/run/reload`), and
  points /work/releases/live back at /work/releases/previous when a
  release fails. It logs to the container's log (`container logs
  cosmic-agent`).
- `CLAUDE.md`: the agent's own steps, installed (untracked) at
  /work/cosmic/CLAUDE.md.
- `net.whilp.cosmic-agent-container.plist`: a LaunchAgent for the Mac that
  starts the container at login. Not installed yet.

## The volume (cosmic-work, 40 GB, at /work)

    /work/cosmic                 the checkout (branch agent)
    /work/home                   agent's HOME: build cache, settings.db (API key, sign-in), sessions.db
    /work/releases/<sha>/cosmic  releases; live and previous are links
    /work/run                    the reload request
    /work/tailscale              static tailscale 1.104.7, its state and log

## Making it again

    container system start
    container volume create -s 40G cosmic-work
    container run -d --name cosmic-agent --user 1001:1001 \
      --masked-path NONE --read-only-path NONE --tmpfs /run -c 2 -m 3G \
      -v cosmic-work:/work -v ~/<agent-work>:/work/cosmic -w /work/cosmic \
      -e HOME=/work/home -e USER=agent -e PATH=/bin:/usr/bin -e LANG=C.UTF-8 \
      -e TS_DEBUG_MTU=1200 \
      busybox:musl /work/releases/live agent serve --supervise \
      --tailscaled /work/tailscale --releases /work/releases --restart-file /work/run/reload \
      --commands --sandbox off --socket /run/cosmic/cosmic.sock \
      --login <your-tailnet-login> --origin https://neo-cosmic.taild731e.ts.net \
      --assets /work/cosmic/cmd/cosmic/static/agent

With a fresh volume, first: copy the checkout to /work/cosmic; put tailscale and tailscaled
(pkgs.tailscale.com/stable, arm64 tarball, sha256 checked) in
/work/tailscale/bin; build as `agent` (`bin/zig build boot`, umask 077)
and copy the tool to /work/releases/<sha>/cosmic, with live and previous
pointing at it. Then, once:

    container exec -it cosmic-agent /work/tailscale/bin/tailscale \
      --socket=/run/tailscale/tailscaled.sock up --hostname=neo-cosmic
    container exec cosmic-agent /work/tailscale/bin/tailscale \
      --socket=/run/tailscale/tailscaled.sock serve --bg --https=443 unix:/run/cosmic/cosmic.sock

Recreating the container keeps the volume, so none of that repeats.

## Moving the running container over

The container that ran entrypoint.sh keeps running it until it is made
again: copy a release with `serve --supervise` to /work/releases and point
live at it, then `container stop cosmic-agent && container rm cosmic-agent`
and the `container run` above. /work/entrypoint.sh, /work/serve-loop.sh,
/work/run/dev, /work/run/serve.pid and /work/run/login can go after that.

## Why no root

Nothing in the container needs it. `--masked-path NONE --read-only-path
NONE` leave /proc unmasked, which a user namespace needs to mount a /proc
of its own (cosmic's sandbox); `--tmpfs /run` (mode 1777) is where the
user makes /run/tailscale and /run/cosmic. Everything under /work but the
checkout belongs to uid 1001: `chown -R 1001:1001` the volume's
directories once, before the first unprivileged start (a tailscaled that
once ran as root leaves its state and its log in $HOME/.cache/Tailscale
root's). serve still runs `--sandbox off` itself; the agent's own sandboxed
runs (tests, `cosmic sandbox`) work as the user.

## Why TS_DEBUG_MTU=1200

The container's link has an MTU of 1280, as does tailscaled's tun, so a
full packet wrapped by WireGuard is too big for the link and is sent in
fragments. Pings and small files are fine; the 300 KB page reached a phone
at about 20 KB/s (2026-12-01) and seemed never to load. 1200 leaves room
for WireGuard's 80 bytes.
