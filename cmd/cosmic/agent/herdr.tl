--- herdr ([herdr-core and herdr-app](https://github.com/herdrdev)): what `cosmic agent chat` (and `bridge`, Claude
--- Code hosted by cosmic) tells the terminal it runs in, what it writes for the cosmic mod to draw, and the mod,
--- layout and + menu entry it puts in herdr-app's home so cosmic configures itself there.
---
--- herdr-core runs each program in a terminal of its own, whose address it gives in HC_TERMINAL_ID. A program says
--- what it is doing by OSC 7501, the Program Status Protocol ([`Herdr.status`]), and how to start it again after a
--- reboot or a crash by OSC 7577, program resume ([`Herdr.resume`]), signed with the terminal's OSC7577_TOKEN. The
--- chat writes its session, as the mod draws it ([`ChatView.view`]), to `<data>/agent/herdr/<terminal>.json`, which
--- the mod watches.
---
---     local line = Herdr.status({ state = "working", app = "cosmic" })
---     assert(line == "\27]7501;state=working:app=cosmic\27\\")

local type Assets = require("cosmic.web.assets")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Front = require("cmd.cosmic.agent.front")
local Hash = require("cosmic.hash")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Json = require("cosmic.json")
local Upgrade = require("cmd.cosmic.agent.upgrade")
local Proc = require("cosmic.proc")
local sys = require("cosmic.sys")
local type Tools = require("cosmic.agent.tools")

local record Herdr
  --- A status word of OSC 7501: a front's state ([`Front.State`]). herdr-app shows idle after a turn as done until the
  --- person looks.
  type State = Front.State

  --- One OSC 7501 report: the root record of the terminal.
  record Report
    state: Herdr.State
    --- What it is blocked on (permission, question), where it says.
    kind?: Front.Waits
    --- The program's name, which herdr shows in place of the process's.
    app?: string
    --- One line on what it does, or what went wrong.
    msg?: string
  end

  --- What [`Herdr.direct`] reports with.
  record Direct
    --- Writes `text` to the terminal, as it is.
    put: function(text: string)
    --- The terminal's OSC7577_TOKEN; nil reports no resume.
    token?: string
    --- This process, which herdr-core sees in the terminal.
    pid: integer
    --- The tool, the first word of the command line resume starts.
    program: string
    --- The app name the reports carry, which names the program in herdr ([`Kinds.Kind`] `app`); cosmic's
    --- ([`HerdrView.APP`]) where nil.
    app?: string
    --- The directory resume starts it in.
    cwd: string
    --- The whole command line resume starts, where it is not `chat --session <id>` (bridge mode's).
    mut again?: {string}
    --- The options `chat --session <id>` keeps ([`Upgrade.carried`]), as an upgrade starts it again too.
    carried?: {string}
    --- The time in seconds since 1970; nil for the system's clock.
    time?: function(): integer
    --- Sets label `key` to `value` on the chat's terminal, where herdr-core keeps it for every client (`hc label`):
    --- whether it did, and why not; nil sets none. One that failed is tried again at each status report until it
    --- holds.
    label?: function(key: string, value: string): (boolean, string)
  end

  --- What [`Herdr.install`] did: the files it wrote, those it left as the person's own, and whether keys.json
  --- was not there, so the cosmic layout's keys wait for herdr to write it.
  record Installed
    written: mut {string}
    left: mut {string}
    mut keys_absent: boolean
  end

  --- One file [`Herdr.install`] keeps in herdr-app's home: its path there and what it holds.
  record File
    path: string
    text: string
  end

  --- What answers a chat's herdr calls where hc reaches herdr-core ([`Herdr.serving`]).
  record Serving
    --- The chat's own terminal (HC_TERMINAL_ID), which `run` passes on, so a helper is its child.
    terminal: string
    --- This program, which a helper runs (`<program> agent chat --new -- <task>`).
    program: string
    --- The chat's model, which a helper takes too; its default where nil.
    model?: string
    --- Runs `hc` with `args`: what it printed, and its exit code.
    run: function(args: {string}): (string, integer)
    --- Whether the chat may run any hc command (terminal.hc): only where its runs may already run anything
    --- (`--commands`, or `--sandbox off`), since hc runs programs outside the sandbox.
    full?: boolean
    --- What a wait sleeps with and times by ([`Herdr.unheld`]); the system's where nil.
    sleep?: function(ns: integer)
    clock?: function(): integer
  end

  --- The kit's version: one more each time a change to the kit (cmd/cosmic/static/herdr, KIT, KEYS, FUNCTIONS) lands,
  --- so a chat started by an older cosmic leaves a newer kit alone ([`Herdr.install`]).
  KIT_VERSION: integer
  --- The brief that follows the system prompt of a chat /help starts ([`HerdrView.HELP_ROLE`]).
  HELP_BRIEF: string
  --- The keys.json section of the cosmic layout, and its keys: herdr's keys that open a dialog open the mod's line
  --- instead: the command palette and settings at "/", help at "/help ", the terminal picker at "/go ", rename at
  --- "/rename ", close at "/close". cmd-n starts a chat as the defaults say (`cosmic agent new`), cmd-t lists the
  --- space's agents, cmd-l the spaces, alt-[ and alt-] go back and forward through what the mod showed, and
  --- cmd-shift-i plays the empty chat's intro again (to look at it).
  KEYS_SECTION: string
  KEYS: {string: string}
  --- Keys an older kit bound in the section that this one gives back to herdr, with the command each was bound to:
  --- install removes one still bound so.
  KEYS_GONE: {string: string}
  GONE: {string}
  --- The most characters of a chat's terminal title ([`Herdr.title`]): a phone's list row shows fewer.
  TITLE_MOST: integer
  --- The label on a chat's terminal that names the session it resumes (`cosmic.session=<id>`), set when the
  --- chat's agent names it: herdr-core keeps it for every client, and /agent knows the session is open.
  SESSION_LABEL: string
end

Herdr.TITLE_MOST = 60
Herdr.SESSION_LABEL = "cosmic.session"

Herdr.KIT_VERSION = 95
Herdr.HELP_BRIEF = [[
# Your role: help with cosmic in herdr

This chat helps the person use cosmic in herdr: the cosmic layout, its line, chats, bridge mode (Claude Code), the lists, the keys, and herdr itself as far as cosmic touches it. They started it with /help, and its first message is their question.

- Before your first answer, read the guide: run `print(Host.docs("doc.guides.herdr"))`. Answer from it. For cosmic itself, `Host.docs` takes a module, a function or words. Where you are in herdr, `Host.terminals()` shows the terminals around you.
- Say only what the guide or the docs say is true. Where they do not cover it, say so, and say where to look (`herdr-app --skill`, `hc --skill`, herdr's Settings).
- Keep each answer short: one or two sentences, then the exact thing to type in the line or the key to press, in backticks. One step at a time, never a long list.
- For "show me around", give the first thing to try (send a prompt in the line), then, as they go, one more each reply: `/` and the functions, `/agent` (this space's agents), `/tab new` (a new agent, cosmic or Claude Code), `/space` and `/space new`, `/theme`.
- They type in this chat's own line: `/agent` and `/space` offer the agents and spaces to pick from right there, above the line; Esc puts them away.
]]
Herdr.KEYS_SECTION = "layout:cosmic"
Herdr.KEYS_GONE = { ["cmd-["] = "cosmic.back", ["cmd-]"] = "cosmic.forward" }
Herdr.KEYS = {
  ["ctrl-shift-p"] = "cosmic.palette", ["cmd-shift-p"] = "cosmic.palette",
  ["ctrl-shift-k"] = "cosmic.picker", ["cmd-shift-k"] = "cosmic.picker", ["cmd-p"] = "cosmic.picker",
  ["ctrl-,"] = "cosmic.palette", ["cmd-,"] = "cosmic.palette",
  ["ctrl-?"] = "cosmic.help", ["ctrl-shift-/"] = "cosmic.help", ["ctrl-shift-?"] = "cosmic.help",
  ["cmd-/"] = "cosmic.help", ["cmd-shift-/"] = "cosmic.help",
  ["ctrl-shift-n"] = "cosmic.start", ["cmd-n"] = "cosmic.start",
  ["ctrl-shift-t"] = "cosmic.agents", ["cmd-t"] = "cosmic.agents", ["cmd-l"] = "cosmic.spaces",
  -- Not cmd-[ and cmd-]: on macOS they are herdr's agent.prev and agent.next ([`Herdr.KEYS_GONE`]).
  ["alt-["] = "cosmic.back", ["alt-]"] = "cosmic.forward",
  ["cmd-shift-i"] = "cosmic.intro", ["ctrl-shift-i"] = "cosmic.intro",
  ["f2"] = "cosmic.rename", ["shift-f2"] = "cosmic.rename",
  ["ctrl-shift-w"] = "cosmic.close", ["cmd-w"] = "cosmic.close",
  -- The chat's shell and back: it wins with the shell's terminal holding the keyboard too.
  ["ctrl-`"] = "cosmic.shell",
  -- The chat's own terminal in place of the chat, and back (the layout's stack; the terminal's bar takes it there).
  ["cmd-j"] = "cosmic.view", ["ctrl-shift-j"] = "cosmic.view",
}

--- The terminal title of `text` (OSC 2), which herdr's lists and its phone app show for the terminal: its controls
--- gone, and cut to [`Herdr.TITLE_MOST`] characters.
---
---     assert(Herdr.title("fix\27 the build") == "\27]2;fix the build\27\\")
function Herdr.title(text: string): string
  local plain = text:gsub("[%z\1-\31\127]", ""):match("^%s*(.-)%s*$") or ""
  local n = utf8.len(plain)
  if n ~= nil and n > Herdr.TITLE_MOST then
    local cut = utf8.offset(plain, Herdr.TITLE_MOST + 1)
    if cut ~= nil then plain = plain:sub(1, cut - 1) end
  end
  return "\27]2;" .. plain .. "\27\\"
end

--- The OSC 7501 report of `r`: `ESC ] 7501 ; state=...[:app=][:msg=b64] ESC \`.
---
---     assert(Herdr.status({ state = "idle", msg = "hi" }) == "\27]7501;state=idle:msg=aGk=\27\\")
function Herdr.status(r: Herdr.Report): string
  local fields: mut {string} = { "state=" .. r.state }
  local kind = r.kind
  if kind ~= nil and r.state == "blocked" then fields[#fields + 1] = "kind=" .. kind end
  local app = r.app
  if app ~= nil and app:match("^[%w_.-]+$") ~= nil then fields[#fields + 1] = "app=" .. app end
  local msg = r.msg
  if msg ~= nil and msg ~= "" then fields[#fields + 1] = "msg=" .. Codec.base64(msg) end
  return "\27]7501;" .. table.concat(fields, ":") .. "\27\\"
end

--- `body` signed as OSC 7577 takes it, framed: `ESC ] 7577 ; body:mac=<sha256 hex of body:token> BEL`.
local function signed(body: string, token: string): string
  return "\27]7577;" .. body .. ":mac=" .. Hash.hex_sha256(body .. ":" .. token) .. "\7"
end

--- The OSC 7577 report that asks herdr-core to start `argv` in `cwd` where the terminal of process `pid` is lost,
--- at `time` (seconds since 1970; the core takes a report within 60 seconds of its clock), signed with `token`.
--- Each word of argv is base64; its first must be an absolute path or a bare name.
---
---     local r = Herdr.resume("t", 7, 1795543200, { "/bin/cosmic", "agent" }, "/src")
---     assert(r:find("pid=7:time=1795543200:argv=L2Jpbi9jb3NtaWM=,YWdlbnQ=:cwd=L3NyYw==:mac=", 1, true) ~= nil)
function Herdr.resume(token: string, pid: integer, time: integer, argv: {string}, cwd?: string): string
  local words: mut {string} = {}
  for i, word in ipairs(argv) do
    words[i] = Codec.base64(word)
  end
  local body = "pid=" .. tostring(pid) .. ":time=" .. tostring(time) .. ":argv=" .. table.concat(words, ",")
  if cwd ~= nil and cwd:sub(1, 1) == "/" then body = body .. ":cwd=" .. Codec.base64(cwd) end
  return signed(body, token)
end

--- The OSC 7577 report that forgets what process `pid` asked to be started with.
function Herdr.forget(token: string, pid: integer, time: integer): string
  return signed("pid=" .. tostring(pid) .. ":time=" .. tostring(time) .. ":clear=1", token)
end

--- herdr-app's home, where its layouts, mods and programs.json are: HERDR_APP_HOME, else XDG_CONFIG_HOME's
--- herdr-app, else ~/.config/herdr-app, on every system; nil with neither HOME nor those.
function Herdr.app_home(env: function(name: string): string?): string?
  local given = env("HERDR_APP_HOME")
  if given ~= nil and given ~= "" then return given end
  local config = env("XDG_CONFIG_HOME")
  if config ~= nil and config ~= "" then return config .. "/herdr-app" end
  local home = env("HOME")
  if home == nil or home == "" then return nil end
  return home .. "/.config/herdr-app"
end

-- `terminal`'s address with what a file name must not hold made `_`; the mod's fileOf does the same.

local function seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- The session id a chat's command line resumes (the word after `--resume`), or nil.
---
---     assert(Herdr.resumed({ "cosmic", "agent", "cloud", "--resume", "ses_1" }) == "ses_1")
---     assert(Herdr.resumed({ "cosmic", "agent", "cloud" }) == nil)
function Herdr.resumed(argv: {string}): string?
  for i, w in ipairs(argv) do
    if w == "--resume" then return argv[i + 1] end
  end
  return nil
end

--- The reports themselves, written to the terminal by `d.put`: for a chat that runs in the terminal's own process
--- (unheld, or on macOS), or for the process outside a held one. Resume starts `d.again`, else `d.program agent chat
--- --session <id>`, in `d.cwd`, and is reported only with a token.
function Herdr.direct(d: Herdr.Direct): Front
  local time = d.time or seconds
  local token = d.token
  -- The session label not yet set ([`Herdr.SESSION_LABEL`]): hc failed, so it is tried again.
  local unlabelled: string? = nil
  local function labelled(id: string)
    local label = d.label
    if label == nil then return end
    local ok, _ = label(Herdr.SESSION_LABEL, id)
    unlabelled = if ok then nil else id end
  end
  return {
    status = function(state: Herdr.State, msg?: string, kind?: Front.Waits)
      d.put(Herdr.status({ state = state, kind = kind, app = d.app or HerdrView.APP, msg = msg }))
      local id = unlabelled
      if id ~= nil then labelled(id) end
    end,
    resume = function(id: integer)
      -- Cosmic's chat names its session by number: kept on the terminal, as `again` keeps another kind's.
      if id > 0 then labelled(tostring(id)) end
      if token == nil or token == "" then return end
      d.put(Herdr.resume(token, d.pid, time(), d.again or Upgrade.again(d.program, id, d.carried or {}), d.cwd))
    end,
    again = function(argv: {string})
      d.again = argv
      -- The session the chat now resumes, kept on its terminal: /agent leaves it out of the sessions no pane holds.
      local id = Herdr.resumed(argv)
      if id ~= nil then labelled(id) end
      if token == nil or token == "" then return end
      d.put(Herdr.resume(token, d.pid, time(), argv, d.cwd))
    end,
    forget = function()
      if token == nil or token == "" then return end
      d.put(Herdr.forget(token, d.pid, time()))
    end,
    title = function(text: string)
      d.put(Herdr.title(text))
    end,
  }
end

--- What sets a label on terminal `terminal` with `hc label` ([`Herdr.Direct`] `label`): true, or false and why;
--- `log` hears each refusal.
function Herdr.labeller(terminal: string, log?: function(key: string, why: string)): function(key: string, value: string): (boolean, string)
  return function(key: string, value: string): (boolean, string)
    if terminal == "" then return false, "no terminal" end
    local said, code = Herdr.hc({ "label", terminal, key .. "=" .. value })
    if code == 0 then return true, "" end
    local why = (said:gsub("%s+$", ""))
    if log ~= nil then log(key, why) end
    return false, why
  end
end

--- The directory under `data` (the cosmic data directory) that the chats write their views to and the mod watches:
--- beside sessions.db, where a held session may write.
function Herdr.views_dir(data: string): string
  return data .. "/agent/herdr"
end

--- Where the chat in terminal `terminal` appends its perf lines (JSON, one a turn), under `data`: beside the views and
--- out of the folder the mod watches. The mod writes what it measures beside it, as `<name>.ui.json`.
function Herdr.perf_path(data: string, terminal: string): string
  return data .. "/agent/herdr-perf/" .. ChatView.base_name(terminal) .. ".jsonl"
end

--- Where a held chat in terminal `terminal` appends its report lines, under `data` (the cosmic data directory): beside
--- sessions.db, which the session may write, and out of the directory the mod watches.
function Herdr.reports_path(data: string, terminal: string): string
  return data .. "/agent/herdr-reports/" .. ChatView.base_name(terminal) .. ".lines"
end

--- What `hc` with `args` writes to standard output, whole (bytes: `hc exec` passes a program's output through),
--- within `limit` seconds; nil and why where it fails.
function Herdr.hc_out(args: {string}, limit: integer): string?, string
  local found, why = Proc.find("hc")
  if found == nil then return nil, "no hc on PATH: " .. tostring(why) end
  local result, trouble = Child.run({ found, table.unpack(args) }, { timeout_ns = Clock.seconds(limit), stdout = "capture",
    stderr = "capture" })
  if result == nil then return nil, tostring(trouble) end
  if result.code ~= 0 then
    local said = ((result.stderr or "") .. (result.stdout or "")):gsub("%s+$", "")
    return nil, if said ~= "" then said else "hc " .. (args[1] or "") .. " failed" end
  end
  return result.stdout or "", ""
end

--- The `herdr.seen` label that marks the terminal of `record` (`hc get`'s JSON) seen at its turn now, as herdr's
--- clients share it (herdr-app docs/labels.md): nil where it is seen at that turn already. Only ever raised.
---
---     assert(Herdr.seen_label('{"turn":4,"labels":{"herdr.seen":"2"}}') == "herdr.seen=4")
---     assert(Herdr.seen_label('{"turn":4,"labels":{"herdr.seen":"4"}}') == nil)
---     assert(Herdr.seen_label('{"turn":0,"labels":{}}') == "herdr.seen=0")
function Herdr.seen_label(record: string): string?
  local o = Json.object_of((Json.decode(record)))
  if o == nil then return nil end
  local given = o["turn"]
  local turn = if given is number then math.tointeger(given) else nil end
  if turn == nil then return nil end
  local labels = Json.object_of(o["labels"]) or {}
  local seen = math.tointeger(tonumber(Json.string_of(labels["herdr.seen"]) or ""))
  if seen ~= nil and seen >= turn then return nil end
  return "herdr.seen=" .. tostring(turn)
end

--- `hc` with `args`, run here (outside a sandbox, where it reaches herdr-core): what it printed (stdout, then
--- stderr), and its exit code.
function Herdr.hc(args: {string}): (string, integer)
  local found, why = Proc.find("hc")
  if found == nil then return "no hc on PATH: " .. tostring(why), 127 end
  local result, trouble = Child.run({ found, table.unpack(args) }, { timeout_ns = Clock.seconds(10), stdout = "capture",
    stderr = "capture" })
  if result == nil then return tostring(trouble), 1 end
  return (result.stdout or "") .. (result.stderr or ""), result.code or 1
end

--- How often a held chat looks for an answer, and a wait for a status.
local WAIT_LOOK_NS <const> = 500 * 1000000

--- A terminal's address as a call gives it (`t7`, a name, `machine/t7`), or nil where it is none: never an option.
local function address_of(given: Json.Value?): string?
  if given is string and given:match("^[%w][%w_./-]*$") ~= nil and #given <= 64 then
    return given
  end
  return nil
end

--- What answers a chat's herdr calls where `hc` reaches herdr-core (outside any sandbox): the answer to call `name`
--- with `args`, or nil and why. The calls: terminal.list (`hc ls --json`), terminal.get and terminal.read of any
--- terminal, terminal.start (a cosmic chat with its task, a child of this terminal), terminal.send (to this chat's
--- own children only) and terminal.hc (any hc command, only where `o.full`). terminal.wait is the asker's
--- ([`Herdr.waiting`]).
function Herdr.serving(o: Herdr.Serving): function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, string)
  local function ran(args: {string}): (string) | (nil, string)
    local out, code = o.run(args)
    if code ~= 0 then return nil, (out:gsub("%s+$", "")) end
    return out
  end
  local function json_of(args: {string}): (Json.Value) | (nil, string)
    local out, why = ran(args)
    if out == nil then return nil, why end
    local value, bad = Json.decode(out)
    if value == nil then return nil, "hc said no JSON: " .. tostring(bad) end
    return value
  end
  local function start(args: {string: Json.Value}): (Json.Value) | (nil, string)
    local task = args["task"]
    if not (task is string) or task:match("^%s*$") ~= nil then
      return nil, "the call has no task"
    end
    local run: mut {string} = { "run", "--bg", "--json" }
    local named = args["name"]
    if named is string and named ~= "" then
      if named:match("^[a-z0-9_-]+$") == nil or #named > 32 then
        return nil, "a name is 1-32 of a-z 0-9 - _"
      end
      table.insert(run, "--name")
      table.insert(run, named)
    end
    for _, word in ipairs({ "--", o.program, "agent", "chat", "--new" }) do
      table.insert(run, word)
    end
    if o.model ~= nil then
      table.insert(run, "--model")
      table.insert(run, o.model)
    end
    -- The task is words, never an option: a helper takes no flags (--sandbox, --commands) from the chat.
    table.insert(run, "--")
    table.insert(run, task)
    local started, why = json_of(run)
    if started == nil then return nil, why end
    local address = (Json.object_of(started) or {})["address"]
    if not (address is string) then return nil, "hc gave no address" end
    return address
  end
  local function any_hc(args: {string: Json.Value}): (Json.Value) | (nil, string)
    if o.full ~= true then
      return nil, "this chat runs no hc command of its own: only one started with --commands or --sandbox off does"
    end
    local words: mut {string} = {}
    for _, word in ipairs(Json.array_of(args["args"]) or {}) do
      if not (word is string) then return nil, "hc's arguments are strings" end
      table.insert(words, word)
    end
    if #words == 0 then return nil, "the call gives hc no arguments" end
    local out, code = o.run(words)
    local result: {string: Json.Value} = { output = out, code = code }
    return result
  end
  return function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, string)
    if name == "terminal.list" then
      local listed, why = json_of({ "ls", "--json" })
      if listed == nil then return nil, why end
      local terminals = (Json.object_of(listed) or {})["terminals"]
      if terminals == nil then return Json.array({}) end
      return terminals
    end
    if name == "terminal.start" then return start(args) end
    if name == "terminal.hc" then return any_hc(args) end
    local address = address_of(args["terminal"])
    if address == nil then return nil, "the call names no terminal (t7, or its name)" end
    if name == "terminal.get" then return json_of({ "get", address, "--json" }) end
    if name == "terminal.read" then
      local lines = args["lines"]
      local more = if lines is number then math.tointeger(lines) else nil end
      if more ~= nil and more > 0 then
        return ran({ "read", address, "--lines", tostring(more) })
      end
      return ran({ "read", address })
    end
    if name == "terminal.send" then
      local text = args["text"]
      if not (text is string) then return nil, "the call has no text" end
      local got, why = json_of({ "get", address, "--json" })
      if got == nil then return nil, why end
      if (Json.object_of(got) or {})["parent"] ~= o.terminal then
        return nil, address .. " is no helper of this chat's: it sends only to the terminals it started"
      end
      local out, trouble = ran({ "send", address, text })
      if out == nil then return nil, trouble end
      return true
    end
    return nil, "herdr serves no call " .. name
  end
end

--- `ask` with terminal.wait added: it asks for the terminal (`terminal.get`) every half second until it stops
--- working (its status, or "finished" where it ended), or `seconds` (60, at most 600) run out or `stopped` says the
--- person stopped the turn ("working").
function Herdr.waiting(ask: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure),
                       sleep: function(ns: integer), clock: function(): integer): Tools.Terminals
  return function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)
    if name ~= "terminal.wait" then return ask(name, args) end
    local given = args["seconds"]
    local most = math.min(600, math.max(0, if given is number then given else 60 end))
    local deadline = clock() + math.floor(most * 1e9)
    local which = args["terminal"]
    if not (which is string) then
      return nil, Failure.new("terminal.wait: the call names no terminal")
    end
    while true do
      local got, why = ask("terminal.get", { terminal = which })
      if got == nil then return nil, Failure.new("terminal.wait: " .. tostring(why)) end
      local t = Json.object_of(got) or {}
      if t["state"] ~= "live" then return "finished" end
      -- hc gives the status as the agent reported it ({app, state}); a terminal that reports none has none.
      local reported = t["status"]
      local status = if reported is string then reported else (Json.object_of(reported) or {})["state"] end
      if status is string and status ~= "working" then return status end
      if clock() >= deadline or (stopped ~= nil and stopped()) then return "working" end
      sleep(WAIT_LOOK_NS)
    end
  end
end

local function nap(ns: integer) local _, _ = sys.nanosleep(ns) end

--- What serves the herdr calls of a chat that is not held (macOS, --sandbox off): [`Herdr.serving`] in this process.
function Herdr.unheld(o: Herdr.Serving): Tools.Terminals
  local serve = Herdr.serving(o)
  return Herdr.waiting(function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local got, why = serve(name, args)
    if got == nil then return nil, Failure.new(name .. ": " .. tostring(why)) end
    return got
  end, o.sleep or nap, o.clock or Clock.monotonic_ns)
end

--- The lines of the prompt that tell the model how its snippets reach the herdr terminals around chat `terminal` and
--- start helpers ([`Prompt.Options`] `terminals`), and, where `hc` (its runs may run any program), Host.hc.
---
---     assert(Herdr.terminals_brief("t7", false):find("herdr terminal t7", 1, true) ~= nil)
function Herdr.terminals_brief(terminal: string, hc: boolean): string
  local text = "You run in herdr, a desktop app for terminals and coding agents: this chat is herdr terminal " ..
    terminal .. ". Host.terminals() lists its terminals (address, name, state, parent, where it shows), and " ..
    "Host.terminal_read(\"t7\", lines) reads one's screen and that many lines of history. " ..
    "Host.terminal_start(\"task\", \"name\") -> address starts a helper: a cosmic chat in a terminal of its own, a " ..
    "child of this one, which sees none of this conversation, so give it all it needs; " ..
    "Host.terminal_send(address, \"text\") gives your helper its next prompt, and Host.terminal_wait(address, seconds) " ..
    "-> status waits until it stops working. herdr types notes about your helpers into this chat, as \"t7 name " ..
    "exited (exit 0). Read: hc read t7\": they are herdr's, not the person's: read the helper with " ..
    "Host.terminal_read where it matters and go on with the work, and where a note changes nothing, say so in a few " ..
    "words rather than repeat yourself"
  if hc then
    text = text .. "\n- Host.hc({\"ls\"}) -> {output, code, ok} runs any hc command (herdr-core's command line; " ..
      "Host.hc({\"--help\"}) lists them) for what the calls above do not do: it runs outside your sandbox"
  end
  return text
end

--- The one line a chat in a herdr terminal says at its start, after its install, for a person who sees the terminal
--- (the cosmic layout shows it only where a pane is switched to its terminal, cmd-j): from the kit's stamp in
--- herdr-app's home (`<home>/mods/cosmic/.installed`), nil where there is no home or no kit, how to add the kit, how to update an older one, else how to see the full view.
---
---     assert(Herdr.hint(nil) == "Run `cosmic agent herdr` to add the cosmic layout.")
---     assert(Herdr.hint('{"@version": 1}') == "The cosmic kit is out of date: run `cosmic agent herdr`.")
function Herdr.hint(stamp?: string): string
  local found = Json.object_of((Json.decode(stamp or "null")))
  if found == nil then return "Run `cosmic agent herdr` to add the cosmic layout." end
  local version = found["@version"]
  if not (version is number) or version < Herdr.KIT_VERSION then
    return "The cosmic kit is out of date: run `cosmic agent herdr`."
  end
  return "In the Cosmic layout, cmd-j shows this chat drawn in full, and back."
end

--- Installs `files` (paths under `home`) as cosmic's own: a file is written where it is not there, or where it holds
--- what an earlier install wrote (its digest is in `<home>/mods/cosmic/.installed`); a file the person changed is
--- left. `read` and `write` reach the files; `entries` are the + menu's entries by key ([`Herdr.programs`]), each
--- added to programs.json where it has none. Returns the paths written and left. The stamp keeps the kit's
--- version ([`Herdr.KIT_VERSION`]): where `newer_only` (a chat's own install at its start), a kit an older cosmic
--- carries leaves a newer one alone, so two cosmics on one machine (one on PATH, one being built) do not undo
--- each other.
function Herdr.install(home: string, files: {Herdr.File}, entries: {string: {string: Json.Value}},
                       read: function(path: string): string?, write: function(path: string, data: string): boolean,
                       newer_only?: boolean): Herdr.Installed
  local done: Herdr.Installed = { written = {}, left = {}, keys_absent = false }
  local stamp_path = home .. "/mods/cosmic/.installed"
  local stamp = Json.object_of((Json.decode(read(stamp_path) or "{}"))) or {}
  local had = stamp["@version"]
  if newer_only == true and had is number and had > Herdr.KIT_VERSION then return done end
  local stamps: mut {string: Json.Value} = {}
  for k, v in pairs(stamp) do
    stamps[k] = v
  end
  stamps["@version"] = Herdr.KIT_VERSION
  for _, file in ipairs(files) do
    local at = home .. "/" .. file.path
    local there = read(at)
    local want = Hash.hex_sha256(file.text)
    if there == file.text then
      stamps[file.path] = want
    elseif there == nil or Hash.hex_sha256(there) == stamps[file.path] then
      if write(at, file.text) then
        stamps[file.path] = want
        table.insert(done.written, file.path)
      end
    else
      table.insert(done.left, file.path)
    end
  end
  local stamped, _ = Json.encode(stamps)
  local before, _ = Json.encode(stamp)
  if stamped ~= nil and stamped ~= before then local _ = write(stamp_path, stamped) end
  local programs_path = home .. "/programs.json"
  local programs_text = read(programs_path)
  local programs: {string: Json.Value}? = if programs_text == nil then {} else
    Json.object_of((Json.decode(programs_text))) end
  if programs ~= nil then
    local listed = Json.object_of(programs["programs"])
    local missing = false
    for key, _ in pairs(entries) do
      if listed == nil or listed[key] == nil then missing = true end
    end
    if missing then
      local all: mut {string: Json.Value} = {}
      for k, v in pairs(programs) do
        all[k] = v
      end
      local copy: mut {string: Json.Value} = {}
      for k, v in pairs(listed or {}) do
        copy[k] = v
      end
      for key, entry in pairs(entries) do
        if copy[key] == nil then copy[key] = entry end
      end
      all["programs"] = copy
      local text, _ = Json.encode(all)
      if text ~= nil and write(programs_path, text) then
        table.insert(done.written, "programs.json")
      end
    end
  end
  -- The cosmic layout's keys: herdr's keys that open a dialog (palette, picker, settings, help, new tab or space,
  -- rename, close) open the mod's line instead. Only into a keys.json that is there: a file herdr has not written
  -- yet holds its defaults, which one written here would drop. A key the section binds to anything but the mod's
  -- commands stays the person's.
  local keys_path = home .. "/keys.json"
  local keys_text = read(keys_path)
  done.keys_absent = keys_text == nil
  local keys = if keys_text ~= nil then Json.object_of((Json.decode(keys_text))) else nil end
  if keys ~= nil then
    local section: mut {string: Json.Value} = {}
    for k, v in pairs(Json.object_of(keys[Herdr.KEYS_SECTION]) or {}) do
      section[k] = v
    end
    local added = false
    for k, v in pairs(Herdr.KEYS_GONE) do
      if section[k] == v then
        section[k] = nil
        added = true
      end
    end
    for k, v in pairs(Herdr.KEYS) do
      -- A key bound to one of the mod's commands is an earlier kit's, and follows this one.
      local bound = section[k]
      if bound == nil or (bound is string and bound:match("^cosmic%.") ~= nil and bound ~= v) then
        section[k] = v
        added = true
      end
    end
    if added then
      local all: mut {string: Json.Value} = {}
      for k, v in pairs(keys) do
        all[k] = v
      end
      all[Herdr.KEYS_SECTION] = section
      local text, _ = Json.encode(all)
      if text ~= nil and write(keys_path, text) then table.insert(done.written, "keys.json") end
    end
  end
  return done
end

--- Paths (under herdr-app's home) an older kit wrote that this one no longer carries: removed at install where
--- unchanged since ([`Herdr.ours`]).
Herdr.GONE = { "mods/cosmic/fonts/IBMPlexSans-Variable.ttf" }

--- Whether `text`, the file at `path` under `home`, is as the kit last wrote it: its hash is the one the kit stamped
--- in mods/cosmic/.installed (read with `read`).
function Herdr.ours(home: string, path: string, text: string, read: function(path: string): string?): boolean
  local stamp = Json.object_of((Json.decode(read(home .. "/mods/cosmic/.installed") or "{}"))) or {}
  return stamp[path] == Hash.hex_sha256(text)
end

--- The kit's files: each file the tool carries under `herdr/` (cmd/cosmic/static/herdr), and its path in herdr-app's home.
local KIT <const>: {Herdr.File} = {
  { text = "main.js", path = "mods/cosmic/main.js" },
  -- Its parts: the reader (a file popped out over the chat), the sky, the chat's shell, the layout's bar and pads,
  -- the line and the form it asks, the next prompt's files and comments, the views it reads, herdr's spaces and
  -- agents as rows, and what the parts share.
  { text = "reader.js", path = "mods/cosmic/reader.js" },
  { text = "ui.js", path = "mods/cosmic/ui.js" },
  { text = "sky.js", path = "mods/cosmic/sky.js" },
  { text = "shell.js", path = "mods/cosmic/shell.js" },
  { text = "bar.js", path = "mods/cosmic/bar.js" },
  { text = "line.js", path = "mods/cosmic/line.js" },
  { text = "form.js", path = "mods/cosmic/form.js" },
  { text = "draft.js", path = "mods/cosmic/draft.js" },
  { text = "feed.js", path = "mods/cosmic/feed.js" },
  { text = "lists.js", path = "mods/cosmic/lists.js" },
  { text = "panes.js", path = "mods/cosmic/panes.js" },
  { text = "mod.json", path = "mods/cosmic/mod.json" },
  { text = "icon.svg", path = "mods/cosmic/icon.svg" },
  -- The layout's notifications go to the mod's line ("toast": "cosmic-toast").
  { text = "toast.js", path = "mods/cosmic-toast/main.js" },
  { text = "toast.json", path = "mods/cosmic-toast/mod.json" },
  { text = "layout.json", path = "layouts/cosmic.json" },
  -- The layout names a theme; any herdr theme's colors serve, as the mod draws with theme() names only.
  { text = "pierre-dark-colorblind.json", path = "themes/pierre-dark-colorblind.json" },
  { text = "github-dark-colorblind.json", path = "themes/github-dark-colorblind.json" },
  -- The mod's type, IBM Plex (SIL OFL 1.1, as published, with its license): herdr loads a mod's fonts/ at start.
  -- Static faces, not the variable font: herdr draws a variable font at its default instance only, so 600 showed as 400.
  { text = "IBMPlexSans-Regular.ttf", path = "mods/cosmic/fonts/IBMPlexSans-Regular.ttf" },
  { text = "IBMPlexSans-SemiBold.ttf", path = "mods/cosmic/fonts/IBMPlexSans-SemiBold.ttf" },
  { text = "IBMPlexMono-Regular.ttf", path = "mods/cosmic/fonts/IBMPlexMono-Regular.ttf" },
  { text = "IBMPlex-OFL.txt", path = "mods/cosmic/fonts/OFL.txt" },
}

--- The files of cosmic's herdr kit from `source` (what the tool carries under herdr/), the layout's chat pointed at
--- `views`, the directory the chats write their views to, and starting new chats with `program`; or nil and why.
function Herdr.kit(source: Assets.Source, views: string, program: string): {Herdr.File}?, string
  local out: mut {Herdr.File} = {}
  -- Each entry's text is the name of the file the tool carries.
  for _, one in ipairs(KIT) do
    local asset, why = source:get(one.text)
    if asset == nil then return nil, one.text .. ": " .. why end
    local text = asset.data
    if one.text == "layout.json" then
      text = HerdrView.layout(text, views, program)
    end
    out[#out + 1] = { path = one.path, text = text }
  end
  return out, ""
end

-- `program`, then a kind's `start`.
local function started(program: string, kind: Kinds.Kind): Json.Value
  local line: mut {Json.Value} = { program }
  for _, w in ipairs(kind.start) do
    line[#line + 1] = w
  end
  return Json.array(line)
end

--- The + menu's cosmic entry of programs.json: a new chat, by `program` (the tool, bare where PATH finds it).
function Herdr.entry(program: string): {string: Json.Value}
  return { name = "Cosmic", icon = "mods/cosmic/icon.svg", tint = false, tile = "#0d1117", color = "#ffffff",
    run = started(program, Kinds.COSMIC) }
end

--- The + menu's entries cosmic adds to programs.json, by key, each starting a chat of a kind so the mod draws it:
--- Cosmic, cosmic's own ([`Herdr.entry`]), and herdr's own Claude Code entry (key "claude"), which keeps herdr's name
--- and icon and runs bridge mode. Another kind gets an entry here with its own name and icon, where herdr has none.
function Herdr.programs(program: string): {string: {string: Json.Value}}
  return { cosmic = Herdr.entry(program), claude = { run = started(program, Kinds.BRIDGE) } }
end

return Herdr
