--- What cosmic presents to the herdr kit, all of it: the view of a chat the cosmic mod draws ([`HerdrView.view`]),
--- the words streaming in ([`HerdrView.live`]), the line's functions ([`HerdrView.functions`]), an ask waiting
--- ([`HerdrView.ask`]), the layout's props ([`HerdrView.layout`]), and what `cosmic agent herdr wait` and `attach`
--- print ([`HerdrView.changes`], [`HerdrView.attached`]). doc/guides/herdr-contract.md is its schema, and its
--- doctest builds each of these here and holds it to that schema. Pure: it reads and writes nothing.
--- [`cmd.cosmic.agent.herdr`] writes the views, reports to herdr-core and installs the kit.
---
---     local view = Json.decode_object(HerdrView.view({ terminal = "t7", cwd = "/src", state = "idle",
---       messages = { { role = "user", content = "list the files" } } }, 9))!
---     assert(view["title"] == "List the files" and view["place"] == "src")
--- @public

local Attach = require("cmd.cosmic.agent.attach")
local Entries = require("cmd.cosmic.agent.herdr_entries")
local Json = require("cosmic.json")
local LineKeys = require("cmd.cosmic.agent.line_keys")

local record HerdrView
  --- What [`HerdrView.view`] draws: one chat session as the mod shows it.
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
    --- How the person answered each permission asked, by the tool call's id: {answer, said, at} ([`Entries.entries`]).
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
    --- Whether the chat names itself on /rename (bridge mode): the mod sends the line to it, and names the tab after
    --- the title that comes back, rather than naming the tab alone.
    renames?: boolean
  end

  --- One of the line's functions, as the mod offers it: what to type, what the mod does with it (new: start a chat,
  --- go: show another, stop: interrupt the turn, send: give the line to the chat) and what it does, for a person.
  --- (In the view a new chat's function may carry `argv`, what it starts: /claude.)
  record Function
    call: string
    act: string
    about: string
    --- Whether words follow the call: "must" (Enter on the bare call waits for them), "may", or nil for none
    --- (Enter on a row runs it).
    word?: string
  end

  --- A file a chip shows, and where a view's images no prompt attached become chips ([`HerdrView.view`]).
  type File = Attach.File
  type Pictures = Attach.Pictures

  --- The line's functions, in the order the mod lists them.
  FUNCTIONS: {HerdrView.Function}
  --- The model as people say it.
  model_name: function(model: string): string
  --- The title of a chat with no name yet.
  UNNAMED: string
  --- The most bytes of a view file: the mod reads at most 1 MiB.
  MOST_BYTES: integer
  --- The role of a chat /help starts (`--role herdr-help`), and its first prompt where /help is given none.
  HELP_ROLE: string
  HELP_FIRST: string
end

HerdrView.FUNCTIONS = {
  { call = "/new", act = "new", about = "Start a chat; the rest of the line is its first prompt", word = "may" },
  { call = "/go", act = "go", about = "Show another agent of this space, by its title: /go login", word = "must" },
  { call = "/agents", act = "agents", about = "List the agents of this space" },
  { call = "/spaces", act = "spaces", about = "List the spaces" },
  { call = "/space", act = "space", about = "Show another space, by its name: /space docs", word = "must" },
  { call = "/run", act = "run", about = "Start another agent in a new tab: /run codex", word = "must" },
  { call = "/folder", act = "folder", about = "Start this space's new chats in a folder: /folder ~/src/api", word = "must" },
  { call = "/rename", act = "rename", about = "Name this tab (in a list, its space): /rename fix login", word = "must" },
  { call = "/close", act = "close", about = "Close this tab and end its terminals" },
  { call = "/stop", act = "stop", about = "Stop the turn (Esc does too)" },
  { call = "/shell", act = "shell", about = "Switch to this chat's shell, in its folder, and back (ctrl-`)" },
  { call = "/exit", act = "send", about = "End this chat" },
  { call = "/login", act = "send", about = "Keep an API key for every chat: /login anthropic <key> (or openrouter, anthropic-admin, github)", word = "must" },
  { call = "/default", act = "send", about = "What new chats start with (cmd-n): /default bridge opus high, or clear", word = "may" },
  { call = "/theme", act = "theme", about = "Use another theme: /theme atom-one-dark", word = "must" },
  { call = "/zoom", act = "zoom", about = "Make everything bigger or smaller: /zoom in, out or reset", word = "must" },
  { call = "/settings", act = "settings", about = "Open herdr's Settings window" },
}
HerdrView.HELP_ROLE = "herdr-help"
HerdrView.HELP_FIRST = "How do I use cosmic in herdr? Show me around."
HerdrView.MOST_BYTES = 900 * 1000
HerdrView.UNNAMED = "New chat"

--- `model` as people say it: "Opus 5.5" for claude-opus-5-5, also through OpenRouter (anthropic/claude-haiku-4.5)
--- and in the older order (claude-3-5-sonnet-20241022); a dated id loses its date, a context mark ([1m]) its
--- brackets. A model of another maker is as it is named.
---
---     assert(HerdrView.model_name("claude-opus-5-5") == "Opus 5.5")
---     assert(HerdrView.model_name("anthropic/claude-haiku-4.5") == "Haiku 4.5")
---     assert(HerdrView.model_name("claude-3-5-sonnet-20241022") == "Sonnet 3.5")
---     assert(HerdrView.model_name("claude-opus-5-5[1m]") == "Opus 5.5 1M")
---     assert(HerdrView.model_name("gpt-5") == "gpt-5")
function HerdrView.model_name(model: string): string
  local id = model:gsub("^anthropic/", "")
  local mark = id:match("%[([^%]]+)%]$")
  id = id:gsub("%[[^%]]*%]$", "")
  local rest = id:match("^claude%-(.+)$")
  if rest == nil then return model end
  local family: string? = nil
  local version: mut {string} = {}
  for word in rest:gmatch("[^%-%.]+") do
    if word:match("^%a+$") ~= nil and family == nil then
      family = word:sub(1, 1):upper() .. word:sub(2)
    elseif word:match("^%d%d?$") ~= nil then
      version[#version + 1] = word
    end
  end
  if family == nil then return model end
  local name = family .. (if #version > 0 then " " .. table.concat(version, ".") else "" end)
  if mark ~= nil then name = name .. " " .. mark:upper() end
  return name
end

function HerdrView.base_name(terminal: string): string
  local name = terminal:gsub("[^%w_-]", "_")
  return name
end

--- The view file's name for terminal `terminal`: its address with what a file name must not hold made `_`.
---
---     assert(HerdrView.file_name("vps/t7") == "vps_t7.json")
function HerdrView.file_name(terminal: string): string
  local name = HerdrView.base_name(terminal)
  return name .. ".json"
end

--- The answers to an ask, as functions ([`HerdrView.view`] lists them while one waits).
local ASK_FUNCTIONS <const>: {HerdrView.Function} = {
  { call = "/allow", act = "send", about = "Allow the ask (or ask N)", word = "may" },
  { call = "/always", act = "send", about = "Allow it, and keep the rule Claude Code suggests" },
  { call = "/deny", act = "send", about = "Deny it; words after say why", word = "may" },
  { call = "/answer", act = "send", about = "Answer a question: the ask's number, then an option", word = "must" },
}

--- Function `f` as the mod takes it.
local function function_json(f: HerdrView.Function): Json.Value
  local out: mut {string: Json.Value} = { call = f.call, act = f.act, about = f.about }
  local word = f.word
  if word ~= nil then out["word"] = word end
  return out
end

--- The line's functions as the mod takes them: [`HerdrView.FUNCTIONS`], and /claude, which starts bridge mode with
--- `program`, and the answers to an ask where `asking`; /rename is the chat's own (act send) where it `renames`.
function HerdrView.functions(program: string, asking?: boolean, renames?: boolean): Json.Value
  local out: mut {Json.Value} = {}
  for _, f in ipairs(HerdrView.FUNCTIONS) do
    if f.call == "/rename" and renames == true then
      out[#out + 1] = { call = f.call, act = "send", about = "Name this chat: /rename fix login", word = "must" }
    else
      out[#out + 1] = function_json(f)
    end
  end
  out[#out + 1] = { call = "/help", act = "help",
    about = "Ask a new chat about cosmic and herdr; the rest of the line is your question", word = "may",
    argv = Json.array({ program, "agent", "chat", "--new", "--role", HerdrView.HELP_ROLE }), first = HerdrView.HELP_FIRST }
  out[#out + 1] = { call = "/claude", act = "new",
    about = "Start a Claude Code chat (bridge mode); the rest of the line is its first prompt", word = "may",
    argv = Json.array({ program, "agent", "bridge" }) }
  -- While an ask waits, its answers are functions too, so "/" lists them and a picked row never runs another.
  if asking == true then
    for _, f in ipairs(ASK_FUNCTIONS) do
      out[#out + 1] = function_json(f)
    end
  end
  return Json.array(out)
end

--- The view of `v` as JSON, all the mod needs to draw it: {v = 2, terminal, session, title, place, model, effort,
--- state, error, note, ask, context = {target, share, label}, functions, perf, updated, about, entries, earlier}
--- (`about`: the first line of the person's last prompt, which the lists show under the title; the words
--- streaming in go to the live file instead: [`HerdrView.live`]); `title` is `v.title`, else the first prompt's first
--- words (else "New chat": one number names a chat, its place in /go), `place` the last name of `cwd`, `share` the context's share of its target
--- (0.25), `label` that in words ("context 25% of 250k"), `updated` the time in seconds and `earlier` whether older
--- entries are left out. `perf` ([`Herdr.open`]) goes in as given. `pictures` makes chips of the images no prompt
--- attached (a picture in the conversation, an image file a reply or a run names); none show without it. The functions are [`HerdrView.FUNCTIONS`] and /claude.
function HerdrView.view(v: HerdrView.View, time: integer, perf?: {string: Json.Value}, pictures?: Attach.Pictures): string
  local name = v.title or Entries.named(v.messages)
  local session = v.session
  -- A name starts with a capital, as the namer's lower case ones would not.
  local title = if name ~= nil then (name:gsub("^%l", string.upper)) else HerdrView.UNNAMED end
  local out: mut {string: Json.Value} = { v = 2, terminal = v.terminal, title = title,
    place = v.cwd:match("([^/]+)/*$") or v.cwd, state = v.state, updated = time,
    functions = HerdrView.functions(v.program or "cosmic", v.ask ~= nil, v.renames) }
  if perf ~= nil then out["perf"] = perf end
  out["agent"] = v.agent or "cosmic"
  local model, effort, why = v.model, v.effort, v.error
  if model ~= nil then
    out["model"] = model
    out["model_name"] = HerdrView.model_name(model)
  end
  if effort ~= nil and effort ~= "" then out["effort"] = effort end
  if why ~= nil then
    local said, detail = Entries.error_sentence(why)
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
  local entries, earlier = Entries.entries(v.messages, v.ats, v.asked, v.dropped,
    v.state ~= "working" and v.state ~= "blocked", pictures)
  -- What the session is about, for the lists: the person's last prompt, its first line.
  for i = #entries, 1, -1 do
    local entry = Json.object_of(entries[i]) or {}
    if entry["kind"] == "you" and entry["asked"] == nil then
      for _, part in ipairs(Json.array_of(entry["parts"]) or {}) do
        local text = Json.string_of((Json.object_of(part) or {})["text"])
        local line = if text ~= nil then Entries.first_line(text) else nil end
        if line ~= nil and out["about"] == nil then
          -- Without terminal controls an older chat may hold (a stray Esc before a paste).
          local clean = line:gsub("\27%[[%d;?]*[%a~]", ""):gsub("[%z\1-\31\127]", "")
          out["about"] = Entries.cut(clean, 200)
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
    if text ~= nil and (#text <= HerdrView.MOST_BYTES or #kept == 0) then return text end
    if text == nil then return "{}" end
    dropped = dropped + math.max(1, (#entries - dropped) // 2)
  end
end

--- The words streaming in, as the live file beside the view holds them: {v = 1, seq, at_ms, parts, holding}. `parts`
--- are [`Entries.parts`] of `text` (cut at MOST_TEXT) but a code block not yet closed, which is held back until it is
--- whole: `holding` counts its lines so far (0: none). An empty `text` is an empty live file: nothing streams.
---
---     local live = Json.object_of((Json.decode(HerdrView.live("Here:\n```lua\nlocal x", 1, 9)))) or {}
---     assert(#(Json.array_of(live["parts"]) or {}) == 1 and live["holding"] == 1)
function HerdrView.live(text: string, seq: integer, at_ms: integer): string
  local parts: mut {Json.Value} = {}
  local holding = 0
  for _, part in ipairs(Entries.parts(Entries.cut(text, Entries.MOST_TEXT))) do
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
function HerdrView.live_name(terminal: string): string
  return HerdrView.base_name(terminal) .. ".live.json"
end

--- What `cosmic agent herdr wait` prints, for a mod on another machine that cannot watch the folder: {dir, now,
--- changed}, `changed` the names of `files` (name -> modified at, in ms) modified at or after `since` (all where
--- nil), sorted; `now` is the `since` of the next wait. At, not after: a write in the same millisecond as the last
--- look is read again, never missed.
---
---     local out = HerdrView.changes("/d", { ["t3.json"] = 20, ["t4.json"] = 5 }, 30, 10)
---     assert(Json.string_of(Json.array_of(out["changed"])[1]) == "t3.json" and out["now"] == 30)
function HerdrView.changes(dir: string, files: {string: integer}, now: integer, since?: integer): {string: Json.Value}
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

--- `text` as it goes between a JSON string's quotes.
local function in_json(text: string): string
  return Json.quote(text):sub(2, -2)
end

--- The kit's layout `text` (its layout.json) with the cosmic mod's props filled in: `dir` the folder of the views,
--- `perf` the folder beside it the mod writes what it measures to (the views' folder, "-perf", beside the chats' perf
--- lines), `argv` starting new chats with `program`, `functions` the line's before any chat says, and `line_keys` the
--- keys that edit the line ([`LineKeys.KEYS`]).
---
---     local text = HerdrView.layout('{"dir": "@VIEWS@", "perf": "@PERF@"}', "/v", "cosmic")
---     assert(text == '{"dir": "/v", "perf": "/v-perf"}')
function HerdrView.layout(text: string, views: string, program: string): string
  local out = text:gsub("@VIEWS@", function(): string return in_json(views) end)
  out = out:gsub("@PERF@", function(): string return in_json(views .. "-perf") end)
  out = out:gsub("@PROGRAM@", function(): string return in_json(program) end)
  local functions, _ = Json.encode(HerdrView.functions(program))
  out = out:gsub("\"@FUNCTIONS@\"", function(): string return functions or "[]" end)
  local keys: mut {string: Json.Value} = {}
  for key, edit in pairs(LineKeys.KEYS) do
    keys[key] = edit
  end
  local line_keys, _ = Json.encode(keys)
  out = out:gsub("\"@LINE_KEYS@\"", function(): string return line_keys or "{}" end)
  return out
end

--- What the view shows of an ask waiting (bridge mode: Claude Code asks to use `tool` with `input`, ask number `n`):
--- {n, tool, summary, code = {lang, text}, choices = {{label, call}}, waiting, typing}. `always` offers /always (Claude
--- Code suggested rules to keep); `waiting` counts the asks that wait. A question's choices are its options.
---
---     local ask = Json.object_of(HerdrView.ask("Bash", { command = "ls", description = "List" }, 1, false, 1))!
---     assert(ask["summary"] == "List" and #Json.array_of(ask["choices"])! == 2)
function HerdrView.ask(tool: string, input: {string: Json.Value}, n: integer, always: boolean, waiting: integer): Json.Value
  local summary, lang, code = Entries.tool(tool, input)
  local number = tostring(n)
  local choices: mut {Json.Value} = {}
  local question, labels = Entries.question(input)
  if tool == "AskUserQuestion" and question ~= nil then
    summary = question
    for i, label in ipairs(labels) do
      choices[#choices + 1] = { label = label, call = "/answer " .. number .. " " .. tostring(i) }
    end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. number }
  else
    choices[#choices + 1] = { label = "Allow", call = "/allow " .. number }
    if always then choices[#choices + 1] = { label = "Always", call = "/always " .. number } end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. number }
  end
  local view: {string: Json.Value} = { n = n, tool = tool, summary = summary, code = { lang = lang, text = code },
    choices = Json.array(choices), waiting = waiting,
    typing = if tool == "AskUserQuestion" then "Or type an answer" else "Or type what to do instead" end }
  return view
end

--- What `cosmic agent herdr attach` prints for the `copies` [`Attach.stage`] made, `read` reading each: {paths, files},
--- `paths` the copies (the prompt's `[attach]` lines) and `files` each as the line's chip takes it, {path, kind =
--- "image", width, height, asset} where it is an image, else {path}.
--- What `cosmic agent herdr folder PATH` prints (doc/guides/herdr-contract.md, `folder`): `path` as an absolute
--- folder, ~ being `home` and a relative path under it, where `is_dir` finds one; else why not.
function HerdrView.folder(path: string, home: string, is_dir: function(path: string): boolean): {string: Json.Value}
  local p = path:gsub("^%s+", ""):gsub("%s+$", "")
  if p == "" then return { error = "name a folder" } end
  if p == "~" then
    p = home
  elseif p:sub(1, 2) == "~/" then
    p = home .. p:sub(2)
  elseif p:sub(1, 1) ~= "/" then
    p = home .. "/" .. p
  end
  p = p:gsub("/+", "/")
  if #p > 1 then p = p:gsub("/$", "") end
  if not is_dir(p) then return { error = "no folder " .. path } end
  return { folder = p }
end

--- The label herdr-core keeps on the shell of the chat in terminal `chat`: `cosmic.shell=<chat>`.
function HerdrView.shell_label(chat: string): string
  return "cosmic.shell=" .. chat
end

--- The address of the first live terminal `listed` (what `hc ls --json` prints) shows; nil where none.
function HerdrView.live_address(listed: string): string?
  local got = Json.object_of((Json.decode(listed))) or {}
  for _, t in ipairs(Json.array_of(got["terminals"]) or {}) do
    local one = Json.object_of(t) or {}
    local address = Json.string_of(one["address"])
    if one["state"] == "live" and address ~= nil then return address end
  end
  return nil
end

--- What `cosmic agent herdr shell CHAT` prints (doc/guides/herdr-contract.md, `shell`): the address of the chat's
--- shell and whether it was started now, or why there is none.
function HerdrView.shell(address: string?, started: boolean, why?: string): {string: Json.Value}
  if address == nil then return { error = why or "no shell" } end
  return { shell = address, started = started }
end

-- The kind of text file each ending is, and the language the mod's code view knows it by.
local DOC_LANGS <const>: {string: string} = { lua = "lua", tl = "lua", js = "javascript", mjs = "javascript",
  ts = "typescript", py = "python", go = "go", rs = "rust", c = "c", h = "c", zig = "zig", json = "json",
  yaml = "yaml", yml = "yaml", toml = "toml", sh = "bash", css = "css", html = "html", sql = "sql" }

--- What `cosmic agent herdr doc PATH` prints (doc/guides/herdr-contract.md, `doc`): the text file at `path`, its
--- `text` (nil and `why` where it could not be read), changed at `mtime` (ms), as the reader opens it: {path, name,
--- kind = "markdown" (drawn as Markdown), "code" (with `lang`, highlighted) or "text", text, lines, mtime}; else
--- {path, error}.
---
---     local d = HerdrView.doc("/a/plan.md", "# Plan\nship it\n", "", 7)
---     assert(d["kind"] == "markdown" and d["lines"] == 2 and d["name"] == "plan.md")
function HerdrView.doc(path: string, text: string?, why: string, mtime: integer): {string: Json.Value}
  if text == nil then return { path = path, error = why } end
  if #text > Attach.DOC_MOST then return { path = path, error = "it is more than 1 MB" } end
  if text:find("\0", 1, true) ~= nil or utf8.len(text) == nil then
    return { path = path, error = "it is not text" }
  end
  local ending = (path:match("%.(%w+)$") or ""):lower()
  local lines = 0
  for _ in text:gmatch("\n") do
    lines = lines + 1
  end
  if text ~= "" and text:sub(-1) ~= "\n" then lines = lines + 1 end
  local out: mut {string: Json.Value} = { path = path, name = path:match("([^/]+)/*$") or path, text = text,
    lines = lines, mtime = mtime, kind = "text" }
  if ending == "md" or ending == "markdown" then
    out["kind"] = "markdown"
  else
    local lang = DOC_LANGS[ending]
    if lang ~= nil then out["kind"], out["lang"] = "code", lang end
  end
  return out
end

function HerdrView.attached(copies: {string}, read: Attach.Read): {string: Json.Value}
  local files: mut {Json.Value} = {}
  for _, copy in ipairs(copies) do
    local head, _ = read(copy, 256 * 1024)
    local w, h = Attach.dimensions(head or "")
    local one: mut {string: Json.Value} = { path = copy }
    local asset = Attach.asset(copy)
    if w ~= nil and h ~= nil then
      one["kind"], one["width"], one["height"] = "image", w, h
      if asset ~= nil then one["asset"] = asset end
    end
    files[#files + 1] = one
  end
  return { paths = Json.array(copies), files = Json.array(files) }
end

return HerdrView
