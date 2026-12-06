--- What cosmic presents to the herdr kit, all of it: the view of a chat the cosmic mod draws ([`HerdrView.view`]),
--- the words streaming in ([`HerdrView.live`]), the line's functions ([`HerdrView.functions`]), an ask waiting
--- (an agent kind's `ask`, [`HerdrView.Kind`]), the layout's props ([`HerdrView.layout`]), and what `cosmic agent herdr wait` and `attach`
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
local Kinds = require("cmd.cosmic.agent.herdr_kinds")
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
    --- How many of `messages`, from the first, are in pages already ([`HerdrView.next_page`]): the view draws the rest.
    sealed?: integer
    --- Those pages, oldest first, as the view lists them: {file, entries, bytes}.
    pages?: {Json.Value}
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
    --- What waits for the person (bridge mode: a permission Claude Code asks for), as the kind's `ask` makes it
    --- ([`HerdrView.Kind`]); the mod sends a choice's call.
    ask?: Json.Value
    --- The tool, the first word of the command lines the line's functions start; "cosmic" where nil.
    program?: string
    --- The kind of agent that answers ([`HerdrView.COSMIC`] where nil).
    kind?: HerdrView.Kind
  end

  --- A page of a chat ([`HerdrView.next_page`]): the last message it holds (an index into the view's messages),
  --- the page file's JSON, and how many entries it holds.
  record Page
    last: integer
    text: string
    entries: integer
  end

  --- One of the line's functions, as the mod offers it: what to type, what the mod does with it (new: start a chat,
  --- go: show another, stop: interrupt the turn, send: give the line to the chat) and what it does, for a person.
  --- (In the view a new chat's function carries `argv`, what it starts, and `reuse` where the chat on screen is empty
  --- and of the kind it starts, so it takes the prompt itself.)
  record Function
    call: string
    act: string
    about: string
    --- Whether words follow the call: "must" (Enter on the bare call waits for them), "may", or nil for none
    --- (Enter on a row runs it).
    word?: string
  end

  --- What [`HerdrView.functions`] needs of the chat on screen.
  record Shown
    model?: string
    effort?: string
    --- Whether an ask waits.
    asking?: boolean
    --- Whether the chat has nothing to show yet.
    empty?: boolean
  end

  --- A file a chip shows, and where a view's images no prompt attached become chips ([`HerdrView.view`]).
  type File = Attach.File
  type Pictures = Attach.Pictures

  --- One kind of agent: who answers, how its tool calls show, how it asks ([`cmd.cosmic.agent.herdr_kinds`]).
  type Kind = Kinds.Kind
  --- Cosmic's own chat, and Claude Code in bridge mode.
  COSMIC: Kind
  BRIDGE: Kind
  --- The line's functions, in the order the mod lists them.
  FUNCTIONS: {HerdrView.Function}
  --- The model as people say it.
  model_name: function(model: string): string
  --- The app name every chat cosmic writes a view of reports to herdr (OSC 7501), whatever agent answers in it: the
  --- mod knows its chats by it (the layout's `app`).
  APP: string
  --- The title of a chat with no name yet.
  UNNAMED: string
  --- The word the view's `doing` says while a turn waits on the model.
  THINKING: string
  --- The most bytes of a view file: the mod reads at most 1 MiB.
  MOST_BYTES: integer
  --- The bytes of whole turns that go to a page together ([`HerdrView.next_page`]): the view keeps less than this
  --- of the turns before the last one.
  PAGE_BYTES: integer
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
HerdrView.APP = "cosmic"
HerdrView.COSMIC = Kinds.COSMIC
HerdrView.BRIDGE = Kinds.BRIDGE
HerdrView.HELP_ROLE = "herdr-help"
HerdrView.HELP_FIRST = "How do I use cosmic in herdr? Show me around."
HerdrView.MOST_BYTES = 900 * 1000
HerdrView.PAGE_BYTES = 128 * 1000
HerdrView.UNNAMED = "New chat"
HerdrView.THINKING = "Thinking"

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

--- Function `f` as the mod takes it.
local function function_json(f: HerdrView.Function): Json.Value
  local out: mut {string: Json.Value} = { call = f.call, act = f.act, about = f.about }
  local word = f.word
  if word ~= nil then out["word"] = word end
  return out
end

--- The line's functions as the mod takes them: [`HerdrView.FUNCTIONS`], /help and /claude, starting chats with
--- `program`. Without `kind` (the layout's, before any chat says) /new starts what the layout says. In a chat's view
--- (`kind`), /new starts a chat like it (its kind, `model` and `effort`), /help keeps the model where the kind's
--- models are cosmic's, /rename is the chat's own where the kind `renames`, the kind's answers follow where an ask
--- waits (`asking`), and a function that starts the chat's own kind is `reuse` where the chat is `empty`.
---
---     local fs = Json.array_of(HerdrView.functions("cosmic", HerdrView.BRIDGE, { model = "opus", empty = true }))!
---     local new = Json.object_of(fs[1])!
---     assert(Json.array_of(new["argv"])![5] == "bridge" and new["reuse"] == true)
function HerdrView.functions(program: string, kind?: HerdrView.Kind, o?: HerdrView.Shown): Json.Value
  local shown: HerdrView.Shown = o or {}
  local out: mut {Json.Value} = {}
  local model_flags: mut {string} = {}
  if shown.model ~= nil and shown.model ~= "" then
    model_flags[#model_flags + 1] = "--model"
    model_flags[#model_flags + 1] = shown.model
    if shown.effort ~= nil and shown.effort ~= "" then
      model_flags[#model_flags + 1] = "--effort"
      model_flags[#model_flags + 1] = shown.effort
    end
  end
  local function argv(head: {string}, tail?: {string}): Json.Value
    local line: mut {Json.Value} = { program }
    for _, w in ipairs(head) do
      line[#line + 1] = w
    end
    for _, w in ipairs(tail or {}) do
      line[#line + 1] = w
    end
    return Json.array(line)
  end
  local function starts(f: mut {string: Json.Value}, k: HerdrView.Kind): {string: Json.Value}
    if kind ~= nil and shown.empty == true and k == kind then f["reuse"] = true end
    return f
  end
  for _, f in ipairs(HerdrView.FUNCTIONS) do
    if f.call == "/rename" and kind ~= nil and kind.renames then
      out[#out + 1] = { call = f.call, act = "send", about = "Name this chat: /rename fix login", word = "must" }
    elseif f.call == "/new" and kind ~= nil then
      local one: mut {string: Json.Value} = { call = f.call, act = f.act, about = f.about,
        argv = argv({ "agent", "new", "--kind", kind.name }, model_flags) }
      local word = f.word
      if word ~= nil then one["word"] = word end
      out[#out + 1] = starts(one, kind)
    else
      out[#out + 1] = function_json(f)
    end
  end
  out[#out + 1] = { call = "/help", act = "help",
    about = "Ask a new chat about cosmic and herdr; the rest of the line is your question", word = "may",
    argv = argv({ "agent", "chat", "--new", "--role", HerdrView.HELP_ROLE },
      if kind ~= nil and kind.cosmic_models then model_flags else nil end), first = HerdrView.HELP_FIRST }
  out[#out + 1] = starts({ call = "/claude", act = "new",
    about = "Start a Claude Code chat (bridge mode); the rest of the line is its first prompt", word = "may",
    argv = argv(Kinds.BRIDGE.start) }, Kinds.BRIDGE)
  -- While an ask waits, its answers are functions too, so "/" lists them and a picked row never runs another.
  if shown.asking == true and kind ~= nil then
    for _, f in ipairs(kind.answers) do
      out[#out + 1] = function_json({ call = f.call, act = f.act, about = f.about, word = f.word })
    end
  end
  return Json.array(out)
end

-- `list` from its `first` item on.
local function from<T>(list: {T}, first: integer): {T}
  if first <= 1 then return list end
  local out: mut {T} = {}
  for i, item in ipairs(list) do
    if i >= first then out[#out + 1] = item end
  end
  return out
end

-- Whether message `i` of `messages` starts a turn: the person's prompt, not a tool's result, nor a prompt sent
-- while a turn ran (it follows a tool result).
local function starts_turn(messages: {Json.Value}, i: integer): boolean
  local message = Json.object_of(messages[i]) or {}
  if message["role"] ~= "user" then return false end
  local before = if i > 1 then Json.object_of(messages[i - 1]) else nil end
  if before ~= nil and before["role"] == "user" then return false end
  for _, block in ipairs(Json.array_of(message["content"]) or {}) do
    if (Json.object_of(block) or {})["type"] == "tool_result" then return false end
  end
  return true
end

-- `entries` as JSON in `out` under "entries", the oldest dropped half at a time while it passes MOST_BYTES (the
-- mod reads at most 1 MiB), and whether any were: each text is cut at MOST_TEXT, so the newest entries fit.
local function fitted(out: mut {string: Json.Value}, entries: {Json.Value}): string, boolean
  local dropped = 0
  while true do
    local kept: mut {Json.Value} = {}
    for i, entry in ipairs(entries) do
      if i > dropped then kept[#kept + 1] = entry end
    end
    out["entries"] = Json.array(kept)
    local text, _ = Json.encode(out)
    if text == nil then return "{}", false end
    if #text <= HerdrView.MOST_BYTES or #kept == 0 then return text, dropped > 0 end
    dropped = dropped + math.max(1, (#entries - dropped) // 2)
  end
end

--- The page file's name for page `n` (from 1) of terminal `terminal`'s chat, beside its view: `<name>.p<n>.json`.
---
---     assert(HerdrView.page_name("vps/t7", 2) == "vps_t7.p2.json")
function HerdrView.page_name(terminal: string, n: integer): string
  return HerdrView.base_name(terminal) .. ".p" .. tostring(n) .. ".json"
end

--- The next page of `v`'s chat after its first `sealed` messages, where its whole turns before the last come to
--- PAGE_BYTES, as a [`HerdrView.Page`]: its JSON is {v = 1, entries, earlier}, `earlier` whether entries older
--- than its own are left out. Nil where they do not
--- come to that yet. A page ends where a turn does, so a run, its result and its reply are never split, and its
--- entries keep the ids they had in the view. Written once, a page never changes.
---
---     local m: {Json.Value} = {}
---     for i = 1, 3 do
---       m[#m + 1] = { role = "user", content = "turn " .. tostring(i) }
---       m[#m + 1] = { role = "assistant", content = { { type = "text", text = string.rep("x", 70000) } } }
---     end
---     local page = HerdrView.next_page({ terminal = "t1", cwd = "/", state = "idle", messages = m }, 0)
---     assert(page ~= nil and page.last == 4 and page.entries == 4)
---     assert(HerdrView.next_page({ terminal = "t1", cwd = "/", state = "idle", messages = m }, 4) == nil)
function HerdrView.next_page(v: HerdrView.View, sealed: integer, pictures?: Attach.Pictures): HerdrView.Page?
  local messages, ats = v.messages, v.ats
  local dropped = v.dropped or 0
  local function entries_of(first: integer, last: integer): {Json.Value}, boolean
    local slice: mut {Json.Value} = {}
    local times: mut {integer} = {}
    for i = first, last do
      local message = messages[i]
      if message ~= nil then
        slice[#slice + 1] = message
        times[#times + 1] = if ats ~= nil then ats[i] or 0 else 0 end
      end
    end
    return Entries.entries(slice, times, v.asked, dropped + first - 1, true, pictures, (v.kind or Kinds.COSMIC).call)
  end
  local start, total = sealed + 1, 0
  for i = sealed + 2, #messages do
    if starts_turn(messages, i) then
      local turn = entries_of(start, i - 1)
      local text, _ = Json.encode(Json.array(turn))
      total = total + #(text or "")
      start = i
      if total >= HerdrView.PAGE_BYTES then
        local entries = entries_of(sealed + 1, i - 1)
        local out: mut {string: Json.Value} = { v = 1 }
        out["earlier"] = false
        local page, cut = fitted(out, entries)
        if cut or (sealed == 0 and dropped > 0) then
          out["earlier"] = true
          page = fitted(out, entries)
        end
        return { last = i - 1, text = page, entries = #(Json.array_of(out["entries"]) or {}) }
      end
    end
  end
  return nil
end

--- The view of `v` as JSON, all the mod needs to draw it: {v = 2, terminal, session, title, place, model, effort,
--- state, error, note, ask, context = {target, share, label}, functions, perf, updated, done, about, entries, earlier,
--- empty} (`done`: when the last turn ended, from `ats`, absent while one runs; `about`: the first line of the person's last prompt, which the lists show under the title; the words
--- streaming in go to the live file instead: [`HerdrView.live`]); `title` is `v.title`, else the first prompt's first
--- words (else "New chat": one number names a chat, its place in /go), `place` the last name of `cwd`, `share` the context's share of its target
--- (0.25), `label` that in words ("context 25% of 250k"), `updated` the time in seconds and `earlier` whether older
--- entries are left out. Where `v.sealed` messages are in pages, the view draws the rest and lists `v.pages`
--- (`pages`), and `earlier` says only whether entries between those and its own are left out. `perf` ([`Herdr.open`]) goes in as given. `pictures` makes chips of the images no prompt
--- attached (a picture in the conversation, an image file a reply or a run names); none show without it. The functions are [`HerdrView.functions`] for the chat's kind; `empty` is true where it
--- has nothing to show yet.
function HerdrView.view(v: HerdrView.View, time: integer, perf?: {string: Json.Value}, pictures?: Attach.Pictures): string
  local name = v.title or Entries.named(v.messages)
  local session = v.session
  -- A name starts with a capital, as the namer's lower case ones would not.
  local title = if name ~= nil then (name:gsub("^%l", string.upper)) else HerdrView.UNNAMED end
  local kind = v.kind or Kinds.COSMIC
  local out: mut {string: Json.Value} = { v = 2, terminal = v.terminal, title = title,
    place = v.cwd:match("([^/]+)/*$") or v.cwd, state = v.state, updated = time }
  if perf ~= nil then out["perf"] = perf end
  out["agent"] = kind.agent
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
  -- Messages in pages are theirs; the view draws the rest, their entries keeping their ids.
  local sealed = math.max(0, math.min(v.sealed or 0, #v.messages))
  local pages = v.pages or {}
  local entries, earlier = Entries.entries(from(v.messages, sealed + 1), from(v.ats or {}, sealed + 1), v.asked,
    (v.dropped or 0) + sealed, v.state ~= "working" and v.state ~= "blocked", pictures, kind.call)
  if #pages > 0 then
    out["pages"] = Json.array(pages)
    earlier = #v.messages - sealed > Entries.MOST_MESSAGES
  end
  -- Waiting on the model, nothing else moves: the last message (not a waiting prompt) is the person's or a tool's,
  -- and no runs at the end breathe "Running actions" already.
  local last_entry = Json.object_of(entries[#entries]) or {}
  if v.state == "working" and ask == nil and last_entry["running"] ~= true then
    local ats = v.ats or {}
    for i = #v.messages, 1, -1 do
      local message = Json.object_of(v.messages[i]) or {}
      if message["waiting"] ~= true then
        if message["role"] == "user" then
          local at = ats[i] or 0
          out["doing"] = { word = HerdrView.THINKING, at = if at > 0 then at else time end }
        end
        break
      end
    end
  end
  -- Empty: nothing to show yet (no entries, no turn, nothing failed or waiting); a new chat's function then reuses it.
  local empty = #entries == 0 and #pages == 0 and v.state == "idle" and why == nil and note == nil and ask == nil
  if empty then out["empty"] = true end
  out["functions"] = HerdrView.functions(v.program or "cosmic", kind,
    { model = model, effort = effort, asking = ask ~= nil, empty = empty })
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
  -- When the last turn ended, for the lists' time: its last message's, once no turn runs.
  if v.state ~= "working" and v.state ~= "blocked" then
    local last = 0
    for _, at in ipairs(v.ats or {}) do
      if at > 0 then last = at end
    end
    if last > 0 then out["done"] = last end
  end
  -- The mod reads the file whole and at most 1 MiB of it (readTextFile): past MOST_BYTES the oldest entries go.
  out["earlier"] = earlier
  local text, cut = fitted(out, entries)
  if cut and not earlier then
    out["earlier"] = true
    text = fitted(out, entries)
  end
  return text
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
--- lines), `app` the app name its chats report ([`HerdrView.APP`]), `argv` starting new chats with `program`, `functions` the line's before any chat says, and `line_keys` the
--- keys that edit the line ([`LineKeys.KEYS`]).
---
---     local text = HerdrView.layout('{"dir": "@VIEWS@", "perf": "@PERF@"}', "/v", "cosmic")
---     assert(text == '{"dir": "/v", "perf": "/v-perf"}')
function HerdrView.layout(text: string, views: string, program: string): string
  local out = text:gsub("@VIEWS@", function(): string return in_json(views) end)
  out = out:gsub("@PERF@", function(): string return in_json(views .. "-perf") end)
  out = out:gsub("@PROGRAM@", function(): string return in_json(program) end)
  out = out:gsub("@APP@", function(): string return in_json(HerdrView.APP) end)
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
  local shown = Attach.TEXT_ENDINGS[ending] or "text"
  if shown == "markdown" or shown == "text" then
    out["kind"] = shown
  else
    out["kind"], out["lang"] = "code", shown
  end
  return out
end

--- `lines`, where given, are what the prompt's `[attach]` lines name in place of the copies: the copies made on the
--- chat's machine, where it is another ([`HerdrView.input`]); the chips stay this machine's copies, which it draws.
function HerdrView.attached(copies: {string}, read: Attach.Read, lines?: {string}): {string: Json.Value}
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
  return { paths = Json.array(lines or copies), files = Json.array(files) }
end

--- What `cosmic agent herdr fetch --on MACHINE PATH` prints: where herdr finds a copy here of the image at `path` on
--- that machine (`copy`, read with `read`), as a chip of a chat there draws it: {path, asset, width, height}; else
--- {path, error}.
---
---     local got = HerdrView.fetched("/w/a.png", nil, function(_p: string, _m: integer): string?, string return nil, "" end, "gone")
---     assert(got["error"] == "gone" and got["path"] == "/w/a.png")
function HerdrView.fetched(path: string, copy: string?, read: Attach.Read, why?: string): {string: Json.Value}
  if copy == nil then return { path = path, error = why or "no copy" } end
  local head, _ = read(copy, 256 * 1024)
  local w, h = Attach.dimensions(head or "")
  local asset = Attach.asset(copy)
  if w == nil or h == nil or asset == nil then
    return { path = path, error = "not an image cosmic can show" }
  end
  return { path = path, asset = asset, width = w, height = h }
end

--- What a chat reads of a prompt the mod types (doc/guides/herdr-contract.md, "what the mod types"): {attach = the
--- paths of its `[attach /path]` lines, comments = its comment lines in order, text = the rest, the person's own
--- words}. A comment is {kind = "point", path, x, y, text} (`[point /path x y] words`, on an image), {kind = "note",
--- path, start, stop, quote?, text} (`[note /path start stop "words"] words`, on a text file's bytes) or {kind = "quote", who,
--- quote, text} (`[quote reply|prompt "words"] words`, on the chat's own words).
---
---     local got = HerdrView.input("[attach /a.png]\n[point /a.png 3 4] here\nfix it")
---     assert(got["text"] == "fix it" and #Json.array_of(got["comments"])! == 1)
function HerdrView.input(line: string): {string: Json.Value}
  local paths, after = Attach.split(line)
  local points, rest = Attach.split_points(after)
  local attach: mut {Json.Value} = {}
  for _, path in ipairs(paths) do
    attach[#attach + 1] = path
  end
  local comments: mut {Json.Value} = {}
  for _, pt in ipairs(points) do
    if pt.kind == "chat" then
      comments[#comments + 1] = { kind = "quote", who = pt.who or "", quote = pt.quote or "", text = pt.text }
    elseif pt.kind == "text" then
      local note: mut {string: Json.Value} = { kind = "note", path = pt.path, start = pt.start or 0, stop = pt.stop or 0,
        text = pt.text }
      if pt.quote ~= nil then note["quote"] = pt.quote end
      comments[#comments + 1] = note
    else
      comments[#comments + 1] = { kind = "point", path = pt.path, x = pt.x, y = pt.y, text = pt.text }
    end
  end
  return { attach = Json.array(attach), comments = Json.array(comments), text = rest }
end

return HerdrView
