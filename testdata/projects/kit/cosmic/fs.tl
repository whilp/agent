--- Files and directories.
---
--- Every call goes through the syscall table, so one call behaves the
--- same on Linux and on macOS. Every fallible call that produces a value
--- ([`Fs.read`], [`Fs.stat`], [`Fs.status`], [`Fs.list`], [`Fs.walk`],
--- [`Fs.create`], [`Fs.dir`], [`Fs.cache_dir`] and the rest) returns
--- `(T) | (nil, Failure)`: the value alone, or nil and a [`Failure`] that
--- names the path and the errno (0 where no system call failed, as for
--- `relative`, which reads nothing). A refusal of [`Fs.cache_dir`],
--- [`Fs.program_cache_dir`] or [`Fs.data_dir`] before any directory is
--- known (no absolute base, or a bad name) names no path. A predicate ([`Fs.in_place`]) has
--- the same shape, with false a valid result. [`Fs.write`],
--- [`Fs.write_output`], [`Fs.mkdirs`], [`Fs.remove`],
--- [`Fs.remove_tree`], [`Fs.rename`], [`Fs.chmod`], [`Fs.symlink`],
--- [`Fs.set_mtime`], [`Fs.append`], [`Fs.copy_tree`], [`Fs.put`],
--- [`Fs.fsync`] and [`Fs.close`] only have an effect, and return
--- `(true) | (nil, Failure)`. A call on a descriptor ([`Fs.take`],
--- [`Fs.put`], [`Fs.fsync`], [`Fs.close`]) names no path.
---
--- A descriptor from [`Fs.open_read`] or [`Fs.open_write`] is a plain
--- integer, closed with [`Fs.close`], so a `<close>` variable cannot hold
--- it. One holds a value whose type has a [`__close`] metamethod, written
--- `local h <close> = assert(Child.start(argv, { timeout_ns = Child.FOREVER }))`: `assert` narrows the
--- `T | nil` an opener returns, which `<close>` refuses, to `T`.
---
--- `basename`, `dirname`, `within` and `relative` work on a path's
--- text alone and read nothing. The first three cannot fail, so each
--- returns a plain value. `relative` returns nil and a Failure, with
--- errno 0, when the path is not within the directory.
---
--- The syscall table itself is [`cosmic.sys`]. A call this module does not
--- wrap -- `lstat`, `chdir`, `pread` and others -- is there, and
--- `cosmic docs cosmic.sys` lists every one.

local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local sys = require("cosmic.sys")

--- A private directory made by [`Fs.scratch`], removed with everything
--- in it when a `<close>` variable holding it ends its scope.
--- The failure of a call on `path` that returned `why` and `errno`.
local function dir_failure(errno: integer, why: string, path: string): Failure
        error("fs: mode " .. tostring(mode) .. " is outside 0 to 0xfff", 2)
      error("fs: mode " .. tostring(mode) .. " is outside 0 to 0xfff", 2)
