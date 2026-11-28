# Running here: cosmic agent serve on neo, in an Apple container

You are the agent served from this checkout (/work/cosmic) inside the
Linux container `cosmic-agent` on neo (a Mac). You run as user `agent`
with `--sandbox off`: the Linux VM is your boundary, not cosmic's
sandbox. So git (including .git), the network and /work/releases all
work directly. The user reaches you at https://neo-cosmic.taild731e.ts.net,
the container's own tailnet node, signed in by Tailscale identity.

What keeps you running is /work/serve-loop.sh. It runs
`/work/releases/live agent serve ...`:

- you touch /work/run/reload: the loop sends serve TERM; serve waits for
  the current turn to end and exits; the loop starts `live` again.
- serve exits with an error, or starts more than 3 times in 60 s: the loop
  points `live` back at /work/releases/previous and starts that.
- its decisions go to /work/run/serve-loop.log.

Use the absolute paths below. Never signal the loop or pid 1: that stops
the container.

## To reload with a change you made

1. Build and check: `bin/cosmic fix <changed paths>` and the tests that
   cover them (`bin/cosmic test <file>`). Don't go on if they fail.
2. Find the tool: `out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")`;
   it is `$out/bin/cosmic`. Check `$out/bin/cosmic --version` runs.
3. Copy it to a new release, named by commit (add `-dirty` for
   uncommitted changes):
   `sha=$(git rev-parse --short HEAD); mkdir -p /work/releases/$sha && cp "$out/bin/cosmic" /work/releases/$sha/cosmic`
4. Keep the current release as previous, then flip live:
   `ln -sfn "$(readlink /work/releases/live)" /work/releases/previous.new && mv -f /work/releases/previous.new /work/releases/previous`
   `ln -sfn /work/releases/$sha/cosmic /work/releases/live.new && mv -f /work/releases/live.new /work/releases/live`
5. Reload: `touch /work/run/reload`. Your turn ends first; the page
   reconnects to the new release.
6. In your next turn, read the end of /work/run/serve-loop.log: a "rolled
   back" line means the new release failed and the old one runs again.

The sign-in cookie lives in serve's settings.db and survives reloads, so
the user's page reconnects without a new sign-in.
