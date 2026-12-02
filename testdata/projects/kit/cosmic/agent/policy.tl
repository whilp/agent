--- @public
--- What `cosmic agent`'s tools are held to: a [`cosmic.sandbox`] policy, made
--- from the working directory and the user's flags. run's worker runs under
--- it, as this program, needing no grant of it, and is refused the nest
--- promise (`cosmic docs cosmic.agent.worker`); so does what Host.bash runs,
--- with --commands.
---
---     local p = assert(Policy.of("/work", { mode = "write", network = false, grants = {} }))
---     assert(Sandbox.permits(p, "/work/a.txt", "write"))
---
--- The tools run in a sandbox (cosmic.sandbox), unless --sandbox off.
--- `cosmic agent policy` prints the one they would run under here, path by
--- path, with the same flags:
---
---     --sandbox write   the default: the working directory and the
---                       sandbox's home (below) are read, written and run
---                       in; the host's programs are read and run;
---                       nothing else is there
---     --sandbox read    the working directory and the home are read and
---                       run in alone
---     --sandbox off     no sandbox: the tools have your user's rights,
---                       and --network, --connect and --grant are refused
---     --network         snippets may reach the network (none by
---                       default): public addresses alone
---     --connect host:port   one more target, given again for each: an
---                       address written out may be loopback or private
---                       (`127.0.0.1:8123`), a name reaches public
---                       addresses alone, and a port of `*` opens every
---                       port
---     --grant path[:rwxc]   one more path, read alone unless the letters
---                       say more: w writes, x runs, c creates and removes;
---                       given again for each path
---
--- The host's programs are the system's (/usr, /bin, /lib and the
--- files a libc reads) and those of each directory on PATH, read and
--- run in. A bin or sbin brings the prefix that holds it (/usr/local,
--- /opt/homebrew, /opt/node22), where its programs find their
--- libraries, if the prefix is two levels deep or more, outside your
--- home, and does not hold the working directory; else the bin comes
--- alone (~/.local/bin). A directory that is or holds the working
local Fs = require("cosmic.fs")
local Sandbox = require("cosmic.sandbox")
--- Whether a file is at `path`; false where nothing is, or it cannot be looked at.
local function is_file(path: string): boolean
--- Whether a directory is at `path`; false where nothing is, or it cannot be looked at.
local function is_dir(path: string): boolean
--- The first line of `text`, its surrounding space trimmed.
local function first_line(text: string): string
--- asks of one, so a stray name ("/", a home) is not granted.
local function directory_in(file: string, named: string): string?
--- directory (a plain checkout's, in `root` already).
local function worktree_dirs(root: string): {string}
