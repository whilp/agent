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

local record Upgrade
  --- What [`Upgrade.watch`] returns: the file a chat's restart runs and what it was when the chat started.
  record Watch
    --- The file's path.
    path: string
    --- The file as it was: device, inode, size and time, joined ([`Upgrade.mark`]).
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
  end
  --- The exit code of a held chat that asks the process outside to start it again on the newest cosmic.
  CODE: integer
  --- The line that asks a chat to upgrade.
  LINE: string
  --- How often a chat looks at its file.
  EVERY: integer
  --- The variable that names, to a held chat, its handoff's base ([`Upgrade.Handoff`]).
  ENV: string
end

Upgrade.CODE = 75
Upgrade.LINE = "/upgrade"
Upgrade.EVERY = Clock.seconds(2)
Upgrade.ENV = "COSMIC_AGENT_UPGRADE"

-- The options of `cosmic agent chat` that pick its session: the restart names it by --session instead.
local PICKS: {string: boolean} = { ["--continue"] = true, ["--session"] = true, ["--new"] = true,
  ["--fork"] = true, ["--parent"] = true, ["--project"] = true }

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
        for _, value in ipairs(got.all[name] or (if one ~= nil then { one } else {} end)) do
          out[#out + 1] = name
          out[#out + 1] = value
        end
      end
    end
  end
  return out
end

--- The command line that starts cosmic's chat `id` again: `program`, then the options `carried` keeps.
function Upgrade.again(program: string, id: integer, carried: {string}): {string}
  local out: mut {string} = { program, "agent", "chat", "--session", tostring(id) }
  for _, word in ipairs(carried) do
    out[#out + 1] = word
  end
  return out
end

--- Whether the program at `path` starts: `path --version` exits 0 within five seconds. Else why not.
function Upgrade.runs(path: string): boolean, string
  local done, why = Child.run({ path, "--version" }, { timeout_ns = Clock.seconds(5), stdout = "null",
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

--- The handoff at `base`.
function Upgrade.handoff(base: string): Upgrade.Handoff
  return { base = base, looked = 0 }
end

local function there(path: string): boolean
  local st, _ = Fs.status(path)
  return st ~= nil and st.exists
end

--- Outside: removes the handoff's files, at the start and at the end of a held chat.
function Upgrade.clear(h: Upgrade.Handoff)
  for _, ending in ipairs({ ".ask", ".due", ".bad" }) do
    local _, _ = Fs.remove(h.base .. ending)
  end
end

--- Outside, each turn of the relay: once `w`'s file is another or the chat asks, and nothing is answered yet, checks
--- that `program` (the restart's) starts and says so: `.due`, else `.bad` with why, taking the file as seen.
function Upgrade.answer(h: Upgrade.Handoff, w: Upgrade.Watch?, program: string, now?: integer)
  local at = now or Clock.monotonic_ns()
  if at - h.looked < Upgrade.EVERY // 8 then return end
  h.looked = at
  if there(h.base .. ".due") or there(h.base .. ".bad") then return end
  if not Upgrade.due(w, at) and not there(h.base .. ".ask") then return end
  local path = Upgrade.path(program)
  local ok, why = false, "no " .. program .. " found"
  if path ~= nil then ok, why = Upgrade.runs(path) end
  if w ~= nil then Upgrade.seen(w) end
  local _, _ = Fs.write(h.base .. (if ok then ".due" else ".bad" end), if ok then "" else why end, 0x180)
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

--- Outside, once the chat exited [`Upgrade.CODE`]: the number of the session it asked to start again, where it asked
--- and was told go; nil else. Clears the handoff.
function Upgrade.taken(h: Upgrade.Handoff): integer?
  local text, _ = Fs.read(h.base .. ".ask")
  local go = there(h.base .. ".due")
  Upgrade.clear(h)
  local digits = if text ~= nil then text:match("^(%d+)$") else nil end
  if not go or digits == nil then return nil end
  return math.tointeger(tonumber(digits))
end

return Upgrade
