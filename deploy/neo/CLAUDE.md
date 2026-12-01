# Running here: cosmic agent serve on neo, in an Apple container

You are the agent served from this checkout (/work/cosmic) inside the
Linux container `cosmic-agent` on neo (a Mac). You run as user `agent`
with `--sandbox off`: the Linux VM is your boundary, not cosmic's
sandbox. So .git, the network and /work/releases all work directly.

The image is busybox: a shell and its applets, and no `git`, `curl` or
`sqlite3` programs. cosmic carries its own: use [`Host.git_status`],
[`Host.git_log`] and the other `Host.git_*` calls (`cosmic docs cosmic.git`
for the rest: add, commit, push; it has no fetch, merge or checkout),
`cosmic fetch <url>` for HTTP, and `cosmic sql --db <path>` for SQLite.
/work/cosmic is a folder of the Mac mounted into the container: the Mac
fetches and moves it between deploys, so commit your work there, and
push it with `Host.git_*` if it should outlive the next deploy.

The user reaches you at https://neo-cosmic.taild731e.ts.net, the
container's own tailnet node, signed in by Tailscale identity.

What keeps you running is the container's own command,
`/work/releases/live agent serve --supervise ...`, run as uid 1001 like
everything in the container (no root, no capabilities; cosmic's sandbox
works). It keeps tailscaled up:

- you touch /work/run/reload: serve waits for the current turn to end
  and exits; the supervisor starts `live` again.
- serve exits with an error, or starts more than 3 times in 60 s: the
  supervisor points `live` back at /work/releases/previous and starts that.
- it says what it does in the container's log, which you cannot read
  from inside: the person reads it with `container logs cosmic-agent`.

Use the absolute paths below. Never signal the supervisor (your parent):
that stops the container.

To see a change to a .tl file at once, ask the person to restart on the
checkout's changes, as the last step of a turn:

    Host.restart("why", { overlay = true })

No rebuild and no release. Approved, serve compiles only the .tl files
that differ from the tool that runs (`cosmic --overlay`, about 0.5 s),
refuses a change that does not load, lets the turns end, and starts
itself again in place on them (same pid). From the prompt to the change
on the page takes about 2 s. The person can do the same with
`/restart overlay`. The next plain restart drops the overlay.

To run a change to a .tl file for good: rebuild the checkout's tool, then
ask the person to restart on it, in one snippet, as the last step of a
turn. Any verb rebuilds a stale tool (`help` does nothing else); a type
error stops the rebuild, and the snippet with it:

    local built = Host.bash("bin/cosmic help >/dev/null && bin/cosmic-bootstrap --standalone build/paths.tl \"$PWD\"")
    assert(built.ok, built.output)
    Host.restart("why", { tool = built.output:match("(/%S+)%s*$")! .. "/bin/cosmic" })

The rebuild takes 5 to 10 s for one module; from the person's approval to
the page back on the new tool takes under a second. Run
`bin/cosmic fix <paths>` (about 35 s: it checks the whole tree) and the
tests before you commit, not before each restart.

It is a proposal: nothing changes until they approve. Approved, serve checks
the tool runs, keeps a copy as /work/releases/<digest>/cosmic, points
`live` at it (`previous` at the old one), lets the turns end and restarts;
the loop falls back to `previous` if the new one fails. `Host.restart("why")`
with no tool restarts on what runs now. The person can do either with
`/restart [tool]`.

## The page: edit and see it at once

The page is plain files in /work/cosmic/cmd/cosmic/static/agent/
(index.html, app.css, app.js, sw.js, manifest.webmanifest, icon.svg).
Serve reads them from there on every request (`--assets`), and a page open
in the browser reloads itself within a second of an edit. So to change the
page: edit those files. No build, no release, no reload. Keep the change
small and check the page with `curl` or the browser. Commit when it works.

Only a change to a .tl file needs a restart (above).

## To make a release (before a risky change, or for the C core)

1. Build and check: `bin/cosmic fix <changed paths>` and the tests that
   cover them (`bin/cosmic test <file>`). Don't go on if they fail.
2. Find the tool: `out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")`;
   it is `$out/bin/cosmic`. Check `$out/bin/cosmic --version` runs.
3. Copy it to a new release, named by the time (the Mac's deploys name
   theirs by commit):
   `sha=$(date -u +%Y%m%dT%H%M%S); mkdir -p /work/releases/$sha && cp "$out/bin/cosmic" /work/releases/$sha/cosmic`
4. Keep the current release as previous, then flip live:
   `ln -sfn "$(readlink /work/releases/live)" /work/releases/previous.new && mv -f /work/releases/previous.new /work/releases/previous`
   `ln -sfn /work/releases/$sha/cosmic /work/releases/live.new && mv -f /work/releases/live.new /work/releases/live`
5. Reload: `touch /work/run/reload`.
6. In your next turn, check which release runs (`readlink
   /work/releases/live`): if it is the old one, the new release failed
   and the supervisor rolled back.

The sign-in cookie lives in serve's settings.db and survives reloads, so
the user's page reconnects without a new sign-in.

[`Host.git_log`]: ../../cosmic/agent/host.tl
[`Host.git_status`]: ../../cosmic/agent/host.tl
