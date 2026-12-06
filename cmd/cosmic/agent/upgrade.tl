--- A running chat moving onto a newer cosmic: it notes the file its restart command runs ([`Base.tool_program`]) as
--- it starts, and once that file is another (an install renamed a new one over it) or the person asks (/upgrade), it
--- ends its agent between turns and replaces itself ([`Proc.exec`]) with the command line that starts it again, as
--- herdr's resume would after a reboot. The process id stays, so the terminal and herdr's resume record stay too.
---
--- An install must put the new file in place by a rename: one copied over a running cosmic breaks every chat that
--- runs it, as they read their own file as they go.
---
--- A held chat (cosmic's own, in the sandbox) cannot replace the process outside it: they hand the upgrade over
--- ([`Upgrade.Handoff`]), and the process outside starts the chat again ([`cmd.cosmic.agent.held`]).

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local type Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local sys = require("cosmic.sys")

local record Upgrade
  --- What [`Upgrade.watch`] returns: the file a chat's restart runs and what it was when the chat started.
  record Watch
    --- The file's path.
    path: string
    --- The file as it was: device, inode and size, joined ([`Upgrade.mark`]).
    mut was: string
    --- When it was last looked at ([`Clock.monotonic_ns`]).
    mut looked: integer
    --- Whether the person asked to upgrade now, newer file or not (/upgrade).
    mut asked: boolean
  end
  --- The files a held chat and the process outside it hand an upgrade over by, side by side: `<base>.ask` (the chat
  --- asks, with its session's number), `<base>.due` (outside: the newest cosmic starts, go) and `<base>.bad` (outside:
  --- why it does not; the chat stays). The sandbox shows the chat cosmic's file as it was, and the process outside is
  --- what starts again, so it watches the file, checks the new one, and builds the command line itself.
  record Handoff
    --- The files' path, but for the ending.
    base: string
    --- When the process outside last looked for an ask.
    mut looked: integer
    --- The check under way of the newest cosmic (`--version`), run beside the relay so its output never waits.
    mut checking?: Child.Handle
    --- The folder of its own that holds it, where [`Upgrade.made`] made one.
    mut dir?: string
    --- The file under check as it was when the check started ([`Upgrade.mark`]): what a go names.
    mut checked?: string
  end
  --- The exit code of a held chat that asks the process outside to start it again on the newest cosmic.
  CODE: integer
  --- The line that asks a chat to upgrade.
  LINE: string
  --- How often a chat looks at its file.
  EVERY: integer
  --- The variable that names, to a held chat, its handoff's base ([`Upgrade.Handoff`]).
  ENV: string
  --- What [`Upgrade.finish`] runs in place of [`Upgrade.ready`] and [`Proc.exec`]: a test's own.
  record Finishing
    ready: function(program: string): (string?, string)
    exec: function(argv: {string}): string
  end
  --- What [`Upgrade.finish`] returns where this process did not become the newest cosmic.
  record Finished
    --- The command line, after the program, that holds the chat again; nil where it did not ask to upgrade.
    hold?: {string}
    --- Why it did not, "" where there is nothing to say.
    why: string
  end
  --- What each handoff's folder's name begins with, then the process id that made it ([`Upgrade.made`]).
  PREFIX: string
end

Upgrade.CODE = 75
Upgrade.LINE = "/upgrade"
Upgrade.EVERY = Clock.seconds(2)
Upgrade.ENV = "COSMIC_AGENT_UPGRADE"
Upgrade.PREFIX = "agent-upgrade-"

-- The options of `cosmic agent chat` that pick its session: the restart names it by --session instead.
local PICKS: {string: boolean} = { ["--continue"] = true, ["--session"] = true, ["--new"] = true,
  ["--fork"] = true, ["--parent"] = true, ["--project"] = true }

--- The file at `path` as one string that changes when another file is put there; nil where there is none.
function Upgrade.mark(path: string): string?
  local st, _ = Fs.stat(path)
  if st == nil then return nil end
  -- No time: a touch is no new cosmic. A rename gives another inode; a copy over the file (which breaks the chats
  -- that run it anyway) most often another size.
  return table.concat({ tostring(st.dev), tostring(st.ino), tostring(st.size) }, ":")
end

--- Where a command line's program `program` ("cosmic", or a path) is: the path; nil where PATH has none, or no
--- file is at the path.
function Upgrade.path(program: string): string?
  local found, _ = Proc.find(program)
  if found == nil or Upgrade.mark(found) == nil then return nil end
  return found
end

--- A watch on `program`, the first word of the chat's restart command line (a path, or a name PATH finds: a link
--- there is followed, so a release renamed over its target counts); nil where it cannot be found. Only that file:
--- the restart runs it, whatever file this process runs.
function Upgrade.watch(program: string, now?: integer): Upgrade.Watch?
  local path = Upgrade.path(program)
  local was = if path ~= nil then Upgrade.mark(path) else nil end
  if path == nil or was == nil then return nil end
  return { path = path, was = was, looked = now or Clock.monotonic_ns(), asked = false }
end

--- Whether the chat is to upgrade: the person asked, or the file is another than at the start (looked at once each
--- [`Upgrade.EVERY`]). A file that is gone is no reason.
function Upgrade.due(w: Upgrade.Watch?, now?: integer): boolean
  if w == nil then return false end
  if w.asked then return true end
  local at = now or Clock.monotonic_ns()
  if at - w.looked < Upgrade.EVERY then return false end
  w.looked = at
  local now_mark = Upgrade.mark(w.path)
  return now_mark ~= nil and now_mark ~= w.was
end

--- Takes the file as it is now, and the person's ask as answered: due again only once another lands.
function Upgrade.seen(w: Upgrade.Watch)
  w.asked = false
  w.was = Upgrade.mark(w.path) or w.was
end

--- The words of `got` (a `cosmic agent chat` command line) that a restart keeps: every option it was given but those
--- that pick the session, in order, each value of a repeated one; no words (a first prompt).
function Upgrade.carried(got: Flags.Parsed): {string}
  local out: mut {string} = {}
  local done: mut {string: boolean} = {}
  for _, name in ipairs(got.given) do
    if PICKS[name] == nil and done[name] == nil then
      done[name] = true
      local one = got.values[name]
      if got.set[name] == true then
        out[#out + 1] = name
      else
        -- As one word: a value that begins with "-" is read as a value only so.
        for _, value in ipairs(got.all[name] or (if one ~= nil then { one } else {} end)) do
          out[#out + 1] = name .. "=" .. value
        end
      end
    end
  end
  return out
end

--- `got` (a `cosmic agent chat` command line) made to start session `id` again, in this process: the options
--- that pick a session ([`Upgrade.carried`] drops them) give way to `--session <id>`, and the words (a first prompt)
--- go.
function Upgrade.resumed(got: Flags.Parsed, id: integer)
  for name in pairs(PICKS) do
    got.set[name], got.values[name], got.all[name] = nil, nil, nil
  end
  got.values["--session"] = tostring(id)
  while #got.words > 0 do table.remove(got.words) end
end

--- The command line that starts cosmic's chat `id` again: `program`, then the options `carried` keeps.
function Upgrade.again(program: string, id: integer, carried: {string}): {string}
  local out: mut {string} = { program, "agent", "chat", "--session", tostring(id) }
  for _, word in ipairs(carried) do
    out[#out + 1] = word
  end
  return out
end

-- What a check of the program at `path` that ended so says: "" where it started.
local function said(path: string, result: Child.Result?, trouble: string): string
  if result == nil then return path .. " --version: " .. trouble end
  if result.ok then return "" end
  return path .. " --version " .. (if result.code ~= nil then "exited " .. tostring(result.code) else "ended" end)
end

--- Whether the program at `path` starts: `path --version` exits 0 within five seconds. Else why not.
function Upgrade.runs(path: string): boolean, string
  local done, why = Child.run({ path, "--version" }, { timeout_ns = Clock.seconds(5), stdout = "null",
    stderr = "null" })
  local trouble = said(path, done, tostring(why))
  if trouble ~= "" then return false, trouble end
  return true, ""
end

--- The file `program` names (a path, or a name PATH finds), once it starts ([`Upgrade.runs`]): checked before a chat
--- ends its agent for it. Else nil and why not.
function Upgrade.ready(program: string): (string?, string)
  local path = Upgrade.path(program)
  if path == nil then return nil, "no " .. program .. " found" end
  local ok, why = Upgrade.runs(path)
  if not ok then return nil, why end
  return path, ""
end

--- Replaces this process with `argv`, its program found on PATH ([`Proc.exec`], or `exec` where a test gives one).
--- Returns only where it cannot, with why; the watch, given, then takes the file as it is, so the chat does not try
--- again until another lands. Check the program first ([`Upgrade.ready`]), and pass the path it found as `argv[1]`, so
--- the file checked is the file run.
function Upgrade.restart(argv: {string}, w?: Upgrade.Watch, exec?: function(argv: {string}): string): string
  local program = argv[1]
  local path = if program ~= nil then Upgrade.path(program) else nil end
  local why: string
  if path == nil then
    why = "no " .. tostring(program) .. " found"
  else
    local command: mut {string} = { path }
    for i = 2, #argv do
      command[#command + 1] = argv[i]
    end
    why = if exec ~= nil then exec(command) else tostring(Proc.exec(command)) end
  end
  if w ~= nil then Upgrade.seen(w) end
  return why
end

--- The handoff at `base`.
function Upgrade.handoff(base: string): Upgrade.Handoff
  return { base = base, looked = 0 }
end

local function there(path: string): boolean
  local st, _ = Fs.status(path)
  return st ~= nil and st.exists
end

-- The text of the handoff file at `path`, which the sandbox may write: read only where it is a regular file of at
-- most 64 bytes, opened not to wait and not through a link, so a pipe, a device or a link is refused, never waited on
-- or read without end. Nil else.
local function small(path: string): string?
  local fd, _, _ = sys.open(path, sys.O_RDONLY | sys.O_NONBLOCK | sys.O_NOFOLLOW)
  if fd == nil then return nil end
  local text: string? = nil
  local st, _, _ = sys.fstat(fd)
  if st ~= nil and st.kind == "file" and st.size <= 64 then
    local chunk, _, _ = sys.read(fd, 64)
    text = chunk
  end
  local _, _ = sys.close(fd)
  return text
end

--- Outside: removes the handoff's files, at the start and at the end of a held chat, and ends a check under way.
function Upgrade.clear(h: Upgrade.Handoff)
  local checking = h.checking
  if checking ~= nil then
    h.checking = nil
    local _, _ = checking:close()
  end
  for _, ending in ipairs({ ".ask", ".due", ".bad" }) do
    local _, _ = Fs.remove(h.base .. ending)
  end
end

--- Outside, each turn of the relay: once `w`'s file is another or the chat asks, and nothing is answered yet, starts
--- a check that `program` (the restart's) starts, taking the file as seen; once the check ends, says so: `.due`, else
--- `.bad` with why.
function Upgrade.answer(h: Upgrade.Handoff, w: Upgrade.Watch?, program: string, now?: integer)
  local checking = h.checking
  if checking ~= nil then
    local state, trouble = checking:try_wait()
    if state ~= nil and not state.finished then return end
    h.checking = nil
    local _, _ = checking:close()
    local why = said(program, if state ~= nil then state.result else nil end, tostring(trouble))
    -- Go names the file checked, as it was when the check started: one renamed over it since is checked anew.
    local mark = h.checked or ""
    h.checked = nil
    local _, _ = Fs.write(h.base .. (if why == "" then ".due" else ".bad" end), if why == "" then mark else why end,
      0x180)
    return
  end
  local at = now or Clock.monotonic_ns()
  if at - h.looked < Upgrade.EVERY // 8 then return end
  h.looked = at
  local dropped = false
  if there(h.base .. ".due") then
    -- A go that names another file than the one there now (or no file: the sandbox wrote it) is dropped.
    local due = small(h.base .. ".due")
    local path = Upgrade.path(program)
    if due ~= nil and path ~= nil and Upgrade.mark(path) == due then return end
    local _, _ = Fs.remove(h.base .. ".due")
    dropped = true
  end
  if there(h.base .. ".bad") then return end
  -- A go dropped above is checked anew, file seen or not.
  if not dropped and not Upgrade.due(w, at) and not there(h.base .. ".ask") then return end
  if w ~= nil then Upgrade.seen(w) end
  local path = Upgrade.path(program)
  local started: Child.Handle? = nil
  local why = "no " .. program .. " found"
  if path ~= nil then
    local handle, trouble = Child.start({ path, "--version" }, { timeout_ns = Clock.seconds(5), stdout = "null",
      stderr = "null" })
    started, why = handle, tostring(trouble)
  end
  if started == nil then
    local _, _ = Fs.write(h.base .. ".bad", why, 0x180)
  else
    h.checking = started
    h.checked = if path ~= nil then Upgrade.mark(path) else nil end
  end
end

--- Outside, at the start: removes the handoff folders in `dir` of processes no longer `alive` (by their process id).
function Upgrade.sweep(dir: string, alive: function(pid: integer): boolean)
  local names, _ = Fs.list(dir)
  for _, name in ipairs(names or {}) do
    local digits = name:match("^" .. (Upgrade.PREFIX:gsub("%-", "%%-")) .. "(%d+)%-")
    local pid = if digits ~= nil then math.tointeger(tonumber(digits)) else nil end
    if pid ~= nil and not alive(pid) then local _, _ = Fs.remove_tree(dir .. "/" .. name) end
  end
end

--- Outside: a handoff for this process (`pid`) in a folder of its own in the temporary directory, which the held
--- chat's sandbox alone is given (each sandbox has a /tmp of its own, and no other sandbox is given this folder), so
--- no other chat can write it. Removes what dead processes left first. Nil and why where it cannot be made.
--- `under`, given, in place of the temporary directory: a test's own.
function Upgrade.made(pid: integer, alive: function(pid: integer): boolean, under?: string): (Upgrade.Handoff?, string)
  local base = under or Fs.temp_dir()
  Upgrade.sweep(base, alive)
  local dir, why, _ = sys.mkdtemp(base .. "/" .. Upgrade.PREFIX .. tostring(pid) .. "-XXXXXX")
  if dir == nil then return nil, tostring(why) end
  local h = Upgrade.handoff(dir .. "/chat")
  h.dir = dir
  return h, ""
end

--- Outside: ends the handoff: a check under way, its files and its folder.
function Upgrade.close(h: Upgrade.Handoff)
  Upgrade.clear(h)
  local dir = h.dir
  if dir ~= nil then local _, _ = Fs.remove_tree(dir) end
end

--- Outside, once the held chat exited `code`, ends the handoff ([`Upgrade.close`]); where the chat asked and was told
--- go ([`Upgrade.taken`]), becomes the newest
--- cosmic (`program`, checked again), started as `chat --session <id>` and the options `carried` keeps. Returns only
--- where it did not.
function Upgrade.finish(h: Upgrade.Handoff, code: integer, program: string, carried: {string}, o?: Upgrade.Finishing):
    Upgrade.Finished
  local id = if code == Upgrade.CODE then Upgrade.taken(h) else nil end
  -- Ended before the exec, its folder too: the process id stays, so no later sweep would take it.
  Upgrade.close(h)
  if id == nil then
    return { why = if code == Upgrade.CODE then "the chat asked to start again but was not told to" else "" end }
  end
  local ready = if o ~= nil then o.ready else Upgrade.ready end
  -- Checked here, as the sandbox may write the go itself, and the file may be another since: the file checked is
  -- the file run. Where it does not start, or cannot be run, the chat is held again on its session.
  local path, why = ready(program)
  if path ~= nil then
    why = Upgrade.restart(Upgrade.again(path, id, carried), nil, if o ~= nil then o.exec else nil end)
  end
  return { hold = { table.unpack(Upgrade.again(program, id, carried), 2) }, why = why }
end

--- Inside: whether the process outside answered (go, or why not): then the chat asks ([`Upgrade.ask`]).
function Upgrade.answered(h: Upgrade.Handoff): boolean
  return there(h.base .. ".due") or there(h.base .. ".bad")
end

--- Inside: asks the process outside to start session `id` again. [`Upgrade.CODE`] where it said go: the chat exits
--- with it. Else nil and why not, "" while it has not answered yet (it answers within a moment; [`Upgrade.answered`]).
function Upgrade.ask(h: Upgrade.Handoff, id: integer): (integer?, string)
  local bad, _ = Fs.read(h.base .. ".bad")
  if bad ~= nil then
    local _, _ = Fs.remove(h.base .. ".bad")
    local _, _ = Fs.remove(h.base .. ".ask")
    return nil, bad
  end
  local wrote, why = Fs.write(h.base .. ".ask", tostring(id), 0x180)
  if not wrote then return nil, tostring(why) end
  if there(h.base .. ".due") then return Upgrade.CODE, "" end
  return nil, ""
end

--- Outside, once the chat exited [`Upgrade.CODE`]: the number of the session it asked to start again; nil else.
--- Clears the handoff. No go is needed here: the sandbox can write `.due` too, and one an install dropped since the
--- chat took it is no reason to end the chat. What keeps the boundary is that the process outside builds the command
--- line itself, from its own options and this number alone, and checks the program again before it runs it
--- ([`Upgrade.finish`]).
function Upgrade.taken(h: Upgrade.Handoff): integer?
  local text = small(h.base .. ".ask")
  Upgrade.clear(h)
  local digits = if text ~= nil then text:match("^(%d+)$") else nil end
  if digits == nil then return nil end
  return math.tointeger(tonumber(digits))
end

return Upgrade
