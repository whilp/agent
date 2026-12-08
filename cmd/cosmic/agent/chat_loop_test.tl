--- [`ChatLoop.run`] driven by a fake backend: lines typed from a list, a link that answers in its pump, a frontend that
--- records what it was told. No child process, no terminal, no network.

local Base = require("cmd.cosmic.agent.base")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local ChatState = require("cmd.cosmic.agent.chat_state")
local type ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local type SnippetWorker = require("cmd.cosmic.agent.worker")

local function run_of(): Base.Run
  local io: Base.Io = {
    out = function(_: string) end,
    err = function(_: string) end,
    read_line = function(_: string): string? return nil end,
    read_all = function(): string?, string return nil, "none" end,
    typed = function(): string? return nil end,
    hold = function(): Base.Hold error("no hold in a test") end,
    tty = function(): boolean return false end,
    env = function(_: string): string? return nil end,
  }
  return { io = io, complain = function(_: string) end, environment = {},
    kit = { format = function(_: string): string? return nil end,
      check = function(_: SnippetWorker.CheckerOptions): (SnippetWorker.Checker?, string)
        return nil, "none"
      end } }
end

--- What the fake frontend was told.
local record Seen
  views: mut {ChatView.View}
  states: mut {string}
  mut forgot: boolean
  mut again?: string
end

local function chat_of(seen: Seen): ChatFiles.Chat
  return {
    name = "t1", briefs = {},
    front = {
      status = function(state: string, _msg?: string, _kind?: string)
        seen.states[#seen.states + 1] = state
      end,
      resume = function(_: integer) end,
      again = function(argv: {string}) seen.again = table.concat(argv, " ") end,
      forget = function() seen.forgot = true end,
      title = function(_: string) end,
    },
    show = function(view: ChatView.View, now?: boolean)
      if now == true then seen.views[#seen.views + 1] = view end
    end,
    due = function(): boolean return true end,
    perf = function(): mut {string: Json.Value} return {} end,
    note = function(_: {string: Json.Value}) end,
  }
end

--- Lines typed, one per call; each waits until `ready()` says the chat can take it (the last turn ended).
local function typing(lines: {string}, ready: function(): boolean): function(still: function(): boolean): string?
  local i = 0
  return function(still: function(): boolean): string?
    while true do
      if not still() then return "" end
      if ready() then
        i = i + 1
        local line = lines[i]
        if line == nil then return nil end
        return line
      end
      local _, _ = Clock.sleep(Clock.ms(2))
    end
  end
end

--- A fake agent: each prompt is answered "you said: <words>" from its pump; a prompt "die" ends the link with a
--- failure. `log` records what the link was told, in order.
local record Fake
  state: ChatState.Chat
  log: mut {string}
  mut links: integer
  mut refuse: integer
  helped: mut {string}
  --- How many of the namer's first calls give nothing.
  mut name_fails: integer
  --- What the agent answers each prompt, where not "you said: <words>".
  mut answer?: string
end

local function backend_of(f: Fake): ChatLoop.Backend
  local s = f.state
  local connect = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    f.links = f.links + 1
    if f.refuse > 0 then
      f.refuse = f.refuse - 1
      return nil, "the agent is not there"
    end
    local inbox: mut {string} = {}
    local closed = false
    local link: ChatLoop.Link = {
      start = function()
        local line = "start " .. tostring(f.links)
        f.log[#f.log + 1] = line
      end,
      typed = function(line: string): boolean
        local intent = ChatState.typed(s, Kinds.BRIDGE, line)
        if intent.act == "prompt" then
          local words = Json.string_of(intent.content) or ""
          f.log[#f.log + 1] = "prompt " .. words
          inbox[#inbox + 1] = words
        elseif intent.act == "stop" then
          f.log[#f.log + 1] = "stop"
        end
        return true
      end,
      pump = function(): string?
        while not closed do
          local words = table.remove(inbox, 1)
          if words ~= nil then
            local sent = s.waiting[1]
            local key: string? = nil
            if sent ~= nil then key = sent.key end
            ChatState.taken(s, { role = "user", content = words }, 1, key)
            -- Taken, then the agent dies mid-turn.
            if words == "die" then return "the agent died" end
            local reply = f.answer or ("you said: " .. words)
            ChatState.add(s, { role = "assistant", content = Json.array({ { type = "text", text = reply } }) }, 2)
            ChatState.turn_ended(s)
            io.changed("view")
          else
            local _, _ = Clock.sleep(Clock.ms(2))
          end
        end
        return nil
      end,
      close = function(): string?
        closed = true
        f.log[#f.log + 1] = "close"
        return nil
      end,
    }
    return link, ""
  end
  return { kind = Kinds.BRIDGE, state = s, restart_note = "type to start it again", connect = connect,
    helper = function(name: string, _system: string, _words: string): string?
      f.helped[#f.helped + 1] = name
      if name == "name" and f.name_fails > 0 then
        f.name_fails = f.name_fails - 1
        return nil
      end
      return if name == "name" then "Fake chat title" else "saying hello" end
    end }
end

local function fake(): Fake
  return { state = ChatState.new(), log = {}, links = 0, refuse = 0, helped = {}, name_fails = 0 }
end

local function idle(s: ChatState.Chat): function(): boolean
  return function(): boolean return s.state ~= "working" and #s.waiting == 0 end
end

local function last_view(seen: Seen): ChatView.View
  return assert(seen.views[#seen.views])
end

local function said(v: ChatView.View): string
  local out: mut {string} = {}
  for _, m in ipairs(v.messages) do
    out[#out + 1] = Json.encode(m) or ""
  end
  return table.concat(out, "\n")
end

-- The keys of the view an earlier run wrote (before an upgrade): a prompt sent again under one runs once.
local function test_the_keys_of_the_last_view_carry_over()
  local c = ChatState.new()
  ChatLoop.keep_keys(c, '{"keys":["k1","k2"]}')
  assert(#c.keys! == 2)
  assert(ChatState.typed(c, Kinds.BRIDGE, "[key k1]\nagain").act == "none" and #c.waiting == 0)
  assert(ChatState.typed(c, Kinds.BRIDGE, "[key k3]\nnew").act == "prompt")
  -- A chat that has keys keeps its own.
  ChatLoop.keep_keys(c, '{"keys":["k9"]}')
  assert(#c.keys! == 3 and c.keys![1] == "k1")
end

local function test_a_prompt_is_answered_and_exit_ends_the_chat_for_good()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local code = ChatLoop.run(run_of(), backend_of(f), chat_of(seen), { "cosmic", "agent", "fake" },
    { input = typing({ "hello", "/exit" }, idle(f.state)), process = false })
  assert(code == Base.OK)
  assert(table.concat(f.log, ",") == "start 1,prompt hello,close", table.concat(f.log, ","))
  assert(said(last_view(seen)):find("you said: hello", 1, true) ~= nil, said(last_view(seen)))
  assert(seen.forgot and last_view(seen).state == "ended")
  assert(seen.states[#seen.states] == "clear")
end

local function test_the_first_prompt_goes_after_the_links_start()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  ChatLoop.run(run_of(), backend_of(f), chat_of(seen), {}, { first = "words given", process = false,
    input = typing({ "/exit" }, idle(f.state)) })
  assert(f.log[1] == "start 1" and f.log[2] == "prompt words given", table.concat(f.log, ","))
end

local function test_a_link_that_dies_says_why_and_the_next_line_starts_another()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local s = f.state
  -- Each line waits for the last turn to end, or for the chat to wait in its error state.
  local input = typing({ "die", "again", "/exit" }, function(): boolean
    return s.state == "error" or idle(s)()
  end)
  ChatLoop.run(run_of(), backend_of(f), chat_of(seen), {}, { input = input, process = false })
  assert(f.links == 2, tostring(f.links))
  local errors = 0
  for _, v in ipairs(seen.views) do
    if v.state == "error" and v.error == "the agent died" and v.note == "type to start it again" then
      errors = errors + 1
    end
  end
  assert(errors > 0, "no error view")
  -- The line typed while it was down is the new link's first prompt.
  local joined = table.concat(f.log, ",")
  assert(joined:find("start 2,prompt again", 1, true) ~= nil, joined)
  assert(said(last_view(seen)):find("you said: again", 1, true) ~= nil)
end

local function test_a_link_that_cannot_start_waits_for_a_line_to_try_again()
  local f = fake()
  f.refuse = 1
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local lines = { "hello", "/exit" }
  local i = 0
  ChatLoop.run(run_of(), backend_of(f), chat_of(seen), {}, { process = false,
    input = function(still: function(): boolean): string?
      while still() do
        if f.links >= 1 and idle(f.state)() then
          i = i + 1
          return lines[i]
        end
        local _, _ = Clock.sleep(Clock.ms(2))
      end
      return ""
    end })
  assert(f.links == 2, tostring(f.links))
  assert(seen.views[2] ~= nil)
  local refused = false
  for _, v in ipairs(seen.views) do
    if v.error == "the agent is not there" then refused = true end
  end
  assert(refused)
  assert(said(last_view(seen)):find("you said: hello", 1, true) ~= nil, table.concat(f.log, ","))
end

local function test_the_helpers_name_and_sum_up_the_chat_after_a_turn()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local s = f.state
  ChatLoop.run(run_of(), backend_of(f), chat_of(seen), {}, { process = false,
    input = typing({ "fix the login redirect for me", "/exit" }, function(): boolean
      return idle(s)() and (#s.messages == 0 or (s.title ~= nil and s.summary ~= nil))
    end) })
  assert(s.title == "Fake chat title", tostring(s.title))
  assert(s.summary == "saying hello", tostring(s.summary))
  assert(last_view(seen).title == "Fake chat title")
end

local function test_a_turn_under_way_is_stopped_before_the_link_closes()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local s = f.state
  -- The agent never answers: the turn is still working at /exit.
  local b = backend_of(f)
  local inner = b.connect
  local hung: ChatLoop.Backend = { kind = b.kind, state = s, restart_note = b.restart_note,
    connect = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
      local link, why = inner(io)
      if link == nil then return nil, why end
      local real: ChatLoop.Link = link
      return { typed = real.typed, close = real.close, pump = function(): string?
        while not io.ending() do
          local _, _ = Clock.sleep(Clock.ms(2))
        end
        return nil
      end }, ""
    end }
  local sent = false
  ChatLoop.run(run_of(), hung, chat_of(seen), {}, { process = false,
    input = function(still: function(): boolean): string?
      if not still() then return "" end
      if not sent then
        sent = true
        return "work forever"
      end
      return "/exit"
    end })
  local joined = table.concat(f.log, ",")
  assert(joined == "prompt work forever,stop,close", joined)
end

local function test_a_backend_that_names_its_session_tells_the_frontend_how_to_start_it_again()
  local f = fake()
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local b = backend_of(f)
  local inner = b.connect
  local naming: ChatLoop.Backend = { kind = b.kind, state = f.state, connect = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    io.again({ "cosmic", "agent", "fake", "--resume", "ses-9" })
    return inner(io)
  end }
  ChatLoop.run(run_of(), naming, chat_of(seen), { "cosmic", "agent", "fake", "--key", "k" }, { process = false,
    input = typing({ "/exit" }, idle(f.state)) })
  assert(seen.again == "cosmic agent fake --resume ses-9", tostring(seen.again))
end

local function test_a_namer_that_gives_nothing_is_asked_again_after_the_next_turn()
  local f = fake()
  f.name_fails = 1
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local s = f.state
  local names = 0
  ChatLoop.run(run_of(), backend_of(f), chat_of(seen), {}, { process = false,
    input = typing({ "fix the login redirect for me", "and the logout one", "/exit" }, function(): boolean
      names = 0
      for _, h in ipairs(f.helped) do
        if h == "name" then names = names + 1 end
      end
      -- Each line after the namer answered the turn before.
      return idle(s)() and names >= #s.messages // 2 and (#s.messages < 4 or s.title ~= nil)
    end) })
  assert(names == 2, tostring(names))
  assert(s.title == "Fake chat title", tostring(s.title))
end

-- /doc gives the chat a doc: a prompt's words become a thread the agent reads with the file, its [re N] answer goes
-- in the thread, and an answer that asks makes the chat wait on the person.
local function test_a_doc_takes_comments_and_the_answers_to_them(tmp: string)
  local f = fake()
  f.answer = "I looked.\n\n[re 1] Which section should it follow?"
  local seen: Seen = { views = {}, states = {}, forgot = false }
  local path = tmp .. "/notes/plan.md"
  local code = ChatLoop.run(run_of(), backend_of(f), chat_of(seen), { "cosmic", "agent", "fake" },
    { input = typing({ "/doc " .. path, "add a rollback section" }, idle(f.state)), process = false })
  assert(code == Base.OK)
  assert(Fs.read(path) == "# Notes\n\n", "the doc is made where missing")
  local prompt = f.log[2] or ""
  assert(prompt:find("[doc " .. path .. " r0 r1]", 1, true) ~= nil, prompt)
  assert(prompt:find("comment 1, on the whole doc: add a rollback section", 1, true) ~= nil, prompt)
  assert(seen.states[#seen.states - 1] == "blocked", table.concat(seen.states, ","))
  local doc = Json.object_of(last_view(seen).doc) or {}
  local th = Json.object_of((Json.array_of(doc["threads"]) or {})[1]) or {}
  assert(th["state"] == "asked" and #(Json.array_of(th["entries"]) or {}) == 2)
end
