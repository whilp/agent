--- herdr ([herdr-core and herdr-app](https://github.com/herdrdev)): what `cosmic agent chat` tells the terminal it
--- runs in, what it writes for the cosmic mod to draw, and the mod, layout and + menu entry it puts in herdr-app's
--- home so cosmic configures itself there.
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
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Name = require("cmd.cosmic.agent.name")

local record Herdr
  --- A status word of OSC 7501. herdr-app shows idle after a turn as done until the person looks.
  enum State "idle" "working" "blocked" "error" "clear" end

  --- One OSC 7501 report: the root record of the terminal.
  record Report
    state: Herdr.State
    --- The program's name, which herdr shows in place of the process's.
    app?: string
    --- What it works on.
    title?: string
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
    --- idle, working, error or ended.
    state: string
    --- Why the last turn failed, where it did.
    error?: string
    --- The model's words of the request under way, before the message that holds them.
    live?: string
    --- The conversation, as the API takes it.
    messages: {Json.Value}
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
    --- The time in seconds since 1970; nil for the system's clock.
    time?: function(): integer
  end

  --- A chat in a herdr terminal ([`Herdr.open`]).
  record Here
    terminal: string
    --- The view file, where there is a data directory.
    path?: string
    report: Herdr.Reporter
    --- Writes `view` to the view file, at most once each [`Herdr.EVERY_NS`] unless `now`.
    show: function(view: Herdr.View, now?: boolean)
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

  --- The fewest nanoseconds between two writes of a view while the model streams.
  EVERY_NS: integer
  --- The most messages a view holds: the newest.
  MOST_MESSAGES: integer
  --- The most bytes of a view file: the mod reads at most 1 MiB.
  MOST_BYTES: integer
  --- The most bytes of one tool output a view holds.
  MOST_OUTPUT: integer
end

Herdr.EVERY_NS = 150 * 1000 * 1000
Herdr.MOST_MESSAGES = 400
Herdr.MOST_OUTPUT = 4000
Herdr.MOST_BYTES = 900 * 1000

--- The OSC 7501 report of `r`: `ESC ] 7501 ; state=...[:app=][:title=b64][:msg=b64] ESC \`.
---
---     assert(Herdr.status({ state = "idle", msg = "hi" }) == "\27]7501;state=idle:msg=aGk=\27\\")
function Herdr.status(r: Herdr.Report): string
  local fields: mut {string} = { "state=" .. r.state }
  local app = r.app
  if app ~= nil and app:match("^[%w_.-]+$") ~= nil then fields[#fields + 1] = "app=" .. app end
  local title, msg = r.title, r.msg
  if title ~= nil and title ~= "" then fields[#fields + 1] = "title=" .. Codec.base64(title) end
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

--- The view file's name for terminal `terminal`: its address with what a file name must not hold made `_`.
---
---     assert(Herdr.file_name("vps/t7") == "vps_t7.json")
function Herdr.file_name(terminal: string): string
  local name = terminal:gsub("[^%w_-]", "_")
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

--- The entries the mod draws of `messages`, in order: {kind = "you", text}, {kind = "said", text} (Markdown),
--- {kind = "run", code, output, error} (a tool call and what it gave), {kind = "picture"}. A tool result joins its
--- call; a run's reply is said after it.
---
---     local e = Herdr.entries({ { role = "user", content = "hi" }, { role = "assistant", content = { { type = "text", text = "**yo**" } } } })
---     assert(Json.object_of(e[2])["text"] == "**yo**")
function Herdr.entries(messages: {Json.Value}): {Json.Value}
  local out: mut {Json.Value} = {}
  local calls: mut {string: mut {string: Json.Value}} = {}
  local first = math.max(1, #messages - Herdr.MOST_MESSAGES + 1)
  for i = first, #messages do
    local message = Json.object_of(messages[i])
    local role = if message ~= nil then message["role"] else nil end
    local content = if message ~= nil then message["content"] else nil end
    if role == "user" and content is string then
      local text = said_by_person(content)
      if text ~= nil then out[#out + 1] = { kind = "you", text = text } end
    elseif role == "user" or role == "assistant" then
      for _, one in ipairs(Json.array_of(content) or {}) do
        local block = Json.object_of(one) or {}
        local kind = block["type"]
        local text = Json.string_of(block["text"])
        if kind == "text" and text ~= nil then
          if role == "assistant" then
            out[#out + 1] = { kind = "said", text = text }
          else
            local mine = said_by_person(text)
            if mine ~= nil then out[#out + 1] = { kind = "you", text = mine } end
          end
        elseif kind == "image" then
          out[#out + 1] = { kind = "picture" }
        elseif kind == "tool_use" then
          local input = Json.object_of(block["input"]) or {}
          local code = Json.string_of(input["code"]) or Json.string_of(input["command"]) or ""
          local call: mut {string: Json.Value} = { kind = "run", name = Json.string_of(block["name"]) or "run",
            code = code, output = "" }
          out[#out + 1] = call
          local id = Json.string_of(block["id"])
          if id ~= nil then calls[id] = call end
          local reply = Json.string_of(input["reply"])
          if reply ~= nil and reply:match("^%s*$") == nil then
            out[#out + 1] = { kind = "said", text = reply }
          end
        elseif kind == "tool_result" then
          local id = Json.string_of(block["tool_use_id"])
          local call = if id ~= nil then calls[id] else nil end
          if call ~= nil then
            call["output"] = cut(result_text(block["content"]), Herdr.MOST_OUTPUT)
            call["error"] = block["is_error"] == true
          end
        end
      end
    end
  end
  return Json.array(out)
end

--- The view of `v` as JSON: {v = 1, app = "cosmic", terminal, session, name, cwd, model, state, error, live,
--- updated, entries}; `name` is the first prompt's first words, `updated` the time in seconds.
function Herdr.view(v: Herdr.View, time: integer): string
  local name: string? = nil
  for _, m in ipairs(v.messages) do
    local message = Json.object_of(m)
    local content = if message ~= nil and message["role"] == "user" then message["content"] else nil end
    if content is string then
      name = Name.from_prompt(content)
      if name ~= nil then break end
    end
  end
  local out: mut {string: Json.Value} = { v = 1, app = "cosmic", terminal = v.terminal, cwd = v.cwd, state = v.state,
    updated = time }
  local model, why, live = v.model, v.error, v.live
  if name ~= nil then out["name"] = name end
  if model ~= nil then out["model"] = model end
  if why ~= nil then out["error"] = why end
  if live ~= nil then out["live"] = live end
  local session = v.session
  if session ~= nil then out["session"] = session end
  -- The mod reads the file whole and at most 1 MiB of it (readTextFile): past MOST_BYTES the oldest entries go,
  -- half of them at a time, and `dropped` says how many.
  local entries = Herdr.entries(v.messages)
  local dropped = 0
  while true do
    local kept: mut {Json.Value} = {}
    for i, entry in ipairs(entries) do
      if i > dropped then kept[#kept + 1] = entry end
    end
    out["entries"] = Json.array(kept)
    out["dropped"] = dropped
    local text, _ = Json.encode(out)
    if text ~= nil and (#text <= Herdr.MOST_BYTES or #kept == 0) then return text end
    if text == nil then return "{}" end
    dropped = dropped + math.max(1, (#entries - dropped) // 2)
  end
end

local function seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- The reports themselves, written to the terminal by `d.put`: for a chat that runs in the terminal's own process
--- (unheld, or on macOS), or for the process outside a held one. Resume starts `d.program agent chat --session <id>`
--- in `d.cwd`, and is reported only with a token.
function Herdr.direct(d: Herdr.Direct): Herdr.Reporter
  local time = d.time or seconds
  local token = d.token
  return {
    status = function(state: Herdr.State, msg?: string)
      d.put(Herdr.status({ state = state, app = "cosmic", msg = msg }))
    end,
    resume = function(id: integer)
      if token == nil or token == "" then return end
      d.put(Herdr.resume(token, d.pid, time(), { d.program, "agent", "chat", "--session", tostring(id) }, d.cwd))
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

--- What reads the lines of [`Herdr.lines`] for `to`: each call takes the bytes appended since the last, and reports
--- each whole line among them. A line it does not know is dropped; resume takes nothing but a session's number, so
--- the session names no command of its own.
function Herdr.relay(to: Herdr.Reporter): function(data: string)
  local tail = ""
  local states: {string: Herdr.State} = { idle = "idle", working = "working", blocked = "blocked", error = "error",
    clear = "clear" }
  return function(data: string)
    local text = tail .. data
    local last = text:match(".*()\n")
    if last == nil then
      tail = text
      return
    end
    tail = text:sub(last + 1)
    for line in text:sub(1, last - 1):gmatch("[^\n]+") do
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
    end
  end
end

--- A chat in a herdr terminal, or nil outside one (no HC_TERMINAL_ID). It reports through `o.report`, and writes its
--- views to `o.dir`.
function Herdr.open(o: Herdr.Options): Herdr.Here?
  local terminal = o.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then return nil end
  local time = o.time or seconds
  local dir = o.dir
  local path = if dir ~= nil then dir .. "/" .. Herdr.file_name(terminal) else nil end
  local clock = o.clock
  local last: integer? = nil
  local function write(view: Herdr.View)
    local write_to = o.write
    if path == nil or write_to == nil then return end
    local _ = write_to(path, Herdr.view(view, time()))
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
      if before ~= nil and at - before < Herdr.EVERY_NS then return end
      last = at
      write(view)
    end,
  }
end

--- Where a held chat in terminal `terminal` appends its report lines, under `data` (the cosmic data directory): beside
--- sessions.db, which the session may write, and out of the directory the mod watches.
function Herdr.reports_path(data: string, terminal: string): string
  local name = terminal:gsub("[^%w_-]", "_")
  return data .. "/agent/herdr-reports/" .. name .. ".lines"
end

--- Installs `files` (paths under `home`) as cosmic's own: a file is written where it is not there, or where it holds
--- what an earlier install wrote (its digest is in `<home>/mods/cosmic/.installed`); a file the person changed is
--- left. `read` and `write` reach the files; `entry` is the + menu's cosmic entry, added to programs.json where it
--- has none. Returns the paths written and left.
function Herdr.install(home: string, files: {Herdr.File}, entry: {string: Json.Value},
                       read: function(path: string): string?, write: function(path: string, data: string): boolean):
    Herdr.Installed
  local done: Herdr.Installed = { written = {}, left = {} }
  local stamp_path = home .. "/mods/cosmic/.installed"
  local stamp = Json.object_of((Json.decode(read(stamp_path) or "{}"))) or {}
  local stamps: mut {string: Json.Value} = {}
  for k, v in pairs(stamp) do
    stamps[k] = v
  end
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
  if stamped ~= nil then local _ = write(stamp_path, stamped) end
  local programs_path = home .. "/programs.json"
  local programs_text = read(programs_path)
  local programs: {string: Json.Value}? = if programs_text == nil then {} else
    Json.object_of((Json.decode(programs_text))) end
  if programs ~= nil then
    local listed = Json.object_of(programs["programs"])
    if listed == nil or listed["cosmic"] == nil then
      local all: mut {string: Json.Value} = {}
      for k, v in pairs(programs) do
        all[k] = v
      end
      local copy: mut {string: Json.Value} = {}
      for k, v in pairs(listed or {}) do
        copy[k] = v
      end
      copy["cosmic"] = entry
      all["programs"] = copy
      local text, _ = Json.encode(all)
      if text ~= nil and write(programs_path, text) then
        table.insert(done.written, "programs.json")
      end
    end
  end
  return done
end

--- The kit's files: each file the tool carries under `herdr/` (cmd/cosmic/static/herdr), and its path in herdr-app's home.
local KIT <const>: {Herdr.File} = {
  { text = "main.js", path = "mods/cosmic/main.js" },
  { text = "mod.json", path = "mods/cosmic/mod.json" },
  { text = "icon.svg", path = "mods/cosmic/icon.svg" },
  { text = "layout.json", path = "layouts/cosmic.json" },
  { text = "theme.json", path = "themes/cosmic.json" },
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
      text = text:gsub("@PROGRAM@", function(): string return in_json(program) end)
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

return Herdr
