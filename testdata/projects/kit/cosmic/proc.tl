--- The running process itself: its pid, user, exit and exec, a program found on PATH, and whether a stream is a terminal.

local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local sys = require("cosmic.sys")

-- `relaunch` lives in the raw process table, under the reserved
-- `cosmic.internal.` namespace -- see cosmic/store.tl for why.
local type raw_process = require("cosmic.internal.process")

local raw = require("cosmic.internal.process")
local source_run = require("cosmic.internal.source_run")

local record Proc
  --- A named account's numeric user and primary group identifiers.
  type User = raw_process.User

  --- The message of [`Proc.user`]'s failure for a name no account has.
  NO_ACCOUNT: string

  --- What [`Proc.exec`] reads.
  record ExecOptions
    --- The program's whole environment, by name: it replaces this
    --- process's rather than adding to it. Nil inherits this process's.
    env: {string:string}
  end

  --- How to start this same program again: the executable and the
  --- arguments that must lead its command line, the environment entries
  --- to add, and the descriptors to hand the child (see
  --- [`Child.Options.fds`]).
  record Relaunch
    --- The executable and the arguments that lead the command line.
    argv: {string}
    --- Entries to add to the child's environment.
    env: {string:string}
    --- Descriptors to hand the child, as [`Child.Options.fds`] takes them.
    fds: {integer:integer}
    --- The working directory this process started in, for the child's
    --- [`Child.Options.cwd`]; nil where it could not be read then.
-- TODO: once cosmic.sys is declared (lang/declarations.tl lists the bindings) with `exit` as `never`, the new
--- added to it.
local function started(): Proc.Relaunch?, string
    error("proc: find's name is empty", 2)
