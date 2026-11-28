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

- `entrypoint.sh`: the container's pid 1, as root. Unmounts the masks
  Apple's runtime puts over /proc (so cosmic's sandbox can mount its own),
  creates user `agent` (uid 1001, HOME=/work/home), starts tailscaled in
  userspace networking (state in /work/tailscale/state), then drops to
  `agent` with no capabilities and runs `serve-loop.sh`.
- `serve-loop.sh`: keeps serve up. `touch /work/run/reload` reloads (TERM,
  exit 143, start again); a failed start, or more than 3 starts in 60 s,
  points /work/releases/live back at /work/releases/previous. Logs to
  /work/run/serve-loop.log. Serve runs `--assets /work/cosmic/cmd/cosmic/static/agent` (the page is read from those files on each request, and an open page reloads on an edit) and `--sandbox off` (the VM is the
  boundary) on /run/cosmic/cosmic.sock with `--login` and `--origin`.
- `CLAUDE.md`: the agent's own steps, installed (untracked) at
  /work/cosmic/CLAUDE.md.
- `net.whilp.cosmic-agent-container.plist`: a LaunchAgent for the Mac that
  starts the container at login. Not installed yet.

## The volume (cosmic-work, 40 GB, at /work)

    /work/cosmic                 the checkout (branch agent)
    /work/home                   agent's HOME: build cache, settings.db (API key, sign-in), sessions.db
    /work/releases/<sha>/cosmic  releases; live and previous are links
    /work/run                    reload request, serve.pid, serve-loop.log, login (the tailnet login, one line)
    /work/tailscale              static tailscale 1.104.7 and its state
    /work/entrypoint.sh, /work/serve-loop.sh

## Making it again

    container system start
    container volume create -s 40G cosmic-work
    container run -d --name cosmic-agent --cap-add CAP_SYS_ADMIN -c 2 -m 3G \
      -v cosmic-work:/work ubuntu:24.04 /work/entrypoint.sh

With a fresh volume, first: copy the checkout to /work/cosmic and these
two scripts to /work; put tailscale and tailscaled
(pkgs.tailscale.com/stable, arm64 tarball, sha256 checked) in
/work/tailscale/bin; build as `agent` (`bin/zig build boot`, umask 077)
and copy the tool to /work/releases/<sha>/cosmic, with live and previous
pointing at it. Then, once:

    container exec -it cosmic-agent /work/tailscale/bin/tailscale \
      --socket=/run/tailscale/tailscaled.sock up --hostname=neo-cosmic
    container exec cosmic-agent /work/tailscale/bin/tailscale \
      --socket=/run/tailscale/tailscaled.sock serve --bg --https=443 unix:/run/cosmic/cosmic.sock

Recreating the container keeps the volume, so none of that repeats.

## Why CAP_SYS_ADMIN

Only so the entrypoint can unmount the /proc masks. It is dropped (with the
whole bounding set) before serve starts, and it holds only inside the VM.
cosmic could mount its sandbox's /proc without it; until then, it is here.
