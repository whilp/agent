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
local HostCalls = require("cmd.cosmic.agent.host_calls")
local Json = require("cosmic.json")
local Proc = require("cosmic.proc")
local sys = require("cosmic.sys")
local type Session = require("cmd.cosmic.agent.session")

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
  end, Attach.look)
end

-- herdr: the views beside sessions.db, in `<data>/agent/herdr/`, where a held chat may write; reports by OSC on
-- standard output, or (held, on Linux) as lines the process outside the sandbox relays ([`Front.lines`]).
local function herdr(r: Run, terminal: string, again?: {string}, carried?: {string}, app?: string): ChatFiles.Chat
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
    -- The tool by name where PATH finds it, as an upgrade starts the chat again (cmd.cosmic.agent.upgrade).
    front = Herdr.direct({ put = function(text: string) local _, _ = Base.put(text) end,
      token = r.io.env("OSC7577_TOKEN"), pid = Proc.pid(), program = Base.tool_program(), cwd = Base.cwd(r), app = app,
      again = again, carried = carried,
      -- A label hc could not set is written to the chat's perf log, and tried again ([`Herdr.Direct`]).
      label = function(key: string, value: string): (boolean, string)
        if terminal == "" then return false, "no terminal" end
        local said, code = Herdr.hc({ "label", terminal, key .. "=" .. value })
        if code == 0 then return true, "" end
        local why = (said:gsub("%s+$", ""))
        local line, _ = Json.encode({ trouble = "hc label " .. key, why = why })
        if perf ~= nil and line ~= nil then local _, _ = Fs.append(perf, line .. "\n", 0x180) end
        return false, why
      end })
  end
  return ChatFiles.open({ name = terminal, front = front, dir = dir, clock = Clock.monotonic_ns,
    pictures = pictures_of(data), briefs = { [HerdrView.HELP_ROLE] = Herdr.HELP_BRIEF }, write = write,
    log = function(line: string)
      if perf ~= nil then local _, _ = Fs.append(perf, line, 0x180) end
    end })
end

--- The chat's files and front, or nil where no frontend reads them, with why where one asked and cannot be served
--- (COSMIC_CHAT_DIR relative, or set without COSMIC_CHAT_NAME): "" where none asked. `again` is the whole command line,
--- program first, that a frontend which starts chats again (herdr) runs to start this one again; nil for cosmic's
--- chat, which it starts again as `chat --session <id>` with the options `carried` keeps (cmd.cosmic.agent.upgrade).
--- `app` names the agent where the frontend shows a program (the kind's `app`); cosmic's where nil.
function Fronts.open(r: Run, again?: {string}, carried?: {string}, app?: string): (ChatFiles.Chat?, string)
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal ~= nil and terminal ~= "" then return herdr(r, terminal, again, carried, app), "" end
  -- Any other frontend: it names the folder it reads and the chat's name, and hears nothing else.
  local dir, name = r.io.env("COSMIC_CHAT_DIR"), r.io.env("COSMIC_CHAT_NAME")
  if dir == nil or dir == "" then return nil, "" end
  -- An absolute folder: a held chat's sandbox keeps it writable by that path (cmd.cosmic.agent.held).
  if dir:sub(1, 1) ~= "/" then
    return nil, "COSMIC_CHAT_DIR must be an absolute folder, not " .. dir
  end
  if name == nil or name == "" then
    return nil, "COSMIC_CHAT_DIR is set but COSMIC_CHAT_NAME is not"
  end
  local made, why = Fs.mkdirs(dir, 0x1c0)
  if made == nil then return nil, dir .. ": " .. tostring(why) end
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  return ChatFiles.open({ name = name, front = Front.none(), dir = dir, clock = Clock.monotonic_ns,
    pictures = pictures_of(data), write = write }), ""
end

--- The terminals around the chat, where its frontend gives them (herdr: HC_TERMINAL_ID), with the model `model` a
--- helper takes; nil elsewhere, and for a held chat that nothing outside answers. Held, each call goes to the process
--- outside the sandbox ([`HostCalls.asking`]), which makes the calls file only where it answers it
--- (cmd.cosmic.agent.held). `full`: whether the chat may run any of the frontend's commands, as its runs may run
--- anything.
function Fronts.terminals(r: Run, model: string?, full: boolean): Session.Terminals?
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then return nil end
  local brief = Herdr.terminals_brief(terminal, full)
  if r.io.env("COSMIC_AGENT_HELD") == "1" then
    local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
    if data == nil then return nil end
    local calls = HostCalls.calls_path(data, terminal)
    local there, _ = Fs.status(calls)
    if there == nil or not there.exists then return nil end
    local n = 0
    local ask = HostCalls.asking({
      append = function(line: string) local _, _ = Fs.append(calls, line, 0x180) end,
      read = function(path: string): string?
        local text, _ = Fs.read(path)
        return text
      end,
      remove = function(path: string) local _, _ = Fs.remove(path) end,
      answer_path = function(id: string): string
        return HostCalls.answer_path(data, terminal, id)
      end,
      id = function(): string
        n = n + 1
        return tostring(Proc.pid()) .. "-" .. tostring(n)
      end,
      sleep = function(ns: integer) local _, _ = sys.nanosleep(ns) end, clock = Clock.monotonic_ns })
    return { serve = Herdr.waiting(ask, function(ns: integer) local _, _ = sys.nanosleep(ns) end, Clock.monotonic_ns),
      brief = brief }
  end
  local program, _ = Proc.executable()
  return { serve = Herdr.unheld({ terminal = terminal, program = program or "cosmic", model = model, run = Herdr.hc,
    full = full }), brief = brief }
end

return Fronts
