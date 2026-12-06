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
local type Attach = require("cmd.cosmic.agent.attach")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local ChatView = require("cmd.cosmic.agent.chat_view")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Json = require("cosmic.json")
local Proc = require("cosmic.proc")
local sys = require("cosmic.sys")

local record Herdr
  --- A status word of OSC 7501. herdr-app shows idle after a turn as done until the person looks.
  enum State "idle" "working" "blocked" "error" "clear" end

  --- One OSC 7501 report: the root record of the terminal.
  record Report
    state: Herdr.State
    --- The program's name, which herdr shows in place of the process's.
    app?: string
    --- One line on what it does, or what went wrong.
    msg?: string
  end

  --- What tells herdr-core what the chat does and how to start it again: the reports themselves ([`Herdr.direct`]),
  --- or lines for the process outside the session's sandbox to make them of ([`Herdr.lines`], [`Herdr.relay`]).
  record Reporter
    --- Reports `state` by OSC 7501, with `msg` where given.
    status: function(state: Herdr.State, msg?: string)
    --- Asks herdr-core to start the chat of session `id` again where the terminal is lost.
    resume: function(id: integer)
    --- Asks herdr-core not to start the chat again.
    forget: function()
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
    --- The directory resume starts it in.
    cwd: string
    --- The whole command line resume starts, where it is not `chat --session <id>` (bridge mode's).
    again?: {string}
    --- The time in seconds since 1970; nil for the system's clock.
    time?: function(): integer
  end

  --- A chat in a herdr terminal ([`Herdr.open`]).
  record Here
    terminal: string
    --- The view file, where there is a data directory.
    path?: string
    report: Herdr.Reporter
    --- Writes `view` to the view file now, or else (as words stream in) only its `live` words to the live file, at
    --- most once each [`Herdr.EVERY_NS`]. A view written empties the live file.
    show: function(view: ChatView.View, now?: boolean)
    --- Whether a show that is not `now` would write at this moment: a caller checks it before it builds the words
    --- streaming in. No counts as a view skipped.
    due: function(): boolean
    --- What the views written since the last call cost, as one JSON line's fields, and starts counting afresh:
    --- views written and skipped, their bytes (all, most) and the milliseconds making them took (all, most).
    perf: function(): mut {string: Json.Value}
    --- Appends `fields` as one JSON line to the perf log ([`Options.log`]), with `ts_ms` and `terminal`.
    note: function(fields: {string: Json.Value})
  end

  --- What [`Herdr.open`] reads and writes through.
  record Options
    --- The environment variable `name`: HC_TERMINAL_ID.
    env: function(name: string): string?
    report: Herdr.Reporter
    --- The directory the view goes in; nil writes none.
    dir?: string
    --- Writes `data` to `path` whole ([`Fs.write`]).
    write?: function(path: string, data: string): boolean
    --- The time in seconds since 1970; nil for the system's clock.
    time?: function(): integer
    --- A clock in nanoseconds, for the view's pace; nil writes each view.
    clock?: function(): integer
    --- Appends a line to the perf log ([`Herdr.perf_path`]); nil keeps none.
    log?: function(line: string)
    --- Where the chat's images become chips ([`ChatView.view`]), for each view [`Here.show`] writes.
    pictures?: Attach.Pictures
  end

  --- What [`Herdr.install`] did: the files it wrote, and those it left as the person's own.
  record Installed
    written: mut {string}
    left: mut {string}
  end

  --- One file [`Herdr.install`] keeps in herdr-app's home: its path there and what it holds.
  record File
    path: string
    text: string
  end

  --- What a held chat asks herdr through ([`Herdr.asking`]): the process outside its sandbox answers ([`Herdr.answering`]).
  record Asking
    --- Adds a line to the calls file ([`Herdr.calls_path`]).
    append: function(line: string)
    --- The file at `path`, or nil where it is not there yet.
    read: function(path: string): string?
    remove: function(path: string)
    --- Where the answer to call `id` lands ([`Herdr.answer_path`]).
    answer_path: function(id: string): string
    --- A call's id, unique among this chat's.
    id: function(): string
    sleep: function(ns: integer)
    --- Nanoseconds on a clock that only goes forward.
    clock: function(): integer
  end

  --- What serves a chat's herdr calls (cosmic.agent.tools' `terminals`): the answer to call `name` with `args`, or
  --- nil and why; a wait ends where `stopped` says the person stopped the turn.
  type Serve = function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)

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
  --- space's agents, cmd-l the spaces, cmd-[ and cmd-] go back and forward through what the mod showed, and
  --- cmd-shift-i plays the empty chat's intro again (to look at it).
  KEYS_SECTION: string
  KEYS: {string: string}
  --- The fewest nanoseconds between two writes of a view while the model streams.
  EVERY_NS: integer
end

Herdr.KIT_VERSION = 47
Herdr.HELP_BRIEF = [[
# Your role: help with cosmic in herdr

This chat helps the person use cosmic in herdr: the cosmic layout, its line, chats, bridge mode (Claude Code), the lists, the keys, and herdr itself as far as cosmic touches it. They started it with /help, and its first message is their question.

- Before your first answer, read the guide: run `print(Host.docs("doc.guides.herdr"))`. Answer from it. For cosmic itself, `Host.docs` takes a module, a function or words. Where you are in herdr, `Host.terminals()` shows the terminals around you.
- Say only what the guide or the docs say is true. Where they do not cover it, say so, and say where to look (`herdr-app --skill`, `hc --skill`, herdr's Settings).
- Keep each answer short: one or two sentences, then the exact thing to type in the line or the key to press, in backticks. One step at a time, never a long list.
- For "show me around", give the first thing to try (send a prompt in the line), then, as they go, one more each reply: `/` and the functions, `/agents` and `/spaces`, `/go`, `/claude`, `/theme`.
- They type in this chat's own line, so a function they run (`/agents`) shows its list in place of this chat; `/go` or Esc comes back.
]]
Herdr.KEYS_SECTION = "layout:cosmic"
Herdr.KEYS = {
  ["ctrl-shift-p"] = "cosmic.palette", ["cmd-shift-p"] = "cosmic.palette",
  ["ctrl-shift-k"] = "cosmic.picker", ["cmd-shift-k"] = "cosmic.picker", ["cmd-p"] = "cosmic.picker",
  ["ctrl-,"] = "cosmic.palette", ["cmd-,"] = "cosmic.palette",
  ["ctrl-?"] = "cosmic.help", ["ctrl-shift-/"] = "cosmic.help", ["ctrl-shift-?"] = "cosmic.help",
  ["cmd-/"] = "cosmic.help", ["cmd-shift-/"] = "cosmic.help",
  ["ctrl-shift-n"] = "cosmic.start", ["cmd-n"] = "cosmic.start",
  ["ctrl-shift-t"] = "cosmic.agents", ["cmd-t"] = "cosmic.agents", ["cmd-l"] = "cosmic.spaces",
  ["cmd-["] = "cosmic.back", ["cmd-]"] = "cosmic.forward", ["alt-["] = "cosmic.back", ["alt-]"] = "cosmic.forward",
  ["cmd-shift-i"] = "cosmic.intro", ["ctrl-shift-i"] = "cosmic.intro",
  ["f2"] = "cosmic.rename", ["shift-f2"] = "cosmic.rename",
  ["ctrl-shift-w"] = "cosmic.close", ["cmd-w"] = "cosmic.close",
  -- The chat's shell and back: it wins with the shell's terminal holding the keyboard too.
  ["ctrl-`"] = "cosmic.shell",
}
Herdr.EVERY_NS = 150 * 1000 * 1000

--- The OSC 7501 report of `r`: `ESC ] 7501 ; state=...[:app=][:msg=b64] ESC \`.
---
---     assert(Herdr.status({ state = "idle", msg = "hi" }) == "\27]7501;state=idle:msg=aGk=\27\\")
function Herdr.status(r: Herdr.Report): string
  local fields: mut {string} = { "state=" .. r.state }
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

--- What rewrites the echo of a pasted prompt: the terminal echoed its `lines` lines with the paste's marks
--- (`^[[200~`), so this moves up over them, clears to the end of the screen and writes `prompt` after `mark`. A line
--- wider than the terminal took two rows, which this does not count.
---
---     assert(Herdr.reecho(2, "> ", "a\nb") == "\27[2A\r\27[J> a\nb\n")
function Herdr.reecho(lines: integer, mark: string, prompt: string): string
  return "\27[" .. tostring(lines) .. "A\r\27[J" .. mark .. prompt .. "\n"
end

--- The prompt of `line`, a line read from the terminal, where it ends one: a line as it is, or the lines of a
--- bracketed paste (`ESC[200~` ... `ESC[201~`, as `hc send` and the cosmic mod paste a prompt) joined by newlines.
--- `held` keeps the lines of a paste not yet ended, between calls; nil until it ends.
---
---     local held = {}
---     assert(Herdr.joined(held, "\27[200~one") == nil and Herdr.joined(held, "two\27[201~") == "one\ntwo")
function Herdr.joined(held: mut {string}, line: string): string?
  local rest = line
  if #held == 0 then
    -- Keys before the paste (a stray Esc) are no part of the prompt.
    local lead, body = line:match("^(.-)\27%[200~(.*)$")
    -- A line that is no paste stays as typed: a key's sequence (Esc O A) is the reader's to take.
    if body == nil or lead == nil or lead:find("[^%c]") ~= nil then return line end
    rest = body
  end
  local before = rest:match("^(.-)\27%[201~")
  if before == nil then
    held[#held + 1] = rest
    return nil
  end
  held[#held + 1] = before
  local text = table.concat(held, "\n")
  for i = #held, 1, -1 do
    table.remove(held, i)
  end
  return Herdr.plain(text)
end

--- `text` with no terminal controls: escape sequences and control characters go, tabs and line ends stay.
---
---     assert(Herdr.plain("\27\27hi\27[201~\tthere\7") == "hi\tthere")
function Herdr.plain(text: string): string
  local out = text:gsub("\27%[[%d;?]*[%a~]", ""):gsub("[%z\1-\8\11-\31\127]", "")
  return out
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

--- The reports themselves, written to the terminal by `d.put`: for a chat that runs in the terminal's own process
--- (unheld, or on macOS), or for the process outside a held one. Resume starts `d.again`, else `d.program agent chat
--- --session <id>`, in `d.cwd`, and is reported only with a token.
function Herdr.direct(d: Herdr.Direct): Herdr.Reporter
  local time = d.time or seconds
  local token = d.token
  return {
    status = function(state: Herdr.State, msg?: string)
      d.put(Herdr.status({ state = state, app = HerdrView.APP, msg = msg }))
    end,
    resume = function(id: integer)
      if token == nil or token == "" then return end
      d.put(Herdr.resume(token, d.pid, time(), d.again or { d.program, "agent", "chat", "--session", tostring(id) }, d.cwd))
    end,
    forget = function()
      if token == nil or token == "" then return end
      d.put(Herdr.forget(token, d.pid, time()))
    end,
  }
end

--- The reports of a held chat, as lines `append` adds to a file the process outside reads ([`Herdr.relay`]): the
--- sandbox's terminal passes no OSC (cosmic.sandbox.term_filter), and the held session neither has the terminal's
--- token nor is a process herdr-core can see. A line is `status <state> [<msg in base64>]`, `resume <id>` or `forget`.
function Herdr.lines(append: function(line: string)): Herdr.Reporter
  return {
    status = function(state: Herdr.State, msg?: string)
      append("status " .. state .. (if msg ~= nil and msg ~= "" then " " .. Codec.base64(msg) else "" end) .. "\n")
    end,
    resume = function(id: integer) append("resume " .. tostring(id) .. "\n") end,
    forget = function() append("forget\n") end,
  }
end

--- What reads a file of lines a part at a time: each call takes the bytes appended since the last, and gives `each`
--- every whole line among them.
local function lines_of(each: function(line: string)): function(data: string)
  local tail = ""
  return function(data: string)
    local text = tail .. data
    local last = text:match(".*()\n")
    if last == nil then
      tail = text
      return
    end
    tail = text:sub(last + 1)
    for line in text:sub(1, last - 1):gmatch("[^\n]+") do
      each(line)
    end
  end
end

--- What reads the lines of [`Herdr.lines`] for `to`: each call takes the bytes appended since the last, and reports
--- each whole line among them. A line it does not know is dropped; resume takes nothing but a session's number, so
--- the session names no command of its own.
function Herdr.relay(to: Herdr.Reporter): function(data: string)
  local states: {string: Herdr.State} = { idle = "idle", working = "working", blocked = "blocked", error = "error",
    clear = "clear" }
  return lines_of(function(line: string)
    local word, matched = line:match("^(%S+)%s*(.-)$")
    local rest = matched or ""
    if word == "status" then
      local said, msg = rest:match("^(%S+)%s*(%S*)$")
      local state = if said ~= nil then states[said] else nil end
      if state ~= nil then
        to.status(state, (if msg ~= "" then Codec.unbase64(msg or "") else nil end))
      end
    elseif word == "resume" then
      local id = math.tointeger(tonumber(rest))
      if id ~= nil and rest:match("^%d+$") ~= nil then to.resume(id) end
    elseif word == "forget" then
      to.forget()
    end
  end)
end

--- A chat in a herdr terminal, or nil outside one (no HC_TERMINAL_ID). It reports through `o.report`, and writes its
--- views to `o.dir`.
function Herdr.open(o: Herdr.Options): Herdr.Here?
  local terminal = o.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then return nil end
  local time = o.time or seconds
  local dir = o.dir
  local path = if dir ~= nil then dir .. "/" .. ChatView.file_name(terminal) else nil end
  local live_path = if dir ~= nil then dir .. "/" .. ChatView.live_name(terminal) else nil end
  -- Whether the live file holds words, so the next view empties it once.
  local streaming = false
  local clock = o.clock
  local last: integer? = nil
  -- What the views cost, for the next perf(); each view also carries the cost of the one before it, and when it
  -- was written (ms since 1970), so the mod can tell how long a view took to reach it.
  local seq, wrote, skipped, bytes, most_bytes, ns, most_ns = 0, 0, 0, 0, 0, 0, 0
  local before_bytes, before_ns = 0, 0
  -- Pages: the whole turns written once beside the view, so a view holds only the turns since ([`ChatView.next_page`]).
  -- `paged` counts the messages in them from the chat's first (let go ones too); a new session starts them again.
  local pages: mut {Json.Value} = {}
  local paged, paged_session = 0, -1
  local function page(view: ChatView.View, write_to: function(path: string, data: string): boolean): integer
    local dropped = view.dropped or 0
    local session = view.session or 0
    if session ~= paged_session or dropped + #view.messages < paged then
      pages, paged, paged_session, before_bytes = {}, 0, session, 0
    end
    local sealed = math.max(0, paged - dropped)
    -- Only a view past a page's bytes has whole turns enough for one; the first view makes all a resumed chat has.
    if before_bytes ~= 0 and before_bytes <= ChatView.PAGE_BYTES then return sealed end
    while dir ~= nil do
      local made = ChatView.next_page(view, sealed, o.pictures)
      if made == nil then break end
      local name = ChatView.page_name(terminal, #pages + 1)
      if not write_to(dir .. "/" .. name, made.text) then break end
      local ref: Json.Value = { file = name, entries = made.entries, bytes = #made.text }
      pages[#pages + 1] = ref
      sealed, paged = made.last, dropped + made.last
    end
    return sealed
  end
  local function write(given: ChatView.View)
    local write_to = o.write
    if path == nil or write_to == nil then return end
    local started = Clock.now_ns()
    seq = seq + 1
    local view: ChatView.View = { terminal = given.terminal, session = given.session, cwd = given.cwd,
      model = given.model, effort = given.effort, state = given.state, error = given.error, live = given.live,
      messages = given.messages, ats = given.ats, dropped = given.dropped, title = given.title, asked = given.asked,
      context = given.context, target = given.target, note = given.note, ask = given.ask, program = given.program,
      kind = given.kind, sealed = page(given, write_to), pages = pages }
    local text = ChatView.view(view, time(), { seq = seq, at_ms = started // 1000000, before_bytes = before_bytes,
      before_ms = before_ns / 1e6 }, o.pictures)
    local took = Clock.now_ns() - started
    local _ = write_to(path, text)
    wrote, bytes, ns = wrote + 1, bytes + #text, ns + took
    most_bytes, most_ns = math.max(most_bytes, #text), math.max(most_ns, took)
    before_bytes, before_ns = #text, took
    if streaming and live_path ~= nil then
      local _ = write_to(live_path, "")
      streaming = false
    end
  end
  -- The words streaming in, alone: a small file, so a stream never rewrites the whole view.
  local function write_live(words: string)
    local write_to = o.write
    if live_path == nil or write_to == nil then return end
    local started = Clock.now_ns()
    seq = seq + 1
    local text = ChatView.live(words, seq, started // 1000000)
    local _ = write_to(live_path, text)
    streaming = true
    local took = Clock.now_ns() - started
    wrote, bytes, ns = wrote + 1, bytes + #text, ns + took
    most_bytes, most_ns = math.max(most_bytes, #text), math.max(most_ns, took)
  end
  return {
    terminal = terminal,
    path = path,
    report = o.report,
    show = function(view: ChatView.View, now?: boolean)
      if clock == nil or now == true then
        write(view)
        if clock ~= nil then last = clock() end
        return
      end
      local at = clock()
      local before = last
      -- A dropped view is drawn by the next: each holds all, and the message that ends a stream is written now.
      if before ~= nil and at - before < Herdr.EVERY_NS then
        skipped = skipped + 1
        return
      end
      last = at
      local words = view.live
      if words ~= nil and words ~= "" then write_live(words) else write(view) end
    end,
    due = function(): boolean
      local before = last
      if clock == nil or before == nil or clock() - before >= Herdr.EVERY_NS then return true end
      skipped = skipped + 1
      return false
    end,
    perf = function(): mut {string: Json.Value}
      local out: mut {string: Json.Value} = { views = wrote, skipped = skipped, bytes = bytes, most_bytes = most_bytes,
        ms = ns / 1e6, most_ms = most_ns / 1e6 }
      wrote, skipped, bytes, most_bytes, ns, most_ns = 0, 0, 0, 0, 0, 0
      return out
    end,
    note = function(fields: {string: Json.Value})
      local log = o.log
      if log == nil then return end
      local line: mut {string: Json.Value} = { ts_ms = Clock.now_ns() // 1000000, terminal = terminal }
      for k, v in pairs(fields) do
        line[k] = v
      end
      local text, _ = Json.encode(line)
      if text ~= nil then log(text .. "\n") end
    end,
  }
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

--- Where a held chat in terminal `terminal` asks its herdr calls, a JSON line each ([`Herdr.asking`]), beside its
--- reports.
function Herdr.calls_path(data: string, terminal: string): string
  return data .. "/agent/herdr-reports/" .. ChatView.base_name(terminal) .. ".calls"
end

--- Where the answer to that chat's call `id` lands.
function Herdr.answer_path(data: string, terminal: string, id: string): string
  return data .. "/agent/herdr-reports/" .. ChatView.base_name(terminal) .. "." .. id .. ".answer"
end

--- `hc` with `args`, run here (outside a sandbox, where it reaches herdr-core): what it printed (stdout, then
--- stderr), and its exit code.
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

function Herdr.hc(args: {string}): (string, integer)
  local found, why = Proc.find("hc")
  if found == nil then return "no hc on PATH: " .. tostring(why), 127 end
  local result, trouble = Child.run({ found, table.unpack(args) }, { timeout_ns = Clock.seconds(10), stdout = "capture",
    stderr = "capture" })
  if result == nil then return tostring(trouble), 1 end
  return (result.stdout or "") .. (result.stderr or ""), result.code or 1
end

--- The longest a held chat waits for one answer.
local ANSWER_NS <const> = 30 * 1000000000
--- How often a held chat looks for an answer, and a wait for a status.
local LOOK_NS <const> = 20 * 1000000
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
                       sleep: function(ns: integer), clock: function(): integer): Herdr.Serve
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
function Herdr.unheld(o: Herdr.Serving): Herdr.Serve
  local serve = Herdr.serving(o)
  return Herdr.waiting(function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local got, why = serve(name, args)
    if got == nil then return nil, Failure.new(name .. ": " .. tostring(why)) end
    return got
  end, o.sleep or nap, o.clock or Clock.monotonic_ns)
end

--- What serves a held chat's herdr calls ([`Host.terminals`] and the rest, as cosmic.agent.tools' `terminals`): each
--- goes as a line to the calls file, and the answer comes back as a file of its own ([`Herdr.answering`]).
function Herdr.asking(o: Herdr.Asking): Herdr.Serve
  local function ask(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local id = o.id()
    local call: {string: Json.Value} = { id = id, name = name, args = args }
    local line, _ = Json.encode(call)
    if line == nil then return nil, Failure.new(name .. ": the call is no JSON") end
    o.append(line .. "\n")
    local path = o.answer_path(id)
    local deadline = o.clock() + ANSWER_NS
    while o.clock() < deadline do
      local text = o.read(path)
      if text ~= nil and text ~= "" then
        o.remove(path)
        local answer = Json.object_of((Json.decode(text))) or {}
        local trouble = answer["error"]
        if trouble is string then return nil, Failure.new(name .. ": " .. trouble) end
        local ok = answer["ok"]
        if ok == nil then return nil, Failure.new(name .. ": herdr answered nothing") end
        return ok
      end
      o.sleep(LOOK_NS)
    end
    return nil, Failure.new(name .. ": herdr gave no answer in 30 s")
  end
  return Herdr.waiting(ask, o.sleep, o.clock)
end

--- What answers a held chat's herdr calls, outside its sandbox: each call takes the bytes the chat added to its calls
--- file since the last, serves each whole line among them with `serve` ([`Herdr.serving`]), and gives `write` the
--- call's id and its answer, `{"ok": ...}` or `{"error": why}`.
function Herdr.answering(serve: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, string),
                         write: function(id: string, answer: string)): function(data: string)
  return lines_of(function(line: string)
    local call = Json.object_of((Json.decode(line))) or {}
    local id, name = call["id"], call["name"]
    if not (id is string) or id:match("^[%w-]+$") == nil or not (name is string) then return end
    local got, why = serve(name, Json.object_of(call["args"]) or {})
    local reply: {string: Json.Value} = if got ~= nil then { ok = got } else { error = why } end
    local encoded, _ = Json.encode(reply)
    write(id, encoded or "{\"error\":\"no JSON\"}")
  end)
end

--- Installs `files` (paths under `home`) as cosmic's own: a file is written where it is not there, or where it holds
--- what an earlier install wrote (its digest is in `<home>/mods/cosmic/.installed`); a file the person changed is
--- left. `read` and `write` reach the files; `entries` are the + menu's entries by key ([`Herdr.programs`]), each
--- added to programs.json where it has none. Returns the paths written and left. The stamp keeps the kit's
--- version ([`Herdr.KIT_VERSION`]): where `newer_only` (a chat's own install at its start), a kit an older cosmic
--- carries leaves a newer one alone, so two cosmics on one machine (one on PATH, one being built) do not undo
--- each other.
--- The one line a chat in a herdr terminal says at its start, after its install, for a person who sees the terminal
--- (in the cosmic layout nobody does): from the kit's stamp in herdr-app's home (`<home>/mods/cosmic/.installed`), nil
--- where there is no home or no kit, how to add the kit, how to update an older one, else how to see the full view.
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
  return "Switch to the Cosmic layout (palette) for the full view."
end

function Herdr.install(home: string, files: {Herdr.File}, entries: {string: {string: Json.Value}},
                       read: function(path: string): string?, write: function(path: string, data: string): boolean,
                       newer_only?: boolean): Herdr.Installed
  local done: Herdr.Installed = { written = {}, left = {} }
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
  local keys = if keys_text ~= nil then Json.object_of((Json.decode(keys_text))) else nil end
  if keys ~= nil then
    local section: mut {string: Json.Value} = {}
    for k, v in pairs(Json.object_of(keys[Herdr.KEYS_SECTION]) or {}) do
      section[k] = v
    end
    local added = false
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

--- The kit's files: each file the tool carries under `herdr/` (cmd/cosmic/static/herdr), and its path in herdr-app's home.
local KIT <const>: {Herdr.File} = {
  { text = "main.js", path = "mods/cosmic/main.js" },
  { text = "sky.js", path = "mods/cosmic/sky.js" },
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
  { text = "IBMPlexSans-Variable.ttf", path = "mods/cosmic/fonts/IBMPlexSans-Variable.ttf" },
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

--- The + menu's cosmic entry of programs.json: a new chat, by `program` (the tool, bare where PATH finds it).
function Herdr.entry(program: string): {string: Json.Value}
  return { name = "Cosmic", icon = "mods/cosmic/icon.svg", tint = false, tile = "#0d1117", color = "#ffffff",
    run = Json.array({ program, "agent", "chat", "--new" }) }
end

--- The + menu's entries cosmic adds to programs.json, by key: Cosmic ([`Herdr.entry`]), and herdr's own Claude Code
--- entry (key "claude") started through cosmic, so the mod draws it ([`cmd.cosmic.agent.bridge`]).
function Herdr.programs(program: string): {string: {string: Json.Value}}
  return { cosmic = Herdr.entry(program), claude = { run = Json.array({ program, "agent", "bridge" }) } }
end

return Herdr
