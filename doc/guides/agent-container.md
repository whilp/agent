# running the agent in a container on a Mac

`cosmic agent serve` shows one agent session as a web page. This guide
runs it on an Apple-silicon Mac, in a Linux container that stays up, and
reaches it from a browser on your other devices. The agent edits the
checkout that builds its own server, so you can change the page, reload
it, and use the change at once.

What you get:

- **A Linux boundary.** The agent runs in a VM of its own, as an
  unprivileged user. cosmic's per-tool sandbox is off (`--sandbox off`),
  so the VM is the boundary: git, the network and the build all work.
- **A private address.** The container is its own Tailscale node.
  Tailscale Serve ends HTTPS and signs you in by your tailnet login, so
  there is no token and no public port.
- **A supervised server.** `serve --supervise` restarts serve on request, and
  goes back to the last release that worked when a new one fails.
- **An almost empty image.** cosmic carries its own git, HTTP, TLS
  roots and SQLite, so the image is plain `busybox`: a shell and its
  applets. Nothing is installed at start, and no package mirror is
  needed.
- **One volume and one folder.** The credentials, the sessions, the node
  state and the releases live in one named volume; the checkout is a
  folder on the Mac, mounted into the container. You can replace the
  container and keep all of it.

This guide is a recipe, not an image. The first installation seeds the
volume by hand. Names in angle brackets, such as `<node>`, are yours to
choose.

## what you need

- A Mac with Apple silicon, and Apple's
  [`container`](https://github.com/apple/container) tool installed.
- A Tailscale account, and an auth key or a browser to approve a node.
  Tailscale's HTTPS must be on for the tailnet.
- An Anthropic API key (see [the agent guide](agent.md)).
- A checkout of the repository, with the branch you want the agent to
  edit.

## why this shape

- **A container, for the Linux sandbox.** cosmic's sandbox is Linux
  only. A container gives you Linux, and a boundary around it.
- **Tailscale inside, not on the Mac.** serve trusts the
  `Tailscale-User-Login` header only on a Unix socket. The Mac's
  Tailscale app is a Network Extension, and it cannot connect to a Unix
  socket in the container. So the container runs its own `tailscaled`.
- **Userspace networking.** `tailscaled` runs with `--tun=userspace-networking`.
  Peers reach `tailscale serve` there, but nothing in the container gets
  a route into your tailnet.
- **No root at all.** The whole container runs as uid 1001, with no
  capabilities. Apple's runtime mounts masks over parts of `/proc`, and a
  user namespace may mount a `/proc` of its own (which cosmic's sandbox
  needs) only where all of it is visible, so the container is started
  with `--masked-path NONE --read-only-path NONE`: then the sandbox works
  for a user that is not root. A tmpfs at `/run` gives the user a place
  for the sockets.

Do not publish serve on a public port, and do not trust identity headers
from a proxy you do not control. Treat any turn you allow as code
execution inside the VM. Limit who can reach the node with your
tailnet's access rules, and protect the API key and the volume: keep
both out of images, logs and public backups.

## the layout

```text
container "cosmic-agent" (busybox)
  /work/releases/live agent serve --supervise    first process, uid 1001
    tailscaled                                   uid 1001, userspace networking
    /work/releases/live agent serve ...          uid 1001
  Tailscale Serve  https :443  ->  /run/cosmic/cosmic.sock  ->  serve

There are no scripts: the container's command line and serve's flags
are the whole setup.
```

The volume, `cosmic-work`, is mounted at `/work`, and the checkout over
it at `/work/cosmic`:

- `/work/cosmic`: the checkout the agent edits, a folder on the Mac
  (`~/<agent-work>`). The Mac's `git` fetches and moves it; inside, the
  agent reads and commits it with cosmic's own git, which has no fetch,
  merge or checkout. Files the agent writes show as yours on the Mac.
- `/work/home`: the agent's `HOME`. It holds the build cache and
  `settings.db` (the API key, the sign-in cookie) and `sessions.db`.
  Keep it mode 0700.
- `/work/releases/<id>/cosmic`: copied, finished tools. `live` and
  `previous` are symlinks to two of them. Never change a release in
  place.
- `/work/run`: `reload` (touch it to reload).
- `/work/tailscale`: the `tailscale` and `tailscaled` programs in `bin`,
  and the node's private `state`.

## the first installation

### 1. start the container system and make the volume

```text
container system start
container volume create -s 40G cosmic-work
```

### 2. the checkout and the builder

Clone the repository twice on the Mac: one for the agent to edit, one
for builds, so a build never reads a file the agent is halfway through:

```text
git clone -b <branch> <repository> ~/<agent-work>
git clone -b <branch> <repository> ~/<agent-build>
```

Builds run in a throwaway container with more memory than the
long-running one: `bin/zig build boot` runs a 3 GB VM out of memory, so
give the builder 4 GB and 4 CPUs. [`bin/zig`] needs only a shell, the usual
tools, `sha256sum` and `wget`, so `busybox` builds it as is. (busybox's
`wget` does not check TLS certificates; the build checks each download's
SHA-256 against its pin, which is what matters.) Make a volume for the
builder's caches, so a build compiles only what changed: a cold boot
takes about 5 minutes, a warm one with nothing changed, seconds.

```text
container volume create -s 20G cosmic-build-cache
```

### 3. build the first release

```text
container run --rm -c 4 -m 4G -w /src -v ~/<agent-build>:/src \
  -v cosmic-build-cache:/root/.cache busybox:musl sh -c '
    export HOME=/root
    bin/zig build boot
    out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")
    cp "$out/bin/cosmic" /src/.cosmic-linux'
```

### 4. seed the volume

Put these in a folder on the Mac, `~/<seed>`:

1. `cosmic`: the tool just built (`~/<agent-build>/.cosmic-linux`).
2. `tailscale` and `tailscaled` for arm64 Linux, from
   `pkgs.tailscale.com/stable` (they are static). Check the tarball's
   SHA-256 against a trusted value before you unpack it.

Then copy them in, from a container that mounts the volume while nothing
else does (two VMs writing one ext4 volume corrupt it):

```text
container run --rm -v cosmic-work:/work -v ~/<seed>:/seed busybox:musl sh -c '
  set -e
  id=first
  mkdir -p /work/run /work/home /work/tailscale/bin /work/releases/$id
  cp /seed/tailscale /seed/tailscaled /work/tailscale/bin/
  cp /seed/cosmic /work/releases/$id/cosmic
  ln -s /work/releases/$id/cosmic /work/releases/live
  ln -s /work/releases/$id/cosmic /work/releases/previous
  chown -R 1001:1001 /work/home /work/run /work/releases /work/tailscale
  chmod -R go-rwx /work/home /work/run /work/releases'
```

Do not point `live` at a build directory. A rebuild can replace that
file while serve still runs it.

### 5. the command

The container runs one command, as uid 1001. With `--supervise`, serve
keeps itself up:

```text
/work/releases/live agent serve --supervise \
  --tailscaled /work/tailscale --releases /work/releases \
  --restart-file /work/run/reload \
  --commands --sandbox off \
  --socket /run/cosmic/cosmic.sock \
  --login <your-tailnet-login> \
  --origin https://<node>.<tailnet>.ts.net \
  --assets /work/cosmic/cmd/cosmic/static/agent
```

The supervisor does these, in turn:

- **Make serve's directories.** It makes serve's `HOME` and the
  directories of `--socket` and `--restart-file` (their parents 0755,
  each 0700). (Run as root with `--user uid:gid`, it would also unmount
  the `/proc` masks itself and drop to that user; a container started as
  the user, as here, has no need.)
- **Run tailscaled.** `--tailscaled <dir>` keeps `<dir>/bin/tailscaled`
  up in userspace networking, with its state in `<dir>/state`, its log
  in `<dir>/tailscaled.log`, and its socket at
  `/run/tailscale/tailscaled.sock`. It outlives serve's restarts.
- **Start serve from `live`, and start it again.** serve watches the
  restart file itself. It waits for ongoing turns to end, up to ten
  minutes, removes the file, and exits, and the supervisor starts
  `live` again. An approved restart onto a new tool keeps it under
  `--releases` and points `live` at it first.
- **Roll back.** If serve exits with an error, or starts more than three
  times in 60 seconds, it points `live` back at `previous` and swaps the
  two links. It rolls back once only: if the older release fails too
  before it has run 60 seconds, it keeps it and retries with a wait that
  starts at 30 seconds and doubles to 5 minutes.
- **Stop cleanly** on `TERM`: serve ends its turns and exits, then
  tailscaled stops, then the supervisor.

It writes what it does to standard error, which `container logs
cosmic-agent` shows.

The flags, in turn: `--commands` lets snippets run programs, `--sandbox
off` leaves isolation to the VM, `--socket` and `--login` make serve
listen on a Unix socket and sign in your tailnet login from the header
Tailscale Serve sets, `--origin` is the address your browser opens, and
`--assets` makes serve read the page from the checkout on each request.

Two other ways to reach serve:

- **serve files Serve itself.** `--reach tailnet`, in place of
  `--socket`, `--login` and `--origin`, makes serve file Tailscale Serve
  for the node's name at a private socket, and take it down when it
  stops. It signs in the node owner's login (a tagged node needs
  `--login`). The `serve --bg` step below is then not needed, but
  tailscaled must let serve's user change Serve: set it as tailscaled's
  operator (`tailscale set --operator=...`) once.
- **No Tailscale.** Publish the port on the Mac's loopback alone
  (`container run -p 127.0.0.1:8765:8765 ...`), and run serve with
  `--bind 0.0.0.0`. Open the URL serve prints; `serve --url` prints it
  again, and it stays the same from run to run.

### 7. start it, and join the tailnet

```text
container run -d --name cosmic-agent --user 1001:1001 \
  --masked-path NONE --read-only-path NONE --tmpfs /run -c 2 -m 3G \
  -v cosmic-work:/work -v ~/<agent-work>:/work/cosmic -w /work/cosmic \
  -e HOME=/work/home -e USER=agent -e PATH=/bin:/usr/bin -e LANG=C.UTF-8 \
  -e TS_DEBUG_MTU=1200 \
  busybox:musl <the command of step 5>
```

`--user 1001:1001` runs everything as that user, with no capabilities.
`--masked-path NONE --read-only-path NONE` leave `/proc` unmasked, so
cosmic's sandbox can mount one of its own; `--tmpfs /run` is where
tailscaled's and serve's sockets go. Everything under `/work` but the
checkout must belong to uid 1001 (step 4). `TS_DEBUG_MTU=1200` keeps
tailscaled's packets within the container's link: Apple's runtime gives it
an MTU of 1280, which is also tailscaled's own, so each full packet,
once WireGuard wraps it, is too big for the link and goes in fragments. A
small request still works, but a page of a few hundred KB crawls to a
phone on the tailnet (tens of KB a second) and looks as if it never loads.

On the first start only, sign the container's node in and set up HTTPS:

```text
container exec -it cosmic-agent /work/tailscale/bin/tailscale \
  --socket=/run/tailscale/tailscaled.sock up --hostname=<node>
container exec cosmic-agent /work/tailscale/bin/tailscale \
  --socket=/run/tailscale/tailscaled.sock serve --bg --https=443 \
  unix:/run/cosmic/cosmic.sock
```

Approve the node in the tailnet if it asks. Check that the address
`serve` prints is the one in `--origin`. Open it in a browser on a
device signed in as the login you gave `--login`. Set the API key in
the page's settings (or with `cosmic agent login anthropic` in the container). It goes to `settings.db` in `/work/home`.

The node state and the Serve configuration stay on the volume. A
replaced container with the same volume does not need `up` again.

### 8. start it at login (optional)

A LaunchAgent can start the container when you log in. Save this as
`~/Library/LaunchAgents/<reverse-dns>.cosmic-agent.plist`, with a label
of your own and a log folder that exists, and load it with
`launchctl load`:

```text
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string><reverse-dns>.cosmic-agent</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string><string>-c</string>
    <string>/usr/local/bin/container system start &amp;&amp; /usr/local/bin/container start cosmic-agent</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string><log-folder>/container-start.log</string>
  <key>StandardErrorPath</key><string><log-folder>/container-start.log</string>
</dict>
</plist>
```

## changing things from inside the agent

Give the agent its own steps in `/work/cosmic/CLAUDE.md`: the paths
above, how to reload, and never to signal the supervisor, which stops
the container. Keep that file out of git (add it to `.git/info/exclude`).
There are three ways to change what runs, from fastest to slowest.

- **The page.** The page is plain files in
  `cmd/cosmic/static/agent/`. serve reads them on every request, and an
  open page reloads within a second of an edit. No build, no reload.
- **A `.tl` file, restarted in place.** `Host.restart("why", { overlay
  = true })`, or `/restart overlay`, asks the person. Approved, serve
  compiles the `.tl` files that differ from the tool that runs and
  starts itself again on them, keeping its pid. About 2 seconds from
  the prompt to the change on the page.
- **A release.** Use this for a risky change, a change to the C core, or
  a deployment that should last. The steps are:

```text
bin/cosmic fix <changed-paths>
bin/cosmic test <relevant-test-file>
out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")
"$out/bin/cosmic" --version
id=$(date -u +%Y%m%dT%H%M%S)        # no git program here: name it by time
mkdir -p /work/releases/$id
cp "$out/bin/cosmic" /work/releases/$id/cosmic
ln -sfn "$(readlink /work/releases/live)" /work/releases/previous.new
mv -f /work/releases/previous.new /work/releases/previous
ln -sfn /work/releases/$id/cosmic /work/releases/live.new
mv -f /work/releases/live.new /work/releases/live
touch /work/run/reload
```

Use a new release path for each build. The renames make each link change
atomic, but the two links do not change together, so leave `previous`
alone until the new release is in place.

Two rules for every reload:

- **Reload last.** Make the reload the last step of a turn. serve waits
  for the turn to end, so the agent cannot watch its own restart. Check
  `container logs cosmic-agent` and send a new prompt in the next turn. A
  line `rolled back` means the new release failed. The supervisor does
  not roll back a server that stays up but misbehaves: if that happens,
  set `live` to a good release and touch `/work/run/reload`.
- **Back up first.** Before a reload that changes the database schema,
  or any risky one, copy `sessions.db` with SQLite's `VACUUM INTO`, not
  `cp`, because serve has it open. There is no `sqlite3` program; the
  release runs the statement through [`cosmic.sqlite`]:

```text
/work/releases/live -e 'local Sqlite = require("cosmic.sqlite")
  local db = assert(Sqlite.open("/work/home/.local/share/cosmic/agent/sessions.db"))
  assert(db:exec("VACUUM INTO '"'"'/work/home/sessions-backup.db'"'"'"))'
```

## deploying a new release from the Mac

Do not build in the long-running container: `bin/zig build boot` runs
the 3 GB VM out of memory. And do not mount `cosmic-work` in a second
container while `cosmic-agent` runs. Build on the Mac's side instead:

1. **Build.** `git -C ~/<agent-build> pull --ff-only`, then the builder
   as in step 3. With a warm cache this takes seconds plus what changed.
2. **Move the checkout.** Check `git -C ~/<agent-work> status` first:
   the agent may have left work there. Then fast-forward it to the
   built commit, so the page's files match the tool. If the agent made
   commits of its own, keep a branch at them and rebase them onto the
   new commit.
3. **Back up `sessions.db`**, as above.
4. **Pipe the tool in**, owned by uid 1001, then flip the links and touch
   `/work/run/reload` as in the release steps above:

```text
id=$(git -C ~/<agent-build> rev-parse --short HEAD)
container exec -i --user 1001:1001 cosmic-agent sh -c "
    umask 077; mkdir -p /work/releases/$id
    cat > /work/releases/$id/cosmic; chmod 700 /work/releases/$id/cosmic" \
  < ~/<agent-build>/.cosmic-linux
```

serve waits for the agent's turn to end before it restarts. Only one
build or test run should use a checkout at a time.

## replacing the container

The volume and the checkout hold everything that matters, so recreate
the container freely:

```text
container stop cosmic-agent
container rm cosmic-agent
container run ... (as in step 7)
```

Do not remove the volume. The supervisor is the release `live` itself,
so a new release also changes the supervisor, but only once the
container starts again: a reload restarts serve, not the supervisor.
Keep a backup of the volume.

## see also

- [the agent guide](agent.md): the key, the sandbox, sessions.
- `cosmic help agent`: the options of `serve`.
- `cosmic docs cosmic.agent.sessions`: what `sessions.db` keeps.

[`bin/zig`]: ../../bin/zig
[`cosmic.sqlite`]: ../../cosmic/sqlite.tl
