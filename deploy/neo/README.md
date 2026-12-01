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
  --supervise ...` (below) as root. The supervisor unmounts the masks
  Apple's runtime puts over /proc (so cosmic's sandbox can mount its own),
  keeps tailscaled up in userspace networking (state in
  /work/tailscale/state), and runs serve as uid 1001 with no capabilities.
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
    container run -d --name cosmic-agent --cap-add CAP_SYS_ADMIN -c 2 -m 3G \
      -v cosmic-work:/work -v ~/<agent-work>:/work/cosmic -w /work/cosmic \
      -e HOME=/work/home -e USER=agent -e PATH=/bin:/usr/bin -e LANG=C.UTF-8 \
      -e COSMIC_PORTABLE_CACHE=/var/cosmic-supervisor \
      busybox:musl /work/releases/live agent serve --supervise --user 1001:1001 \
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

## Why CAP_SYS_ADMIN

Only so the supervisor can unmount the /proc masks. serve runs as uid 1001
with no capabilities and no_new_privs, and the capability holds only inside the VM.
cosmic could mount its sandbox's /proc without it; until then, it is here.
