--- herdr ([herdr-core and herdr-app](https://github.com/herdrdev)): what `cosmic agent chat` (and `bridge`, Claude
--- Code hosted by cosmic) tells the terminal it runs in, what it writes for the cosmic mod to draw, and the mod,
--- layout and + menu entry it puts in herdr-app's home so cosmic configures itself there.
---
--- herdr-core runs each program in a terminal of its own, whose address it gives in HC_TERMINAL_ID. A program says
--- what it is doing by OSC 7501, the Program Status Protocol ([`Herdr.status`]), and how to start it again after a
--- reboot or a crash by OSC 7577, program resume ([`Herdr.resume`]), signed with the terminal's OSC7577_TOKEN. The
--- chat writes its session, as the mod draws it ([`Herdr.view`]), to `<data>/agent/herdr/<terminal>.json`, which
--- the mod watches.
---
---     local line = Herdr.status({ state = "working", app = "cosmic" })
---     assert(line == "\27]7501;state=working:app=cosmic\27\\")

local type Assets = require("cosmic.web.assets")
local Attach = require("cmd.cosmic.agent.attach")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Name = require("cmd.cosmic.agent.name")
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

  --- What [`Herdr.view`] draws: one chat session as the mod shows it.
  record View
    --- The terminal's address (HC_TERMINAL_ID).
    terminal: string
    session?: integer
    cwd: string
    model?: string
    effort?: string
    --- idle, working, error or ended.
    state: string
    --- Why the last turn failed, where it did.
    error?: string
    --- The model's words of the request under way, before the message that holds them.
    live?: string
    --- The conversation, as the API takes it.
    messages: {Json.Value}
    --- When each message came, in seconds since 1970, by its place in `messages`; 0 where not known.
    ats?: {integer}
    --- How many messages came before `messages` and were let go: the entries' ids count them.
    dropped?: integer
    --- The chat's title, where the caller keeps it (its first prompt may have been let go); else the first prompt's.
    title?: string
    --- How the person answered each permission asked, by the tool call's id: {answer, said, at} ([`Herdr.entries`]).
    asked?: {string: Json.Value}
    --- The input tokens of the last request, cache reads and writes too: how full the context is.
    context?: integer
    --- The session length to aim for, in tokens (the CONTEXT_TARGET setting).
    target?: integer
    --- A quiet line for the person that is no message or failure ("stopped", "nothing waits for /allow").
    note?: string
    --- What waits for the person (bridge mode: a permission Claude Code asks for), as {n, tool, summary, code = {lang,
    --- text}, choices = {{label, call}}, waiting, typing} ([`cmd.cosmic.agent.bridge`]); the mod sends a choice's call.
    ask?: Json.Value
    --- The tool, the first word of the command line /claude starts bridge mode with; "cosmic" where nil.
    program?: string
    --- Who answers, as the person calls it: "Claude Code" in bridge mode; "cosmic" where nil.
    agent?: string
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
    show: function(view: Herdr.View, now?: boolean)
    --- Whether a show that is not `now` would write at this moment: a caller checks it before it builds the words
    --- streaming in. No counts as a view skipped.
    due: function(): boolean
    --- What the views written since the last call cost, as one JSON line's fields, and starts counting afresh:
    --- views written and skipped, their bytes (all, most) and the milliseconds making them took (all, most).
    perf: function(): mut {string: Json.Value}
    --- Appends `fields` as one JSON line to the perf log ([`Options.log`]), with `ts_ms` and `terminal`.
    note: function(fields: {string: Json.Value})
  end

  --- One of the line's functions, as the mod offers it: what to type, what the mod does with it (new: start a chat,
  --- go: show another, stop: interrupt the turn, send: give the line to the chat) and what it does, for a person.
  --- (In the view a new chat's function may carry `argv`, what it starts: /claude.)
  record Function
    call: string
    act: string
    about: string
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

  --- The line's functions, in the order the mod lists them.
  FUNCTIONS: {Herdr.Function}
  --- The kit's version: one more each time a change to the kit (cmd/cosmic/static/herdr, KIT, KEYS, FUNCTIONS) lands,
  --- so a chat started by an older cosmic leaves a newer kit alone ([`Herdr.install`]).
  KIT_VERSION: integer
  --- The role of a chat /help starts (`--role herdr-help`), the brief that follows its system prompt, and its first
  --- prompt where /help is given none.
  HELP_ROLE: string
  HELP_BRIEF: string
  HELP_FIRST: string
  --- The keys.json section of the cosmic layout, and its keys: herdr's keys that open a dialog open the mod's line
  --- instead: the command palette and settings at "/", help at "/help ", the terminal picker at "/go ", a new tab or space at
  --- "/new ", rename at "/rename ", close at "/close".
  KEYS_SECTION: string
  KEYS: {string: string}
  --- The fewest nanoseconds between two writes of a view while the model streams.
  EVERY_NS: integer
  --- The most messages a view holds: the newest.
  MOST_MESSAGES: integer
  --- The most bytes of a view file: the mod reads at most 1 MiB.
  MOST_BYTES: integer
  --- The most bytes of one tool output a view holds.
  MOST_OUTPUT: integer
  --- The most bytes of one text a view holds: a prompt, a reply, a run's code, the words streaming in.
  MOST_TEXT: integer
end

Herdr.FUNCTIONS = {
  { call = "/new", act = "new", about = "start a chat; the rest of the line is its first prompt" },
  { call = "/go", act = "go", about = "show another chat: /go 2" },
  { call = "/tabs", act = "tabs", about = "list the tabs of this space" },
  { call = "/spaces", act = "spaces", about = "list the spaces" },
  { call = "/run", act = "run", about = "start another agent in a new tab: /run codex" },
  { call = "/rename", act = "rename", about = "name this tab: /rename fix login" },
  { call = "/close", act = "close", about = "close this tab and end its terminals" },
  { call = "/stop", act = "stop", about = "stop the turn (Esc does too)" },
  { call = "/exit", act = "send", about = "end this chat" },
  { call = "/theme", act = "theme", about = "use another theme: /theme atom-one-dark" },
  { call = "/zoom", act = "zoom", about = "make everything bigger or smaller: /zoom in, out or reset" },
  { call = "/settings", act = "settings", about = "open herdr's Settings window" },
}
Herdr.KIT_VERSION = 10
Herdr.HELP_ROLE = "herdr-help"
Herdr.HELP_FIRST = "How do I use cosmic in herdr? Show me around."
Herdr.HELP_BRIEF = [[
# Your role: help with cosmic in herdr

This chat helps the person use cosmic in herdr: the cosmic layout, its line, chats, bridge mode (Claude Code), the lists, the keys, and herdr itself as far as cosmic touches it. They started it with /help, and its first message is their question.

- Before your first answer, read the guide: run `print(Host.docs("doc.guides.herdr"))`. Answer from it. For cosmic itself, `Host.docs` takes a module, a function or words. Where you are in herdr, `Host.terminals()` shows the terminals around you.
- Say only what the guide or the docs say is true. Where they do not cover it, say so, and say where to look (`herdr-app --skill`, `hc --skill`, herdr's Settings).
- Keep each answer short: one or two sentences, then the exact thing to type in the line or the key to press, in backticks. One step at a time, never a long list.
- For "show me around", give the first thing to try (send a prompt in the line), then, as they go, one more each reply: `/` and the functions, `/tabs` and `/spaces`, `/go`, `/claude`, `/theme`.
- They type in this chat's own line, so a function they run (`/tabs`) shows its list in place of this chat; `/go` or Esc comes back.
]]
Herdr.KEYS_SECTION = "layout:cosmic"
Herdr.KEYS = {
  ["ctrl-shift-p"] = "cosmic.palette", ["cmd-shift-p"] = "cosmic.palette",
  ["ctrl-shift-k"] = "cosmic.picker", ["cmd-shift-k"] = "cosmic.picker", ["cmd-p"] = "cosmic.picker",
  ["ctrl-,"] = "cosmic.palette", ["cmd-,"] = "cosmic.palette",
  ["ctrl-?"] = "cosmic.help", ["ctrl-shift-/"] = "cosmic.help", ["ctrl-shift-?"] = "cosmic.help",
  ["cmd-/"] = "cosmic.help", ["cmd-shift-/"] = "cosmic.help",
  ["ctrl-shift-n"] = "cosmic.new", ["ctrl-shift-t"] = "cosmic.new", ["cmd-n"] = "cosmic.new", ["cmd-t"] = "cosmic.new",
  ["f2"] = "cosmic.rename", ["shift-f2"] = "cosmic.rename",
  ["ctrl-shift-w"] = "cosmic.close", ["cmd-w"] = "cosmic.close",
}
Herdr.EVERY_NS = 150 * 1000 * 1000
Herdr.MOST_MESSAGES = 400
Herdr.MOST_OUTPUT = 4000
Herdr.MOST_TEXT = 64 * 1024
Herdr.MOST_BYTES = 900 * 1000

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
    local body = line:match("^\27%[200~(.*)$")
    if body == nil then return line end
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
  return text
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
local function safe_name(terminal: string): string
  local name = terminal:gsub("[^%w_-]", "_")
  return name
end

--- The view file's name for terminal `terminal`: its address with what a file name must not hold made `_`.
---
---     assert(Herdr.file_name("vps/t7") == "vps_t7.json")
function Herdr.file_name(terminal: string): string
  local name = safe_name(terminal)
  return name .. ".json"
end

--- `text` cut to `most` bytes at a character's edge, "…" marking the cut.
local function cut(text: string, most: integer): string
  if #text <= most then return text end
  local i = most
  while i > 0 do
    local byte = text:byte(i + 1) or 0
    if byte < 0x80 or byte >= 0xc0 then break end
    i = i - 1
  end
  return text:sub(1, i) .. "\n…"
end

--- The first line of `text` that is not blank, trimmed; nil where there is none.
local function first_line(text: string): string?
  for line in text:gmatch("[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then return trimmed end
  end
  return nil
end

--- The language the mod's code view knows `lang` by: Teal as Lua, which its highlighter has and Teal reads like.
local function code_language(lang: string): string
  local l = lang:lower()
  if l == "teal" or l == "tl" then return "lua" end
  return l
end

--- `text` (Markdown) as the parts the mod draws: {kind = "text", text} for prose and {kind = "code", lang, text} for
--- each fenced code block (``` or ~~~), its language as [`code_language`] names it. A fence left open runs to the end,
--- and its part says `open = true`.
---
---     local p = Herdr.parts("Look:\n```lua\nprint(1)\n```\nDone.")
---     assert(#p == 3 and Json.object_of(p[2])["lang"] == "lua" and Json.object_of(p[2])["text"] == "print(1)")
function Herdr.parts(text: string): {Json.Value}
  local out: mut {Json.Value} = {}
  local prose: mut {string} = {}
  local code: mut {string} = {}
  local fence: string? = nil
  local lang = ""
  local function flush_prose()
    local joined = table.concat(prose, "\n")
    if joined:match("%S") ~= nil then out[#out + 1] = { kind = "text", text = joined } end
    for i = #prose, 1, -1 do
      table.remove(prose, i)
    end
  end
  local function flush_code(open?: boolean)
    local block: mut {string: Json.Value} = { kind = "code", lang = code_language(lang), text = table.concat(code, "\n") }
    if open == true then block["open"] = true end
    out[#out + 1] = block
    for i = #code, 1, -1 do
      table.remove(code, i)
    end
  end
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local open = fence
    if open == nil then
      local marks, info = line:match("^ ? ? ?(```+)%s*([^`%s]*)")
      if marks == nil then marks, info = line:match("^ ? ? ?(~~~+)%s*(%S*)") end
      if marks ~= nil then
        flush_prose()
        fence, lang = marks, info or ""
      else
        prose[#prose + 1] = line
      end
    else
      local closing = line:match("^ ? ? ?([`~]+)%s*$")
      if closing ~= nil and closing:sub(1, 1) == open:sub(1, 1) and #closing >= #open then
        flush_code()
        fence = nil
      else
        code[#code + 1] = line
      end
    end
  end
  if fence ~= nil then flush_code(true) else flush_prose() end
  return Json.array(out)
end

--- The text of a tool result's content: a string, or the text of its blocks.
local function result_text(content?: Json.Value): string
  if content is string then return content end
  local out: mut {string} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local block = Json.object_of(one)
    local text = if block ~= nil then Json.string_of(block["text"]) else nil end
    if text ~= nil then out[#out + 1] = text end
  end
  return table.concat(out, "\n")
end

--- A prompt as the person wrote it: without the lines programs add before ("[you ran ...]") and after it ("[sent
--- ...]"); nil for one that is all such lines ("[begin]").
local function said_by_person(text: string): string?
  local left = text
  while true do
    local after = left:match("^%[[^\n]*%]\n(.*)$")
    if after == nil then break end
    left = after
  end
  while true do
    local before = left:match("^(.-)%s*\n%[[^\n]*%]%s*$")
    if before == nil then break end
    left = before
  end
  if left:match("^%[[^\n]*%]$") ~= nil or left:match("^%s*$") ~= nil then return nil end
  return left
end

--- `seconds` in words: "<1s", "4s", "1m 5s", "2h 3m".
local function took_text(seconds: integer): string
  if seconds < 1 then return "<1s" end
  if seconds < 60 then return tostring(seconds) .. "s" end
  if seconds < 3600 then return string.format("%dm %ds", seconds // 60, seconds % 60) end
  return string.format("%dh %dm", seconds // 3600, seconds % 3600 // 60)
end

--- "Ran 3 actions": the title of a group of runs.
local function runs_title(n: integer, running: boolean): string
  local verb = if running then "Running " else "Ran " end
  local noun = if n == 1 then " action" else " actions" end
  return verb .. tostring(n) .. noun
end

--- `entries` with each stretch of runs side by side folded into one {kind = "runs", id, title, note, at, took, runs};
--- `note` ("1 failed") is there when a run failed; `at` is when the first began and `took` ("4s") how long they all
--- took, once none runs. `ended` gives when each run's result came.
local function group_runs(entries: {Json.Value}, ended: {string: integer}, saids: {string: Json.Value}): {Json.Value}
  local out: mut {Json.Value} = {}
  local group: mut {Json.Value} = {}
  local function flush()
    if #group == 0 then return end
    local running, failed, stopped = false, 0, 0
    local first, last = 0, 0
    for _, r in ipairs(group) do
      local run = Json.object_of(r) or {}
      if run["status"] == "running" then running = true end
      if run["status"] == "failed" then failed = failed + 1 end
      if run["status"] == "stopped" then stopped = stopped + 1 end
      local at = Json.integer_of(run["at"]) or 0
      if at > 0 and first == 0 then first = at end
      local done = ended[Json.string_of(run["id"]) or ""] or 0
      if done > last then last = done end
    end
    local head = Json.object_of(group[1]) or {}
    local title = runs_title(#group, running)
    local runs = Json.array(group)
    local entry: mut {string: Json.Value} = { kind = "runs", id = "g" .. (Json.string_of(head["id"]) or ""),
      title = title, runs = runs }
    local notes: mut {string} = {}
    if failed > 0 then notes[#notes + 1] = tostring(failed) .. " failed" end
    if stopped > 0 then notes[#notes + 1] = tostring(stopped) .. " stopped" end
    if #notes > 0 then entry["note"] = table.concat(notes, ", ") end
    local answers: mut {string} = {}
    local seen: mut {string: boolean} = {}
    for _, r in ipairs(group) do
      local said = Json.string_of((Json.object_of(r) or {})["asked"])
      if said ~= nil and seen[said] == nil then
        seen[said] = true
        answers[#answers + 1] = said
      end
    end
    if #answers > 0 then entry["asked"] = table.concat(answers, ", ") end
    if first > 0 then entry["at"] = first end
    if first > 0 and last >= first and not running then entry["took"] = took_text(last - first) end
    out[#out + 1] = entry
    -- The words the person gave answering a run's ask follow its runs, as their own message.
    for _, r in ipairs(group) do
      local said = saids[Json.string_of((Json.object_of(r) or {})["id"]) or ""]
      if said ~= nil then out[#out + 1] = said end
    end
    group = {}
  end
  for _, entry in ipairs(entries) do
    local e = Json.object_of(entry)
    if e ~= nil and e["kind"] == "run" then
      group[#group + 1] = entry
    else
      flush()
      out[#out + 1] = entry
    end
  end
  flush()
  return out
end

--- `text` with `mark` before each line: Edit's old and new strings as a diff.
local function marked(mark: string, text: string): string
  local out: mut {string} = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = mark .. line
  end
  return table.concat(out, "\n")
end

--- What a cosmic run does, from the Host functions it calls, in order, each with its first string argument:
--- "find ., read_range money.tl, read nope.txt". Past three, "and N more". Nil when it calls none.
---
---     assert(Herdr.lua_summary('print(Host.read("a.tl"))\nHost.write("b", "x")') == "read a.tl, write b")
---     assert(Herdr.lua_summary("print(1)") == nil)
function Herdr.lua_summary(code: string): string?
  local calls: mut {string} = {}
  local seen: mut {string: boolean} = {}
  for name, rest in code:gmatch("Host%.([%a_][%w_]*)%s*(%b())") do
    local first = rest:match('^%(%s*"([^"\n]*)"') or rest:match("^%(%s*'([^'\n]*)'")
    local one = if first ~= nil and first ~= "" then name .. " " .. first else name end
    if seen[one] == nil then
      seen[one] = true
      calls[#calls + 1] = one
    end
  end
  if #calls == 0 then return nil end
  if #calls <= 3 then return table.concat(calls, ", ") end
  return table.concat({ calls[1], calls[2], calls[3] }, ", ") .. " and " .. tostring(#calls - 3) .. " more"
end

--- Why a run failed, in a few words, from its `output`: the checker's refusal, else the output's last line, cut.
---
---     assert(Herdr.failure("The checker refused the snippet, so it did not run:\nrun.tl:5: bad") == "checker refused it")
---     assert(Herdr.failure("x\nError: run.tl:2: host: read: nope.txt: No such file") == "read: nope.txt: No such file")
function Herdr.failure(output: string): string?
  if output:match("^The checker refused") ~= nil then return "checker refused it" end
  local last: string? = nil
  for line in output:gmatch("[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then last = trimmed end
  end
  if last == nil then return nil end
  -- Where the error rose (run.tl:5:, host:) says nothing to the person: what failed and why stays.
  last = last:gsub("^Error:%s*", ""):gsub("^[%w_./-]+%.tl:%d+:%s*", ""):gsub("^host:%s*", "")
  if #last > 72 then last = last:sub(1, 71) .. "…" end
  return last
end

--- A turn's error as one sentence the person reads, and the whole of it where that says more (the mod folds it).
--- An API answer (HTTP 400: {"error": {"message": ...}}) gives its message and what the status means.
---
---     local said, detail = Herdr.error_sentence('HTTP 529: {"error":{"type":"overloaded_error","message":"Overloaded"}}')
---     assert(said == "The API is overloaded (HTTP 529): Overloaded." and detail ~= nil)
function Herdr.error_sentence(why: string): string, string?
  local status, rest = why:match("^HTTP (%d+):%s*(.*)$")
  local message: string? = nil
  if rest ~= nil then
    local body = Json.decode_object(rest)
    local inner = if body ~= nil then Json.object_of(body["error"]) else nil end
    message = if inner ~= nil then Json.string_of(inner["message"]) else nil end
    message = message or first_line(rest)
  end
  local said: string
  if status ~= nil then
    local what = ({
      ["400"] = "The API refused the request", ["401"] = "The API key was refused",
      ["403"] = "The API key may not do this", ["404"] = "The API does not know this model or path",
      ["413"] = "The request is too large for the API", ["429"] = "The API limits this key's rate for now",
      ["500"] = "The API failed", ["529"] = "The API is overloaded",
    })[status] or "The API answered with an error"
    said = what .. " (HTTP " .. status .. ")" .. (if message ~= nil and message ~= "" then ": " .. message else "" end)
  else
    said = first_line(why) or why
  end
  local long = #said > 160
  if long then said = said:sub(1, 159) .. "…" end
  said = said:gsub("^%l", string.upper)
  if said:match("[.!?…]$") == nil then said = said .. "." end
  -- The whole is folded under the sentence only where it says more: an API body, more lines, or words cut.
  local whole = why:gsub("%s+$", "")
  if status == nil and not long and whole:find("\n", 1, true) == nil then return said, nil end
  return said, whole
end

--- How the mod shows a call of tool `name` with `input`: its one line, the language of its code, and its code.
--- Cosmic's run (`code`) is Lua; Claude Code's tools (Bash, Read, Edit, Write, Grep, Glob, WebFetch, WebSearch, Task)
--- show what they act on; any other tool, its input as JSON.
---
---     local summary, lang, code = Herdr.tool("Bash", { command = "make test", description = "Run the tests" })
---     assert(summary == "Run the tests" and lang == "sh" and code == "make test")
function Herdr.tool(name: string, input: {string: Json.Value}): string, string, string
  local function field(key: string): string
    return Json.string_of(input[key]) or ""
  end
  local code = Json.string_of(input["code"])
  if code ~= nil then return Herdr.lua_summary(code) or first_line(code) or name, "lua", code end
  local path = field("file_path")
  if name == "Bash" then
    local command = field("command")
    local about = field("description")
    return (if about ~= "" then about else first_line(command) or name end), "sh", command
  elseif name == "Read" then
    return "Read " .. path, "text", path
  elseif name == "Edit" then
    return "Edit " .. path, "diff", marked("-", field("old_string")) .. "\n" .. marked("+", field("new_string"))
  elseif name == "Write" then
    return "Write " .. path, "text", field("content")
  elseif name == "Grep" or name == "Glob" then
    local where = field("path")
    return name .. " " .. field("pattern"), "text", field("pattern") .. (if where ~= "" then " in " .. where else "" end)
  elseif name == "WebFetch" then
    return "Fetch " .. field("url"), "text", field("url") .. "\n" .. field("prompt")
  elseif name == "WebSearch" then
    return "Search " .. field("query"), "text", field("query")
  elseif name == "Task" or name == "Agent" then
    local about = field("description")
    return (if about ~= "" then about else name end), "markdown", field("prompt")
  end
  local text, _ = Json.encode(input)
  return name, "json", text or ""
end

--- The entries the mod draws of the newest MOST_MESSAGES of `messages`, in order, and whether older ones were left out:
--- {kind = "you", parts, at}, {kind = "note", text, at} (herdr's note about a helper), {kind = "said", parts} (parts as
--- [`Herdr.parts`] makes them, each text cut at MOST_TEXT), {kind = "run", status (running, failed, ran, or stopped
--- where `settled` says no turn runs but no result came: the chat or its machine died), summary, code = {lang, text},
--- output, at, took} (a tool call: its first line, its code, what it gave, when it began and how long it took, and
--- `asked` ("you allowed") where the person answered its permission ask), {kind = "picture"}. Words the person gave
--- answering an ask (`asked` {answer, said, at} by tool call id) follow its runs as {kind = "you", asked = the run's
--- summary}. A tool result joins its call; a run's reply is said after it. Runs side by side fold into {kind = "runs",
--- title ("Ran 2 actions"), note ("1 failed"), at, took, runs}. Each entry has an `id` that stays while the chat grows:
--- its message's place in `messages` and its block's in the message.
---
---     local e = Herdr.entries({ { role = "user", content = "hi" }, { role = "assistant", content = { { type = "text", text = "**yo**" } } } })
---     assert(Json.object_of(Json.array_of(Json.object_of(e[2])["parts"])[1])["text"] == "**yo**")
function Herdr.entries(messages: {Json.Value}, ats?: {integer}, asked?: {string: Json.Value}, dropped?: integer,
                       settled?: boolean): {Json.Value}, boolean
  local offset = dropped or 0
  local out: mut {Json.Value} = {}
  local saids: mut {string: Json.Value} = {}
  local calls: mut {string: mut {string: Json.Value}} = {}
  local ended: mut {string: integer} = {}
  local first = math.max(1, #messages - Herdr.MOST_MESSAGES + 1)
  local function id_of(call: {string: Json.Value}): string
    return Json.string_of(call["id"]) or ""
  end
  local function parts_of(text: string): {Json.Value}
    return Herdr.parts(cut(text, Herdr.MOST_TEXT))
  end
  for i = first, #messages do
    local message = Json.object_of(messages[i])
    local role = if message ~= nil then message["role"] else nil end
    local content = if message ~= nil then message["content"] else nil end
    local at = if ats ~= nil then ats[i] or 0 else 0 end
    local function you(id: string, text: string)
      -- herdr types notes about a chat's helpers into it, as `<hc>t9 fixer exited (exit 0). Read: hc read t9</hc>`:
      -- herdr's words, not the person's, so they show as a note, without the command meant for the model.
      local note = text:match("^%s*<hc>(.-)</hc>%s*$")
      if note ~= nil then
        note = note:gsub("%s*Read: hc read %S+%s*$", "")
        local entry: mut {string: Json.Value} = { kind = "note", id = id, text = cut(note, Herdr.MOST_TEXT) }
        if at > 0 then entry["at"] = at end
        out[#out + 1] = entry
        return
      end
      local parts = parts_of(text)
      local entry: mut {string: Json.Value} = { kind = "you", id = id, parts = parts }
      if at > 0 then entry["at"] = at end
      out[#out + 1] = entry
    end
    -- A prompt's files show as chips above its words, never their bytes: the person's words follow them.
    local function prompt(id: string, text: string)
      local files, words = Attach.shown(text)
      local mine = said_by_person(words)
      if #files == 0 then
        if mine ~= nil then you(id, mine) end
        return
      end
      local entry: mut {string: Json.Value} = { kind = "you", id = id, parts = parts_of(mine or ""),
        files = Attach.json(files) }
      if mine == nil then entry["parts"] = Json.array({}) end
      if at > 0 then entry["at"] = at end
      out[#out + 1] = entry
    end
    local has_files = false
    if role == "user" and content is string then
      prompt(tostring(i + offset), content)
    elseif role == "user" or role == "assistant" then
      for b, one in ipairs(Json.array_of(content) or {}) do
        local id = tostring(i + offset) .. "." .. tostring(b)
        local block = Json.object_of(one) or {}
        local kind = block["type"]
        local text = Json.string_of(block["text"])
        if kind == "text" and text ~= nil then
          if role == "assistant" then
            local parts = parts_of(text)
            out[#out + 1] = { kind = "said", id = id, parts = parts }
          else
            if text:match("^%[attached %a+ ") ~= nil then has_files = true end
            prompt(id, text)
          end
        elseif kind == "image" then
          -- A file the prompt carries is a chip of its prompt already.
          if not (role == "user" and has_files) then
            out[#out + 1] = { kind = "picture", id = id }
          end
        elseif kind == "tool_use" then
          local input = Json.object_of(block["input"]) or {}
          local name = Json.string_of(block["name"]) or "run"
          local summary, lang, code = Herdr.tool(name, input)
          local shown = cut(code, Herdr.MOST_TEXT):gsub("\n+$", "")
          local call: mut {string: Json.Value} = { kind = "run", id = id, status = "running",
            summary = summary, code = { lang = lang, text = shown } }
          if at > 0 then call["at"] = at end
          out[#out + 1] = call
          local use = Json.string_of(block["id"])
          if use ~= nil then calls[use] = call end
          local answered = if use ~= nil and asked ~= nil then Json.object_of(asked[use]) else nil end
          if answered ~= nil then
            local word = Json.string_of(answered["answer"]) or "answered"
            call["asked"] = "you " .. word
            local said = Json.string_of(answered["said"])
            if said ~= nil then
              local you_said: mut {string: Json.Value} = { kind = "you", id = id .. "y", parts = parts_of(said),
                asked = summary }
              local when = Json.integer_of(answered["at"])
              if when ~= nil and when > 0 then you_said["at"] = when end
              saids[id] = you_said
            end
          end
          local reply = Json.string_of(input["reply"])
          if reply ~= nil and reply:match("^%s*$") == nil then
            local parts = parts_of(reply)
            out[#out + 1] = { kind = "said", id = id .. "r", parts = parts }
          end
        elseif kind == "tool_result" then
          local use = Json.string_of(block["tool_use_id"])
          local call = if use ~= nil then calls[use] else nil end
          if call ~= nil then
            local output = cut(result_text(block["content"]), Herdr.MOST_OUTPUT)
            if output ~= "" then call["output"] = output:gsub("\n+$", "") end
            call["status"] = if block["is_error"] == true then "failed" else "ran" end
            local reason = if block["is_error"] == true then Herdr.failure(output) else nil end
            if reason ~= nil then call["reason"] = reason end
            local started = Json.integer_of(call["at"]) or 0
            if at > 0 and started > 0 and at >= started then
              ended[id_of(call)] = at
              call["took"] = took_text(at - started)
            end
          end
        end
      end
    end
  end
  -- With no turn running, a call with no result never ends: the process running it died (a reboot, a crash).
  if settled == true then
    for _, call in pairs(calls) do
      if call["status"] == "running" then call["status"] = "stopped" end
    end
  end
  return Json.array(group_runs(out, ended, saids)), first > 1 or offset > 0
end

--- The answers to an ask, as functions ([`Herdr.view`] lists them while one waits).
local ASK_FUNCTIONS <const>: {Herdr.Function} = {
  { call = "/allow", act = "send", about = "allow the ask (or ask N)" },
  { call = "/always", act = "send", about = "allow it, and keep the rule Claude Code suggests" },
  { call = "/deny", act = "send", about = "deny it; words after say why" },
  { call = "/answer", act = "send", about = "answer a question: the ask's number, then an option" },
}

--- A chat's title: the first words of its first prompt that make a name ([`Name.from_prompt`]), or nil.
function Herdr.named(messages: {Json.Value}): string?
  for _, m in ipairs(messages) do
    local message = Json.object_of(m)
    local content = if message ~= nil and message["role"] == "user" then message["content"] else nil end
    local first = Json.object_of((Json.array_of(content) or {})[1])
    local text = if content is string then content elseif first ~= nil then Json.string_of(first["text"]) else nil end
    if text ~= nil then
      local _, words = Attach.shown(text)
      local name = Name.from_prompt(words)
      if name ~= nil then return name end
    end
  end
  return nil
end

--- The line's functions as the mod takes them: [`Herdr.FUNCTIONS`], and /claude, which starts bridge mode with
--- `program`, and the answers to an ask where `asking`.
function Herdr.functions(program: string, asking?: boolean): Json.Value
  local out: mut {Json.Value} = {}
  for _, f in ipairs(Herdr.FUNCTIONS) do
    out[#out + 1] = { call = f.call, act = f.act, about = f.about }
  end
  out[#out + 1] = { call = "/help", act = "help",
    about = "ask a new chat about cosmic and herdr; the rest of the line is your question",
    argv = Json.array({ program, "agent", "chat", "--new", "--role", Herdr.HELP_ROLE }), first = Herdr.HELP_FIRST }
  out[#out + 1] = { call = "/claude", act = "new",
    about = "start a Claude Code chat (bridge mode); the rest of the line is its first prompt",
    argv = Json.array({ program, "agent", "bridge" }) }
  -- While an ask waits, its answers are functions too, so "/" lists them and a picked row never runs another.
  if asking == true then
    for _, f in ipairs(ASK_FUNCTIONS) do
      out[#out + 1] = { call = f.call, act = f.act, about = f.about }
    end
  end
  return Json.array(out)
end

--- The view of `v` as JSON, all the mod needs to draw it: {v = 2, terminal, session, title, place, model, effort,
--- state, error, note, ask, context = {target, share, label}, functions, perf, updated, about, entries, earlier}
--- (`about`: the first line of the person's last prompt, which the lists show under the title; the words
--- streaming in go to the live file instead: [`Herdr.live`]); `title` is `v.title`, else the first prompt's first
--- words (else `#<session>`, else "new"), `place` the last name of `cwd`, `share` the context's share of its target
--- (0.25), `label` that in words ("context 25% of 250k"), `updated` the time in seconds and `earlier` whether older
--- entries are left out. `perf` ([`Herdr.open`]) goes in as given. The functions are [`Herdr.FUNCTIONS`] and /claude.
function Herdr.view(v: Herdr.View, time: integer, perf?: {string: Json.Value}): string
  local name = v.title or Herdr.named(v.messages)
  local session = v.session
  local title = name or (if session ~= nil then "#" .. tostring(session) else "new" end)
  local out: mut {string: Json.Value} = { v = 2, terminal = v.terminal, title = title,
    place = v.cwd:match("([^/]+)/*$") or v.cwd, state = v.state, updated = time,
    functions = Herdr.functions(v.program or "cosmic", v.ask ~= nil) }
  if perf ~= nil then out["perf"] = perf end
  out["agent"] = v.agent or "cosmic"
  local model, effort, why = v.model, v.effort, v.error
  if model ~= nil then out["model"] = model end
  if effort ~= nil and effort ~= "" then out["effort"] = effort end
  if why ~= nil then
    local said, detail = Herdr.error_sentence(why)
    out["error"] = said
    if detail ~= nil then out["error_detail"] = detail end
  end
  local note, ask = v.note, v.ask
  if note ~= nil then out["note"] = note end
  if ask ~= nil then out["ask"] = ask end
  local context, target = v.context, v.target
  if session ~= nil then out["session"] = session end
  if context ~= nil and context > 0 and target ~= nil and target > 0 then
    local share = math.floor(context * 1000 / target + 0.5) / 1000
    local label = string.format("context %d%% of %dk", math.floor(share * 100 + 0.5), (target + 500) // 1000)
    out["context"] = { target = target, share = share, label = label }
  end
  -- The mod reads the file whole and at most 1 MiB of it (readTextFile): past MOST_BYTES the oldest entries go,
  -- half of them at a time. Each text is cut at MOST_TEXT, so the newest entries always fit.
  local entries, earlier = Herdr.entries(v.messages, v.ats, v.asked, v.dropped,
    v.state ~= "working" and v.state ~= "blocked")
  -- What the session is about, for the lists: the person's last prompt, its first line.
  for i = #entries, 1, -1 do
    local entry = Json.object_of(entries[i]) or {}
    if entry["kind"] == "you" and entry["asked"] == nil then
      for _, part in ipairs(Json.array_of(entry["parts"]) or {}) do
        local text = Json.string_of((Json.object_of(part) or {})["text"])
        local line = if text ~= nil then first_line(text) else nil end
        if line ~= nil and out["about"] == nil then
          out["about"] = (cut(line, 200):gsub("\n", ""))
        end
      end
      if out["about"] ~= nil then break end
    end
  end
  local dropped = 0
  while true do
    local kept: mut {Json.Value} = {}
    for i, entry in ipairs(entries) do
      if i > dropped then kept[#kept + 1] = entry end
    end
    out["entries"] = Json.array(kept)
    out["earlier"] = earlier or dropped > 0
    local text, _ = Json.encode(out)
    if text ~= nil and (#text <= Herdr.MOST_BYTES or #kept == 0) then return text end
    if text == nil then return "{}" end
    dropped = dropped + math.max(1, (#entries - dropped) // 2)
  end
end

--- The words streaming in, as the live file beside the view holds them: {v = 1, seq, at_ms, parts, holding}. `parts`
--- are [`Herdr.parts`] of `text` (cut at MOST_TEXT) but a code block not yet closed, which is held back until it is
--- whole: `holding` counts its lines so far (0: none). An empty `text` is an empty live file: nothing streams.
---
---     local live = Json.object_of((Json.decode(Herdr.live("Here:\n```lua\nlocal x", 1, 9)))) or {}
---     assert(#(Json.array_of(live["parts"]) or {}) == 1 and live["holding"] == 1)
function Herdr.live(text: string, seq: integer, at_ms: integer): string
  local parts: mut {Json.Value} = {}
  local holding = 0
  for _, part in ipairs(Herdr.parts(cut(text, Herdr.MOST_TEXT))) do
    local p = Json.object_of(part) or {}
    if p["open"] == true then
      local _, breaks = (Json.string_of(p["text"]) or ""):gsub("\n", "")
      holding = breaks + 1
    else
      parts[#parts + 1] = part
    end
  end
  local out: {string: Json.Value} = { v = 1, seq = seq, at_ms = at_ms, parts = Json.array(parts), holding = holding }
  local encoded, _ = Json.encode(out)
  return encoded or "{}"
end

--- The live file's name for terminal `terminal`, beside its view: `<name>.live.json`.
function Herdr.live_name(terminal: string): string
  return safe_name(terminal) .. ".live.json"
end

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
      d.put(Herdr.status({ state = state, app = "cosmic", msg = msg }))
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
  local path = if dir ~= nil then dir .. "/" .. Herdr.file_name(terminal) else nil end
  local live_path = if dir ~= nil then dir .. "/" .. Herdr.live_name(terminal) else nil end
  -- Whether the live file holds words, so the next view empties it once.
  local streaming = false
  local clock = o.clock
  local last: integer? = nil
  -- What the views cost, for the next perf(); each view also carries the cost of the one before it, and when it
  -- was written (ms since 1970), so the mod can tell how long a view took to reach it.
  local seq, wrote, skipped, bytes, most_bytes, ns, most_ns = 0, 0, 0, 0, 0, 0, 0
  local before_bytes, before_ns = 0, 0
  local function write(view: Herdr.View)
    local write_to = o.write
    if path == nil or write_to == nil then return end
    local started = Clock.now_ns()
    seq = seq + 1
    local text = Herdr.view(view, time(), { seq = seq, at_ms = started // 1000000, before_bytes = before_bytes,
      before_ms = before_ns / 1e6 })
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
    local text = Herdr.live(words, seq, started // 1000000)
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
    show = function(view: Herdr.View, now?: boolean)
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
  return data .. "/agent/herdr-perf/" .. safe_name(terminal) .. ".jsonl"
end

--- Where a held chat in terminal `terminal` appends its report lines, under `data` (the cosmic data directory): beside
--- sessions.db, which the session may write, and out of the directory the mod watches.
function Herdr.reports_path(data: string, terminal: string): string
  return data .. "/agent/herdr-reports/" .. safe_name(terminal) .. ".lines"
end

--- Where a held chat in terminal `terminal` asks its herdr calls, a JSON line each ([`Herdr.asking`]), beside its
--- reports.
function Herdr.calls_path(data: string, terminal: string): string
  return data .. "/agent/herdr-reports/" .. safe_name(terminal) .. ".calls"
end

--- Where the answer to that chat's call `id` lands.
function Herdr.answer_path(data: string, terminal: string, id: string): string
  return data .. "/agent/herdr-reports/" .. safe_name(terminal) .. "." .. id .. ".answer"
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

--- `text` as it goes between a JSON string's quotes.
local function in_json(text: string): string
  return Json.quote(text):sub(2, -2)
end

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
      text = text:gsub("@VIEWS@", function(): string return in_json(views) end)
      -- The mod's perf files go beside the chats' (Herdr.perf_path): the views' folder, "-perf".
      text = text:gsub("@PERF@", function(): string return in_json(views .. "-perf") end)
      text = text:gsub("@PROGRAM@", function(): string return in_json(program) end)
      local functions, _ = Json.encode(Herdr.functions(program))
      text = text:gsub("\"@FUNCTIONS@\"", function(): string return functions or "[]" end)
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

--- What `cosmic agent herdr wait` prints, for a mod on another machine that cannot watch the folder: {dir, now,
--- changed}, `changed` the names of `files` (name -> modified at, in ms) modified at or after `since` (all where
--- nil), sorted; `now` is the `since` of the next wait. At, not after: a write in the same millisecond as the last
--- look is read again, never missed.
---
---     local out = Herdr.changes("/d", { ["t3.json"] = 20, ["t4.json"] = 5 }, 30, 10)
---     assert(Json.string_of(Json.array_of(out["changed"])[1]) == "t3.json" and out["now"] == 30)
function Herdr.changes(dir: string, files: {string: integer}, now: integer, since?: integer): {string: Json.Value}
  local changed: mut {string} = {}
  for name, at in pairs(files) do
    if since == nil or at >= since then changed[#changed + 1] = name end
  end
  table.sort(changed)
  local names: mut {Json.Value} = {}
  for _, name in ipairs(changed) do
    names[#names + 1] = name
  end
  return { dir = dir, now = now, changed = Json.array(names) }
end

--- The + menu's entries cosmic adds to programs.json, by key: Cosmic ([`Herdr.entry`]), and herdr's own Claude Code
--- entry (key "claude") started through cosmic, so the mod draws it ([`cmd.cosmic.agent.bridge`]).
function Herdr.programs(program: string): {string: {string: Json.Value}}
  return { cosmic = Herdr.entry(program), claude = { run = Json.array({ program, "agent", "bridge" }) } }
end

return Herdr
