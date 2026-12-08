--- What the cosmic bridge writes for any frontend, all of it: the view of a chat ([`ChatView.view`]), the words
--- streaming in ([`ChatView.live`]), a long chat's pages ([`ChatView.next_page`]), the chat's own functions
--- ([`ChatView.functions`]), an ask waiting (an agent kind's `ask`, [`ChatView.Kind`]), and what the chat reads of a
--- prompt a frontend types ([`ChatView.input`]). [`cmd.cosmic.agent.chat_schema`] is its schema, and doc/guides/internal/chat-protocol.md's doctest builds each
--- of these here and holds it to that schema. It names no frontend: the herdr kit's own parts are
--- [`cmd.cosmic.agent.herdr_view`]'s. Pure: it reads and writes nothing.
---
---     local view = Json.decode_object(ChatView.view({ terminal = "t7", cwd = "/src", state = "idle",
---       messages = { { role = "user", content = "list the files" } } }, 9))!
---     assert(view["title"] == "List the files" and view["place"] == "src")
--- @public

local Attach = require("cmd.cosmic.agent.attach")
local Entries = require("cmd.cosmic.agent.chat_entries")
local ExecAgents = require("cmd.cosmic.agent.exec_agents")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Login = require("cmd.cosmic.agent.login")

local record ChatView
  --- What [`ChatView.view`] draws: one chat session as the mod shows it.
  record View
    --- Where the chat is, as its frontend names it (in herdr, its terminal's address).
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
    --- How many of `messages`, from the first, are in pages already ([`ChatView.next_page`]): the view draws the rest.
    sealed?: integer
    --- Those pages, oldest first, as the view lists them: {file, entries, bytes}.
    pages?: {Json.Value}
    --- The chat's title, where the caller keeps it (its first prompt may have been let go); else the first prompt's.
    title?: string
    --- What the chat does now, one line the namer wrote after its last turn: the lists' line (the view's `about`);
    --- the person's last prompt where nil.
    summary?: string
    --- How the person answered each permission asked, by the tool call's id: {answer, said, at} ([`Entries.entries`]).
    asked?: {string: Json.Value}
    --- The input tokens of the last request, cache reads and writes too: how full the context is.
    context?: integer
    --- The session length to aim for, in tokens (the CONTEXT_TARGET setting).
    target?: integer
    --- A quiet line for the person that is no message or failure ("stopped", "nothing waits for /allow").
    note?: string
    --- The link to the agent where it is not up ([`ChatView.Link`]).
    link?: ChatView.Link
    --- Whether the model writes an action now: its doing says so rather than Thinking.
    writing?: boolean
    --- What waits for the person (bridge mode: a permission Claude Code asks for), as the kind's `ask` makes it
    --- ([`ChatView.Kind`]); the mod sends a choice's call.
    ask?: Json.Value
    --- The tool, the first word of the command lines the line's functions start; "cosmic" where nil.
    program?: string
    --- The kind of agent that answers ([`Kinds.ALL`]; cosmic's own where nil).
    kind?: ChatView.Kind
    --- The keys of the prompts a frontend typed lately, oldest first ([`ChatState.Chat`] `keys`).
    keys?: {string}
    --- The key of each prompt, by its message's number (counting those let go): its entry's `key`.
    places?: {integer: string}
    --- The chat's doc and its comment threads, as DocThreads.view gives them (doc_threads.tl); nil where it has none.
    mut doc?: Json.Value
  end

  --- A chat's link to its agent where it is not up: "reconnecting" (cosmic tries again) or "down" (it waits for
  --- the person), with cosmic's words for it and since when.
  record Link
    state: string
    said: string
    since?: integer
  end

  --- A page of a chat ([`ChatView.next_page`]): the last message it holds (an index into the view's messages),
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
    --- The words that follow the call, in order ([`ChatView.Arg`]): where one it needs is missing, the line asks
    --- for each in turn.
    args?: {Arg}
  end

  --- One word (or the rest of the line) a function takes ([`Kinds.Arg`]); a view's choices may carry more
  --- ([`ChatView.functions`]).
  type Arg = Kinds.Arg
  type Choice = Kinds.Choice

  --- What [`ChatView.functions`] needs of the chat on screen.
  record Shown
    model?: string
    effort?: string
    --- Whether an ask waits, and what it is (the view's `ask`): /answer's choices are its number and options.
    asking?: boolean
    ask?: Json.Value
    --- Whether the chat has nothing to show yet.
    empty?: boolean
    --- The exec agents /tab new offers; PATH's ([`ExecAgents.found`]) where nil.
    agents?: {ExecAgents.Agent}
  end

  --- A file a chip shows, and where a view's images no prompt attached become chips ([`ChatView.view`]).
  type File = Attach.File
  type Pictures = Attach.Pictures

  --- One kind of agent: who answers, how its tool calls show, how it asks ([`cmd.cosmic.agent.chat_kinds`]).
  type Kind = Kinds.Kind
  --- The chat's own functions, in the order a frontend lists them; a frontend adds its own after them.
  FUNCTIONS: {ChatView.Function}
  --- The model as people say it.
  model_name: function(model: string): string
  function_json: function(f: ChatView.Function): Json.Value
  --- The title of a chat with no name yet.
  UNNAMED: string
  --- The word the view's `doing` says while a turn waits on the model.
  THINKING: string
  --- The word the view's `doing` says while the model writes an action (a tool call's input streaming in).
  WRITING: string
  --- The view's note while a stop the person asked for takes effect, and once it has.
  STOPPING: string
  STOPPED: string
  --- The most bytes of a view file: the mod reads at most 1 MiB.
  MOST_BYTES: integer
  --- The bytes of whole turns that go to a page together ([`ChatView.next_page`]): the view keeps less than this
  --- of the turns before the last one.
  PAGE_BYTES: integer
end

-- /login's services, /default's kinds and efforts, as choices.
local function service_choices(): {Kinds.Choice}
  local out: mut {Kinds.Choice} = {}
  for _, one in ipairs(Login.SERVICES) do
    out[#out + 1] = { value = one.name, about = one.label .. ": " .. one.about }
  end
  return out
end
local function kind_choices(): {Kinds.Choice}
  local out: mut {Kinds.Choice} = {}
  for _, k in ipairs(Kinds.OFFERED) do
    out[#out + 1] = { value = k.name, about = k.pick.about }
  end
  out[#out + 1] = { value = "clear", about = "Forget the defaults" }
  return out
end
local function effort_choices(): {Kinds.Choice}
  local out: mut {Kinds.Choice} = {}
  for _, e in ipairs({ "low", "medium", "high", "xhigh", "max" }) do
    out[#out + 1] = { value = e, about = e .. " effort" }
  end
  return out
end

ChatView.FUNCTIONS = {
  { call = "/tab new", act = "new", about = "Start an agent: which one, then its first prompt", word = "must",
    args = { { name = "agent", ask = "Which agent?", required = true, more = true },
      { name = "prompt", ask = "Its first prompt, or Enter for none", rest = true } } },
  { call = "/stop", act = "stop", about = "Stop the turn" },
  { call = "/exit", act = "send", about = "End this chat" },
  { call = "/doc", act = "send", about = "Give this chat a doc to write in and comment on: /doc notes/plan.md (made where missing)", word = "may",
    args = { { name = "path", ask = "Which file? Enter: notes/<title>.md", rest = true } } },
  { call = "/upgrade", act = "send", about = "Start this chat again on the newest cosmic, keeping its conversation (chats do it by themselves between turns)" },
  { call = "/login", act = "send", about = "Keep an API key for every chat: /login anthropic <key> (or openrouter, anthropic-admin, github)", word = "must",
    args = { { name = "service", ask = "Which service?", required = true, choices = service_choices() },
      { name = "key", ask = "Its key or token", required = true, rest = true, secret = true } } },
  { call = "/default", act = "send", about = "What new chats start with: /default " .. table.concat(Kinds.names(), "|") ..
      ", a model, an effort, or clear", word = "may",
    args = { { name = "agent", ask = "Which agent new chats start as? Enter: keep", choices = kind_choices() },
      { name = "model", ask = "Which model? Enter: keep" },
      { name = "effort", ask = "Which effort? Enter: keep", choices = effort_choices() } } },
}
ChatView.MOST_BYTES = 900 * 1000
ChatView.PAGE_BYTES = 128 * 1000
ChatView.UNNAMED = "New chat"
ChatView.THINKING = "Thinking"
ChatView.WRITING = "Writing an action"
ChatView.STOPPING = "Stopping…"
ChatView.STOPPED = "Stopped."

--- `model` as people say it: "Opus 5.5" for claude-opus-5-5, also through OpenRouter (anthropic/claude-haiku-4.5)
--- and in the older order (claude-3-5-sonnet-20241022); a dated id loses its date, a context mark ([1m]) its
--- brackets. A model of another maker is as it is named.
---
---     assert(ChatView.model_name("claude-opus-5-5") == "Opus 5.5")
---     assert(ChatView.model_name("anthropic/claude-haiku-4.5") == "Haiku 4.5")
---     assert(ChatView.model_name("claude-3-5-sonnet-20241022") == "Sonnet 3.5")
---     assert(ChatView.model_name("claude-opus-5-5[1m]") == "Opus 5.5 1M")
---     assert(ChatView.model_name("gpt-5") == "gpt-5")
function ChatView.model_name(model: string): string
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

--- A chat's name as its files are named: what a file name must not hold (outside `[A-Za-z0-9_-]`) made `_`.
function ChatView.base_name(terminal: string): string
  local name = terminal:gsub("[^%w_-]", "_")
  return name
end

--- The view file's name for terminal `terminal`: its address with what a file name must not hold made `_`.
---
---     assert(ChatView.file_name("vps/t7") == "vps_t7.json")
function ChatView.file_name(terminal: string): string
  local name = ChatView.base_name(terminal)
  return name .. ".json"
end

--- Argument `a` as a frontend takes it, as JSON: {name, ask, required?, rest?, more?, choices?}.
local function arg_json(a: ChatView.Arg): mut {string: Json.Value}
  local out: mut {string: Json.Value} = { name = a.name, ask = a.ask }
  if a.required == true then out["required"] = true end
  if a.rest == true then out["rest"] = true end
  if a.more == true then out["more"] = true end
  if a.secret == true then out["secret"] = true end
  local choices = a.choices
  if choices ~= nil then
    local list: mut {Json.Value} = {}
    for _, c in ipairs(choices) do
      list[#list + 1] = { value = c.value, about = c.about }
    end
    out["choices"] = Json.array(list)
  end
  return out
end

--- Function `f` as a frontend takes it, as JSON: {call, act, about, word?, args?}.
function ChatView.function_json(f: ChatView.Function): Json.Value
  local out: mut {string: Json.Value} = { call = f.call, act = f.act, about = f.about }
  local word = f.word
  if word ~= nil then out["word"] = word end
  local args = f.args
  if args ~= nil then
    local list: mut {Json.Value} = {}
    for _, a in ipairs(args) do
      list[#list + 1] = arg_json(a)
    end
    out["args"] = Json.array(list)
  end
  return out
end

--- The chat's own functions as a frontend takes them: [`ChatView.FUNCTIONS`] and /rename, starting chats with
--- `program`. /tab new's first argument chooses the kind, one choice per offered kind ([`Kinds.OFFERED`], by its
--- `pick`) and one per exec agent (`agents`, by its name), each with the `argv` that starts it. Without `kind` (a frontend's list before any chat says) /rename is left to the
--- frontend. In a chat's view (`kind`), the chat's own kind comes first and starts a chat like it (its `model` and
--- `effort`), /rename names the chat, the kind's answers follow where an ask waits (`asking`), and the choice of the
--- chat's own kind is `reuse` where the chat is `empty`. An exec chat's kind is offered by its agents, first.
---
---     local fs = Json.array_of(ChatView.functions("cosmic", Kinds.BRIDGE, { model = "opus", empty = true }))!
---     local new = Json.object_of(fs[1])!
---     local agent = Json.object_of(Json.array_of(new["args"])![1])!
---     local claude = Json.object_of(Json.array_of(agent["choices"])![1])!
---     assert(new["call"] == "/tab new" and claude["value"] == "claude")
---     assert(Json.array_of(claude["argv"])![5] == "bridge" and claude["reuse"] == true)
function ChatView.functions(program: string, kind?: ChatView.Kind, o?: ChatView.Shown): Json.Value
  local shown: ChatView.Shown = o or {}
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
  -- The kinds as /tab new's choices: the chat's own first, a chat like it.
  local function choices(): Json.Value
    local kinds: mut {ChatView.Kind} = {}
    -- `agent new` starts only an offered kind: the exec kind is started by its agents.
    if kind ~= nil and kind ~= Kinds.EXEC then kinds[1] = kind end
    for _, k in ipairs(Kinds.OFFERED) do
      if k ~= kind then kinds[#kinds + 1] = k end
    end
    local list: mut {Json.Value} = {}
    local taken: mut {string: boolean} = {}
    for _, k in ipairs(kinds) do
      taken[k.pick.word] = true
    end
    local agents: mut {Json.Value} = {}
    for _, a in ipairs(shown.agents or ExecAgents.found()) do
      if taken[a.name] == nil then
        taken[a.name] = true
        agents[#agents + 1] = { value = a.name, about = "the exec agent " .. ExecAgents.PREFIX .. a.name,
          argv = Json.array({ program, "agent", "exec", "--agent", a.name }) }
      end
    end
    if kind == Kinds.EXEC then
      for _, one in ipairs(agents) do
        list[#list + 1] = one
      end
    end
    for _, k in ipairs(kinds) do
      local line: mut {Json.Value} = { program, "agent", "new", "--kind", k.name }
      if k == kind then
        for _, w in ipairs(model_flags) do
          line[#line + 1] = w
        end
      end
      local one: mut {string: Json.Value} = { value = k.pick.word, about = k.pick.about, argv = Json.array(line) }
      if kind ~= nil and shown.empty == true and k == kind then one["reuse"] = true end
      list[#list + 1] = one
    end
    if kind ~= Kinds.EXEC then
      for _, one in ipairs(agents) do
        list[#list + 1] = one
      end
    end
    return Json.array(list)
  end
  for _, f in ipairs(ChatView.FUNCTIONS) do
    if f.act == "new" then
      local one: mut {string: Json.Value} = { call = f.call, act = f.act, about = f.about }
      local word = f.word
      if word ~= nil then one["word"] = word end
      local args: mut {Json.Value} = {}
      for i, a in ipairs(f.args or {}) do
        local aj = arg_json(a)
        if i == 1 then aj["choices"] = choices() end
        args[#args + 1] = aj
      end
      one["args"] = Json.array(args)
      out[#out + 1] = one
    else
      out[#out + 1] = ChatView.function_json(f)
    end
    if f.act == "new" and kind ~= nil then
      out[#out + 1] = { call = "/rename", act = "send", about = "Name this chat: /rename fix login", word = "must",
        args = Json.array({ { name = "name", ask = "Its new name", required = true, rest = true } }) }
    end
  end
  -- While an ask waits, its answers are functions too, so "/" lists them and a picked row never runs another.
  if shown.asking == true and kind ~= nil then
    local ask = Json.object_of(shown.ask) or {}
    for _, f in ipairs(kind.answers) do
      local args = f.args
      if f.call == "/answer" and args ~= nil and ask["n"] ~= nil then
        -- The ask waiting is the one choice of its number; its options (/answer N i) are the option's.
        local n = tostring(math.tointeger(ask["n"]) or ask["n"])
        local options: mut {Kinds.Choice} = {}
        for _, c in ipairs(Json.array_of(ask["choices"]) or {}) do
          local choice = Json.object_of(c) or {}
          local i = (Json.string_of(choice["call"]) or ""):match("^/answer %d+ (%d+)$")
          if i ~= nil then
            options[#options + 1] = { value = i, about = Json.string_of(choice["label"]) or i }
          end
        end
        local first, second = args[1]!, args[2]!
        args = { { name = first.name, ask = first.ask, required = true,
          choices = { { value = n, about = Json.string_of(ask["summary"]) or ("ask " .. n) } } },
          { name = second.name, ask = second.ask, required = true, choices = options } }
      end
      out[#out + 1] = ChatView.function_json({ call = f.call, act = f.act, about = f.about, word = f.word, args = args })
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
-- while a turn ran (it follows a tool result, or waits to be taken).
local function starts_turn(messages: {Json.Value}, i: integer): boolean
  local message = Json.object_of(messages[i]) or {}
  -- A prompt the turn has not taken yet starts nothing: the turn before it still runs, and no page may seal it.
  if message["role"] ~= "user" or message["waiting"] == true then return false end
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
    if #text <= ChatView.MOST_BYTES or #kept == 0 then return text, dropped > 0 end
    dropped = dropped + math.max(1, (#entries - dropped) // 2)
  end
end

--- The page file's name for page `n` (from 1) of terminal `terminal`'s chat, beside its view: `<name>.p<n>.json`.
---
---     assert(ChatView.page_name("vps/t7", 2) == "vps_t7.p2.json")
function ChatView.page_name(terminal: string, n: integer): string
  return ChatView.base_name(terminal) .. ".p" .. tostring(n) .. ".json"
end

--- The next page of `v`'s chat after its first `sealed` messages, where its whole turns before the last come to
--- PAGE_BYTES, as a [`ChatView.Page`]: its JSON is {v = 1, entries, earlier}, `earlier` whether entries older
--- than its own are left out. Nil where they do not
--- come to that yet. A page ends where a turn does, so a run, its result and its reply are never split, and its
--- entries keep the ids they had in the view. Written once, a page never changes.
---
---     local m: {Json.Value} = {}
---     for i = 1, 3 do
---       m[#m + 1] = { role = "user", content = "turn " .. tostring(i) }
---       m[#m + 1] = { role = "assistant", content = { { type = "text", text = string.rep("x", 70000) } } }
---     end
---     local page = ChatView.next_page({ terminal = "t1", cwd = "/", state = "idle", messages = m }, 0)
---     assert(page ~= nil and page.last == 4 and page.entries == 4)
---     assert(ChatView.next_page({ terminal = "t1", cwd = "/", state = "idle", messages = m }, 4) == nil)
function ChatView.next_page(v: ChatView.View, sealed: integer, pictures?: Attach.Pictures): ChatView.Page?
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
    return Entries.entries(slice, times, v.asked, dropped + first - 1, true, pictures, (v.kind or Kinds.COSMIC).call, v.cwd)
  end
  local start, total = sealed + 1, 0
  for i = sealed + 2, #messages do
    if starts_turn(messages, i) then
      local turn = entries_of(start, i - 1)
      local text, _ = Json.encode(Json.array(turn))
      total = total + #(text or "")
      start = i
      if total >= ChatView.PAGE_BYTES then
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
--- empty} (`done`: when the last turn ended, from `ats`, absent while one runs; `about`: `summary`, else the first line of the person's last prompt, which the lists show under the title; the words
--- streaming in go to the live file instead: [`ChatView.live`]); `title` is `v.title`, else the first prompt's first
--- words (else "New chat": one number names a chat, its place in /go), `place` the last name of `cwd`, `share` the context's share of its target
--- (0.25), `label` that in words ("context 25% of 250k"), `updated` the time in seconds and `earlier` whether older
--- entries are left out. Where `v.sealed` messages are in pages, the view draws the rest and lists `v.pages`
--- (`pages`), and `earlier` says only whether entries between those and its own are left out. `perf` ([`ChatFiles.open`]) goes in as given. `pictures` makes chips of the images no prompt
--- attached (a picture in the conversation, an image file a reply or a run names); none show without it. The functions are [`ChatView.functions`] for the chat's kind; `empty` is true where it
--- has nothing to show yet.
function ChatView.view(v: ChatView.View, time: integer, perf?: {string: Json.Value}, pictures?: Attach.Pictures): string
  local name = v.title or Entries.named(v.messages)
  local session = v.session
  -- A name starts with a capital, as the namer's lower case ones would not.
  local title = if name ~= nil then (name:gsub("^%l", string.upper)) else ChatView.UNNAMED end
  local kind = v.kind or Kinds.COSMIC
  local out: mut {string: Json.Value} = { v = 2, terminal = v.terminal, title = title,
    place = v.cwd:match("([^/]+)/*$") or v.cwd, state = v.state, updated = time }
  if perf ~= nil then out["perf"] = perf end
  out["agent"] = kind.agent
  local model, effort, why = v.model, v.effort, v.error
  if model ~= nil then
    out["model"] = model
    out["model_name"] = ChatView.model_name(model)
  end
  if effort ~= nil and effort ~= "" then out["effort"] = effort end
  if why ~= nil then
    local said, detail = Entries.error_sentence(why)
    out["error"] = said
    if detail ~= nil then out["error_detail"] = detail end
  end
  local note, ask = v.note, v.ask
  if note ~= nil then out["note"] = note end
  local link = v.link
  if link ~= nil then
    local o: mut {string: Json.Value} = { state = link.state, said = link.said }
    if link.since ~= nil then o["since"] = link.since end
    out["link"] = o
  end
  if ask ~= nil then out["ask"] = ask end
  local doc = v.doc
  if doc ~= nil then out["doc"] = doc end
  local keys = v.keys
  if keys ~= nil and #keys > 0 then out["keys"] = Json.array(keys) end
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
    (v.dropped or 0) + sealed, v.state ~= "working" and v.state ~= "blocked", pictures, kind.call, v.cwd)
  -- A prompt's entry carries its key, waiting or taken: a frontend keeps its rows by it.
  local places = v.places
  if places ~= nil and next(places) ~= nil then
    local keyed: mut {Json.Value} = {}
    for i, one in ipairs(entries) do
      keyed[i] = one
      local entry = Json.object_of(one)
      local id = if entry ~= nil and entry["kind"] == "you" then Json.string_of(entry["id"]) else nil end
      local n = if id ~= nil then math.tointeger(tonumber(id:match("^(%d+)"))) else nil end
      local key = if n ~= nil then places[n] else nil end
      if entry ~= nil and key ~= nil then
        local copy: mut {string: Json.Value} = { key = key }
        for k, value in pairs(entry) do
          copy[k] = value
        end
        keyed[i] = copy
      end
    end
    entries = Json.array(keyed)
  end
  if #pages > 0 then
    out["pages"] = Json.array(pages)
    earlier = #v.messages - sealed > Entries.MOST_MESSAGES
  end
  -- Waiting on the model, nothing else moves: the last message (not a waiting prompt) is the person's or a tool's,
  -- or prompts wait after it (on their way to the model, so Thinking starts with the first), and no runs at the end breathe "Running actions" already.
  local last_entry = Json.object_of(entries[#entries]) or {}
  if v.state == "working" and ask == nil and last_entry["running"] ~= true then
    local ats = v.ats or {}
    local waited, waited_at = false, 0
    for i = #v.messages, 1, -1 do
      local message = Json.object_of(v.messages[i]) or {}
      if message["waiting"] ~= true then
        if message["role"] == "user" or waited then
          local at = if message["role"] == "user" then ats[i] or 0 else waited_at end
          out["doing"] = { word = if v.writing == true then ChatView.WRITING else ChatView.THINKING end,
            at = if at > 0 then at else time end }
        end
        break
      end
      waited, waited_at = true, ats[i] or waited_at
    end
  end
  -- Empty: nothing to show yet (no entries, no turn, nothing failed or waiting); a new chat's function then reuses it.
  local empty = #entries == 0 and #pages == 0 and v.state == "idle" and why == nil and note == nil and ask == nil
  if empty then out["empty"] = true end
  out["functions"] = ChatView.functions(v.program or "cosmic", kind,
    { model = model, effort = effort, asking = ask ~= nil, ask = ask, empty = empty })
  -- What the session is about, for the lists: what the namer says it does now, else the person's last prompt.
  local summary = v.summary
  if summary ~= nil and summary ~= "" then out["about"] = Entries.cut(summary, 200) end
  for i = #entries, 1, -1 do
    if out["about"] ~= nil then break end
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
---     local live = Json.object_of((Json.decode(ChatView.live("Here:\n```lua\nlocal x", 1, 9)))) or {}
---     assert(#(Json.array_of(live["parts"]) or {}) == 1 and live["holding"] == 1)
function ChatView.live(text: string, seq: integer, at_ms: integer): string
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
function ChatView.live_name(terminal: string): string
  return ChatView.base_name(terminal) .. ".live.json"
end

--- The key a frontend gave prompt `line` (its first line, `[key K]`, K at most 64 of `[A-Za-z0-9_-]`), or nil.
---
---     assert(ChatView.key_of("[key k1]\nhello") == "k1" and ChatView.key_of("hello") == nil)
function ChatView.key_of(line: string): string?
  local key = line:match("^%[key ([%w_-]+)%]\r?\n") or line:match("^%[key ([%w_-]+)%]%s*$")
  if key == nil or #key > 64 then return nil end
  return key
end

--- Prompt `line` without the key a frontend gave it ([`ChatView.key_of`]).
---
---     assert(ChatView.unkeyed("[key k1]\nhello") == "hello" and ChatView.unkeyed("hello") == "hello")
function ChatView.unkeyed(line: string): string
  if ChatView.key_of(line) == nil then return line end
  return line:match("^[^\n]*\n(.*)$") or ""
end

--- What a chat reads of a prompt a frontend types (doc/guides/internal/chat-protocol.md, "what a frontend types"): {attach = the
--- paths of its `[attach /path]` lines, comments = its comment lines in order, text = the rest, the person's own
--- words}. A comment is {kind = "point", path, x, y, text} (`[point /path x y] words`, on an image), {kind = "note",
--- path, start, stop, quote, text} (`[note /path start stop "words"] words`, on a text file's bytes) or {kind =
--- "quote", who, quote, text} (`[quote reply|prompt "words"] words`, on the chat's own words).
---
---     local got = ChatView.input("[attach /a.png]\n[point /a.png 3 4] here\nfix it")
---     assert(got["text"] == "fix it" and #Json.array_of(got["comments"])! == 1)
function ChatView.input(line: string): {string: Json.Value}
  local key = ChatView.key_of(line)
  local paths, after = Attach.split(ChatView.unkeyed(line))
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
      comments[#comments + 1] = { kind = "note", path = pt.path, start = pt.start or 0, stop = pt.stop or 0,
        quote = pt.quote or "", text = pt.text }
    else
      comments[#comments + 1] = { kind = "point", path = pt.path, x = pt.x, y = pt.y, text = pt.text }
    end
  end
  local out: mut {string: Json.Value} = { attach = Json.array(attach), comments = Json.array(comments), text = rest }
  if key ~= nil then out["key"] = key end
  return out
end

return ChatView
