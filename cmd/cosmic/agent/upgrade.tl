--- A running chat moving onto a newer cosmic: it notes the file its restart command runs ([`Base.tool_program`]) as
--- it starts, and once that file is another (an install renamed a new one over it) or the person asks (/upgrade), it
--- ends its agent between turns and replaces itself ([`Proc.exec`]) with the command line that starts it again, as
--- herdr's resume would after a reboot. The process id stays, so the terminal and herdr's resume record stay too.
---
--- An install must put the new file in place by a rename: one copied over a running cosmic breaks every chat that
--- runs it, as they read their own file as they go.
---
--- A held chat (cosmic's own, in the sandbox) cannot replace the process outside it: it exits [`Upgrade.CODE`], and
--- the process outside starts the chat again ([`cmd.cosmic.agent.held`]).

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")

local record Upgrade
  --- What [`Upgrade.watch`] returns: the file a chat's restart runs and what it was when the chat started.
  record Watch
    --- The files: the one this process runs, and the one its restart runs where that is another (a wrapper).
    paths: {string}
    --- Each file as it was: device, inode, size and time, joined.
    mut was: {string}
    --- When they were last looked at ([`Clock.monotonic_ns`]).
    mut looked: integer
    --- Whether the person asked to upgrade now, newer file or not (/upgrade).
    mut asked: boolean
    --- A file whose being there says a newer cosmic is there: what the process outside a held chat writes, as the
    --- sandbox shows the chat its file as it was ([`Upgrade.flagged`]).
    flag?: string
  end
  --- The exit code of a held chat that asks the process outside to start it again on the newest cosmic.
  CODE: integer
  --- The line that asks a chat to upgrade.
  LINE: string
  --- How often a chat looks at its file.
  EVERY: integer
  --- The variable that names, to a held chat, the file it leaves its restart command line in (a word a line) before
  --- it exits [`Upgrade.CODE`].
  FILE_ENV: string
  --- What the flag beside that file adds to its name ([`Upgrade.flagged`]).
  DUE: string
  --- What the file that says why the newest cosmic does not start adds to its name: there, a held chat stays.
  BAD: string
end

Upgrade.CODE = 75
Upgrade.LINE = "/upgrade"
Upgrade.EVERY = Clock.seconds(2)
Upgrade.FILE_ENV = "COSMIC_AGENT_RESTART"
Upgrade.DUE = ".due"
Upgrade.BAD = ".bad"

--- The file at `path` as one string that changes when another file is put there or it changes; nil where there is none.
function Upgrade.mark(path: string): string?
  local st, _ = Fs.stat(path)
  if st == nil then return nil end
  return table.concat({ tostring(st.dev), tostring(st.ino), tostring(st.size), tostring(st.mtime),
    tostring(st.mtime_ns) }, ":")
end

--- Where a command line's program `program` ("cosmic", or a path) is: the path; nil where PATH has none, or no
--- file is at the path.
function Upgrade.path(program: string): string?
  local found, _ = Proc.find(program)
  if found == nil or Upgrade.mark(found) == nil then return nil end
  return found
end

--- A watch on the file this process runs and on `program`, the first word of the chat's restart command line (a path,
--- or a name PATH finds); nil where neither can be read.
function Upgrade.watch(program: string, now?: integer): Upgrade.Watch?
  local paths: mut {string} = {}
  local was: mut {string} = {}
  local running, _ = Proc.executable()
  for _, path in ipairs({ running or "", Upgrade.path(program) or "" }) do
    local mark = if path ~= "" and path ~= paths[1] then Upgrade.mark(path) else nil end
    if mark ~= nil then
      paths[#paths + 1], was[#was + 1] = path, mark
    end
  end
  if #paths == 0 then return nil end
  return { paths = paths, was = was, looked = now or Clock.monotonic_ns(), asked = false }
end

--- A watch, for a held chat, on the file `flag` that the process outside writes once a newer cosmic is there.
function Upgrade.flagged(flag: string, now?: integer): Upgrade.Watch
  return { paths = {}, was = {}, looked = now or Clock.monotonic_ns(), asked = false, flag = flag }
end

--- Whether the chat is to upgrade: the person asked, a file is another than at the start, or the flag is there
--- (looked at once each [`Upgrade.EVERY`]). A file that is gone is no reason.
function Upgrade.due(w: Upgrade.Watch?, now?: integer): boolean
  if w == nil then return false end
  if w.asked then return true end
  local at = now or Clock.monotonic_ns()
  if at - w.looked < Upgrade.EVERY then return false end
  w.looked = at
  local flag = w.flag
  if flag ~= nil and Upgrade.mark(flag) ~= nil then return true end
  for i, path in ipairs(w.paths) do
    local now_mark = Upgrade.mark(path)
    if now_mark ~= nil and now_mark ~= w.was[i] then return true end
  end
  return false
end

--- Whether the program at `path` starts: `path --version` exits 0 within ten seconds. Else why not.
function Upgrade.runs(path: string): boolean, string
  local done, why = Child.run({ path, "--version" }, { timeout_ns = Clock.seconds(10), stdout = "null",
    stderr = "capture" })
  if done == nil then return false, tostring(why) end
  if not done.ok then
    local said = (done.stderr or ""):gsub("%s+$", "")
    return false, path .. " --version " .. (if done.code ~= nil then "exited " .. tostring(done.code) else "ended" end) ..
      (if said ~= "" then ": " .. said else "" end)
  end
  return true, ""
end

--- Replaces this process with `argv` (its program found on PATH), once the program starts ([`Upgrade.runs`]). Returns
--- only where it cannot, with why; the watch, given, then takes the file as it is, so the chat does not try again
--- until another lands.
function Upgrade.restart(argv: {string}, w?: Upgrade.Watch): string
  local program = argv[1]
  local path = if program ~= nil then Upgrade.path(program) else nil end
  local why: string
  if path == nil then
    why = "no " .. tostring(program) .. " found"
  else
    local ok, not_ok = Upgrade.runs(path)
    if ok then
      local command: mut {string} = { path }
      for i = 2, #argv do
        command[#command + 1] = argv[i]
      end
      why = tostring(Proc.exec(command))
    else
      why = not_ok
    end
  end
  if w ~= nil then Upgrade.seen(w) end
  return why
end

--- Takes the watched files as they are now, and the person's ask as answered: due again only once another lands.
function Upgrade.seen(w: Upgrade.Watch)
  w.asked = false
  local seen: mut {string} = {}
  for i, file in ipairs(w.paths) do
    seen[#seen + 1] = Upgrade.mark(file) or w.was[i] or ""
  end
  w.was = seen
end

return Upgrade
