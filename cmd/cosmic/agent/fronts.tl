--- Which frontend a chat writes for, picked from its environment, never from the agent: herdr where HC_TERMINAL_ID
--- names the chat's terminal, else any frontend that names a folder and a name (COSMIC_CHAT_DIR, COSMIC_CHAT_NAME),
--- else none. The bridge (`cosmic agent bridge`, and `cosmic agent chat`, which hosts cosmic's own agent) asks here;
--- the agent below it knows no frontend.

local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local Clock = require("cosmic.clock")
local Front = require("cmd.cosmic.agent.front")
local Fs = require("cosmic.fs")
local Herdr = require("cmd.cosmic.agent.herdr")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Proc = require("cosmic.proc")

local type Run = Base.Run

local record Fronts
end

local function write(path: string, text: string): boolean
  local wrote, _ = Fs.write(path, text, 0x180)
  return wrote == true
end

-- The chat's images no prompt attached go beside the attached ones, where a frontend draws them from.
local function pictures_of(data: string?): Attach.Pictures?
  if data == nil then return nil end
  return Attach.pictures(data .. "/agent/" .. Attach.FOLDER, Attach.read, function(path: string, bytes: string): boolean
    local made, _ = Fs.mkdirs(Fs.dirname(path), 0x1c0)
    if made == nil then return false end
    return write(path, bytes)
  end)
end

-- herdr: the views beside sessions.db, in `<data>/agent/herdr/`, where a held chat may write; reports by OSC on
-- standard output, or (held, on Linux) as lines the process outside the sandbox relays ([`Front.lines`]).
local function herdr(r: Run, terminal: string, again?: {string}): ChatFiles.Chat
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  local dir: string? = nil
  local perf: string? = nil
  if data ~= nil then
    local made, _ = Fs.mkdirs(Herdr.views_dir(data), 0x1c0)
    if made then dir = Herdr.views_dir(data) end
    local perf_made, _ = Fs.mkdirs(data .. "/agent/herdr-perf", 0x1c0)
    if perf_made then perf = Herdr.perf_path(data, terminal) end
  end
  local front: Front
  if r.io.env("COSMIC_AGENT_HELD") == "1" then
    local reports = if data ~= nil then Herdr.reports_path(data, terminal) else nil end
    front = Front.lines(function(line: string)
      if reports ~= nil then local _, _ = Fs.append(reports, line, 0x180) end
    end)
  else
    local program, _ = Proc.executable()
    front = Herdr.direct({ put = function(text: string) local _, _ = Base.put(text) end,
      token = r.io.env("OSC7577_TOKEN"), pid = Proc.pid(), program = program or "cosmic", cwd = Base.cwd(r),
      again = again })
  end
  return ChatFiles.open({ name = terminal, front = front, dir = dir, clock = Clock.monotonic_ns,
    pictures = pictures_of(data), briefs = { [HerdrView.HELP_ROLE] = Herdr.HELP_BRIEF }, write = write,
    log = function(line: string)
      if perf ~= nil then local _, _ = Fs.append(perf, line, 0x180) end
    end })
end

--- The chat's files and front, or nil where no frontend reads them. `again` is the command line a frontend that
--- starts chats again (herdr) starts, where it is not `chat --session <id>` (the bridge's).
function Fronts.open(r: Run, again?: {string}): ChatFiles.Chat?
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal ~= nil and terminal ~= "" then return herdr(r, terminal, again) end
  -- Any other frontend: it names the folder it reads and the chat's name, and hears nothing else.
  local dir, name = r.io.env("COSMIC_CHAT_DIR"), r.io.env("COSMIC_CHAT_NAME")
  if dir == nil or dir == "" or name == nil or name == "" then return nil end
  local made, _ = Fs.mkdirs(dir, 0x1c0)
  if made == nil then return nil end
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  return ChatFiles.open({ name = name, front = Front.none(), dir = dir, clock = Clock.monotonic_ns,
    pictures = pictures_of(data), write = write })
end

return Fronts
