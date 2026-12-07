--- One chat as a bridge holds it, whatever agent answers: the conversation as the Messages API has it, the words
--- streaming in, the prompts sent and not yet taken, the asks waiting for the person and how they were answered,
--- the title and the summary. Each backend translates its agent's own protocol into these steps
--- ([`cmd.cosmic.agent.bridge_state`] for Claude Code's JSON lines, [`cmd.cosmic.agent.cloud_state`] for a cloud
--- service's events) and its own wire from the [`ChatState.Intent`] that [`ChatState.typed`] makes of a typed line.
--- The view is built from [`ChatState.shown`] and [`ChatState.ask_view`].
---
---     local c = ChatState.new()
---     local intent = ChatState.typed(c, Kinds.BRIDGE, "hello")
---     assert(intent.act == "prompt" and c.state == "working" and #c.waiting == 1)
---     ChatState.taken(c, { role = "user", content = "hello" }, 1)
---     assert(#c.waiting == 0 and #c.messages == 1 and c.running)

local Attach = require("cmd.cosmic.agent.attach")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Defaults = require("cmd.cosmic.agent.defaults")
local Entries = require("cmd.cosmic.agent.chat_entries")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Login = require("cmd.cosmic.agent.login")
local Name = require("cmd.cosmic.agent.name")

local record ChatState
  --- Something the agent asks of the person, waiting for an answer.
  record Ask
    --- Its number, as /allow takes it.
    n: integer
    --- The agent's id of the request, which the answer names.
    id: string
    tool: string
    input: {string: Json.Value}
    --- The rules the agent suggests keeping, which /always keeps; nil where it suggests none.
    suggestions?: Json.Value
    --- The id of the tool call it asks about, which the record of its answer goes by.
    use?: string
    --- The answer sent and not yet taken by the agent ("allowed", "denied"...): a remote agent says when it takes
    --- it, and may take another's first.
    mut answering?: string
  end

  --- A prompt sent: what it says, as the agent takes it, when it was typed, and the key the backend sent it under
  --- (an agent that echoes prompts with it says which it took).
  record Prompt
    content: Json.Value
    at: integer
    key?: string
    --- The id the backend sent it under, where its agent drops a prompt it has under that id (Claude Code's uuid).
    mut uuid?: string
  end

  --- One chat, as every backend holds it. A backend's own state is a record of this with its own fields too.
  interface Chat
    --- What keeps a /login line's key ([`Login.line`]) and what it says. Nil where it is not kept.
    mut login?: function(line: string): string
    --- The conversation, as the Messages API has it.
    mut messages: mut {Json.Value}
    --- When each message came, in seconds since 1970, by its place.
    mut ats: mut {integer}
    --- The words of the message under way.
    mut live: mut {string}
    --- Whether the model writes an action now (a tool call's input streams in, to come whole): the view says so
    --- rather than Thinking. Nil where the agent does not say.
    mut writing?: boolean
    --- The asks waiting, oldest first.
    mut asks: mut {Ask}
    mut next_ask: integer
    --- idle, working, blocked, error or ended.
    mut state: string
    mut error?: string
    mut model?: string
    --- The input tokens of the last request, cache reads and writes too.
    mut context: integer
    --- A line for the person that is no message.
    mut note?: string
    --- Whether the person stopped the turn under way: its end is no failure.
    mut stopping: boolean
    --- Whether the agent runs a turn now: from the first prompt it takes to the turn's end.
    mut running: boolean
    --- How the person answered each ask, by the tool call's id: {answer, said, at}.
    mut asked: mut {string: Json.Value}
    mut asked_changed: boolean
    --- The prompts sent that the agent has not taken yet, oldest first.
    mut waiting: mut {Prompt}
    --- How many of the oldest messages were let go ([`ChatState.trim`]).
    mut dropped: integer
    mut title?: string
    --- Whether the title is a namer's or the person's: no namer asks again.
    mut named: boolean
    --- Whether a turn ended with the chat not yet named: the namer is to be asked.
    mut naming: boolean
    mut title_changed: boolean
    --- What the chat does now, the lists' line. Nil while a turn runs, or before the first.
    mut summary?: string
    --- Whether a turn ended and the summary helper is to sum it up.
    mut summing: boolean
    --- The link to the agent where it is not up (a stream that broke): the view's `link`.
    mut link?: ChatView.Link
    --- The keys of the prompts typed lately, oldest first, at most [`ChatState.MOST_KEYS`]: the view's `keys`, by
    --- which a frontend knows its prompt arrived, and by which a prompt typed twice runs once.
    mut keys?: mut {string}
    --- The key of each prompt taken, by its message's number (counting those let go, from 1): its entry's `key`.
    mut placed?: mut {integer: string}
  end

  --- A chat with no backend fields: for tests, and backends that need none.
  record Plain is Chat
  end

  --- What a typed line asks of the agent: nothing (`none`: the line was cosmic's own, or said why not), an
  --- answer to `ask` (`answer`), a stop of the turn (`stop`, denying `asks` first), or a prompt (`prompt`).
  record Intent
    act: string
    ask?: Ask
    --- For an answer: "allow", "always", "deny" or "answer".
    decision?: string
    --- For a denial: what the agent is told.
    message?: string
    --- The words the person gave with the answer (a denial's reason, a question's answer).
    said?: string
    --- For an allow or an answer: the tool's input, with a question's answer put in.
    input?: {string: Json.Value}
    --- For a stop: the asks it denies.
    asks?: {Ask}
    --- For a prompt: what it says, and the key it waits under.
    content?: Json.Value
    key?: string
  end

  WORDS: {string: string}
  --- How many prompt keys a chat keeps ([`ChatState.Chat`] `keys`).
  MOST_KEYS: integer
end

ChatState.MOST_KEYS = 32

--- The word an answer's record keeps, by its decision.
ChatState.WORDS = { allow = "allowed", always = "always allowed", deny = "denied", answer = "answered" }

local type Chat = ChatState.Chat
local type Ask = ChatState.Ask

--- A new chat, with no messages.
function ChatState.new(): ChatState.Plain
  return { messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, state = "idle", context = 0,
    stopping = false, running = false, asked = {}, asked_changed = false, waiting = {}, dropped = 0, named = false,
    naming = false, title_changed = false, summing = false }
end

local function now_seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- Lets the oldest messages go once `c` holds twice what the view draws (Entries.MOST_MESSAGES), down to that many;
--- the title and the count of messages let go stay, and so do the answers to asks of the messages kept.
function ChatState.trim(c: Chat)
  local keep = Entries.MOST_MESSAGES
  if #c.messages <= 2 * keep then return end
  if c.title == nil then c.title = Entries.named(c.messages) end
  local gone = #c.messages - keep
  local uses: mut {string: boolean} = {}
  for i = 1, gone do
    for _, one in ipairs(Json.array_of((Json.object_of(c.messages[i]) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then uses[use] = true end
    end
  end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i = gone + 1, #c.messages do
    messages[#messages + 1] = c.messages[i]!
    ats[#ats + 1] = c.ats[i] or 0
  end
  for use in pairs(uses) do
    if c.asked[use] ~= nil then
      c.asked[use] = nil
      c.asked_changed = true
    end
  end
  c.messages, c.ats = messages, ats
  c.dropped = c.dropped + gone
  local placed = c.placed
  if placed ~= nil then
    for n in pairs(placed) do
      if n <= c.dropped then placed[n] = nil end
    end
  end
end

--- Adds `message` ({role, content, id?}) that came at `at`. A reply that comes a block at a time (the same id as
--- the last message, an assistant's) joins it.
function ChatState.add(c: Chat, message: {string: Json.Value}, at: integer)
  local n = #c.messages
  local last = Json.object_of(c.messages[n])
  local id = Json.string_of(message["id"])
  local kept: mut {string: Json.Value} = { role = Json.string_of(message["role"]) or "user" }
  local content = message["content"]
  kept["content"] = if content ~= nil then content else "" end
  if id ~= nil then kept["id"] = id end
  -- Claude Code's own words in a user turn, not the person's ([`Entries`] shows them under the call before).
  if message["meta"] == true then kept["meta"] = true end
  if n > 0 and last ~= nil and id ~= nil and last["role"] == "assistant" and Json.string_of(last["id"]) == id then
    local joined: mut {Json.Value} = {}
    for _, block in ipairs(Json.array_of(last["content"]) or {}) do
      joined[#joined + 1] = block
    end
    local more = message["content"]
    if more is string then
      joined[#joined + 1] = { type = "text", text = more }
    else
      for _, block in ipairs(Json.array_of(more) or {}) do
        joined[#joined + 1] = block
      end
    end
    kept["content"] = Json.array(joined)
    table.remove(c.messages)
    c.messages[#c.messages + 1] = kept
    return
  end
  c.messages[#c.messages + 1] = kept
  c.ats[#c.ats + 1] = at
  ChatState.trim(c)
end

--- Whether `message` is the person's words: a user message of text (a string, or a text block beside its tool
--- results).
local function words_of_person(message: Json.Value): boolean
  local m = Json.object_of(message) or {}
  if m["role"] ~= "user" then return false end
  local content = m["content"]
  if content is string then return true end
  for _, one in ipairs(Json.array_of(content) or {}) do
    if (Json.object_of(one) or {})["type"] == "text" then return true end
  end
  return false
end

--- Keeps `keys`, in order, as the keys of the prompts among `c`'s messages from place `from` on.
function ChatState.place(c: Chat, from: integer, keys: {string})
  local placed = c.placed or {}
  c.placed = placed
  local k = 1
  for i = math.max(from, 1), #c.messages do
    if keys[k] == nil then return end
    if words_of_person(c.messages[i]!) then
      placed[c.dropped + i] = keys[k]!
      k = k + 1
    end
  end
end

--- The key of each prompt the view shows, by its message's number ([`ChatState.shown`]'s, counting those let go):
--- those taken, then those waiting.
function ChatState.places(c: Chat): {integer: string}
  local out: mut {integer: string} = {}
  for n, key in pairs(c.placed or {}) do
    out[n] = key
  end
  for i, sent in ipairs(c.waiting) do
    local key = sent.key
    if key ~= nil then out[c.dropped + #c.messages + i] = key end
  end
  return out
end

--- Words of the reply under way, streamed.
function ChatState.delta(c: Chat, text: string)
  c.live[#c.live + 1] = text
end

--- A prompt the agent took (`message`, at `at`): the waiting prompt sent under `key` or `uuid` (else the oldest)
--- joins the conversation, at the time it was typed, and a turn runs.
function ChatState.taken(c: Chat, message: {string: Json.Value}, at: integer, key?: string, uuid?: string)
  local place = if #c.waiting > 0 then 1 else 0 end
  if key ~= nil or uuid ~= nil then
    place = 0
    for i, sent in ipairs(c.waiting) do
      if (key ~= nil and sent.key == key) or (uuid ~= nil and sent.uuid == uuid) then
        place = i
        break
      end
    end
  end
  local sent = if place > 0 then table.remove(c.waiting, place) else nil end
  ChatState.add(c, message, if sent ~= nil then sent.at else at end)
  local sent_key = if sent ~= nil then sent.key else nil end
  if sent_key ~= nil then ChatState.place(c, #c.messages, { sent_key }) end
  if c.state ~= "blocked" then c.state = "working" end
  c.running = true
  -- The turn a stop ended said so; the next one starting puts the word away.
  if not c.stopping and c.note == ChatView.STOPPED then c.note = nil end
end

--- The agent asks the person something: it waits, and the chat is blocked on the person.
function ChatState.asking(c: Chat, id: string, tool: string, input: {string: Json.Value}, use?: string,
                          suggestions?: Json.Value): Ask
  local ask: Ask = { n = c.next_ask, id = id, tool = tool, input = input, use = use, suggestions = suggestions }
  c.next_ask = c.next_ask + 1
  c.asks[#c.asks + 1] = ask
  c.state = "blocked"
  return ask
end

local function unblock(c: Chat)
  if #c.asks == 0 and c.state == "blocked" then c.state = "working" end
end

--- The agent took back its ask `id` (answered elsewhere, or the turn moved on) with no answer to keep.
function ChatState.withdrawn(c: Chat, id: string)
  for i, ask in ipairs(c.asks) do
    if ask.id == id then
      table.remove(c.asks, i)
      break
    end
  end
  unblock(c)
end

--- Keeps how the ask `id` was answered: `word` (allowed, always allowed, denied, answered, stopped) and the words
--- given, and lets it go. False where no ask has that id.
function ChatState.answered(c: Chat, id: string, word: string, said?: string, at?: integer): boolean
  for i, ask in ipairs(c.asks) do
    if ask.id == id then
      local use = ask.use
      if use ~= nil then
        local kept: mut {string: Json.Value} = { answer = word, at = at or now_seconds() }
        if said ~= nil and said:match("%S") ~= nil then kept["said"] = said end
        c.asked[use] = kept
        c.asked_changed = true
      end
      table.remove(c.asks, i)
      unblock(c)
      c.note = nil
      return true
    end
  end
  return false
end

--- One turn ended: `failed` says why where it failed. A prompt not taken yet starts the next, so the chat stays
--- working until none is left.
function ChatState.turn_ended(c: Chat, failed?: string)
  c.live = {}
  c.asks = {}
  c.running = false
  if c.stopping then
    c.stopping = false
    c.error = nil
    c.note = ChatView.STOPPED
  elseif failed ~= nil then
    c.error = failed
  else
    c.error = nil
    if not c.named then c.naming = true end
  end
  if #c.waiting > 0 then
    c.state = "working"
  else
    c.state = if c.error ~= nil then "error" else "idle" end
    c.summing = true
  end
end

--- The answers kept in `c.asked`, as the file a backend saves them in: a JSON line {use, answer, said, at} each,
--- sorted.
function ChatState.asked_text(c: Chat): string
  local uses: mut {string} = {}
  for use in pairs(c.asked) do
    uses[#uses + 1] = use
  end
  table.sort(uses)
  local lines: mut {string} = {}
  for _, use in ipairs(uses) do
    local line: mut {string: Json.Value} = { use = use }
    for k, v in pairs(Json.object_of(c.asked[use]) or {}) do
      line[k] = v
    end
    local text, _ = Json.encode(line)
    lines[#lines + 1] = text or "{}"
  end
  return table.concat(lines, "\n") .. (if #lines > 0 then "\n" else "" end)
end

--- Takes the answers saved ([`ChatState.asked_text`]) into `c`, keeping only those to asks of the messages it holds.
function ChatState.load_asked(c: Chat, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local use = if o ~= nil then Json.string_of(o["use"]) else nil end
    if o ~= nil and use ~= nil then
      local kept: mut {string: Json.Value} = { answer = Json.string_of(o["answer"]) or "answered",
        at = Json.integer_of(o["at"]) or 0 }
      local said = Json.string_of(o["said"])
      if said ~= nil then kept["said"] = said end
      c.asked[use] = kept
    end
  end
  local held: mut {string: boolean} = {}
  for _, m in ipairs(c.messages) do
    for _, one in ipairs(Json.array_of((Json.object_of(m) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then held[use] = true end
    end
  end
  if #c.messages == 0 then return end
  for use in pairs(c.asked) do
    if held[use] == nil then
      c.asked[use] = nil
      c.asked_changed = true
    end
  end
end

--- Whether `key` came to `c` before (a prompt typed twice: the second does nothing); else keeps it.
---
---     local c = ChatState.new()
---     assert(not ChatState.seen(c, "k1") and ChatState.seen(c, "k1"))
function ChatState.seen(c: Chat, key: string): boolean
  local keys = c.keys or {}
  c.keys = keys
  for _, k in ipairs(keys) do
    if k == key then return true end
  end
  keys[#keys + 1] = key
  if #keys > ChatState.MOST_KEYS then table.remove(keys, 1) end
  return false
end

--- `line` without the blanks around it where it calls a function ("/exit "), else as it is.
---
---     assert(ChatState.bare(" /exit \n") == "/exit" and ChatState.bare(" hi ") == " hi ")
function ChatState.bare(line: string): string
  return line:match("^%s*(/.-)%s*$") or line
end

--- Whether `word` (a line's first word) calls one of cosmic's own functions in a chat of `kind`: those
--- [`ChatView.functions`] lists for it and the kind's answers. The agent's own commands (/compact) are not.
function ChatState.cosmic(kind: Kinds.Kind, word?: string): boolean
  if word == nil then return false end
  local calls = Json.array_of(ChatView.functions("cosmic", kind, { asking = true })) or {}
  for _, f in ipairs(calls) do
    local call = Json.string_of((Json.object_of(f) or {})["call"]) or ""
    if call == word or call:match("^(/%S+)") == word then return true end
  end
  for _, f in ipairs(kind.answers) do
    if f.call == word then return true end
  end
  return false
end

local function ask_at(c: Chat, n?: integer): integer
  for i, ask in ipairs(c.asks) do
    if n == nil or ask.n == n then return i end
  end
  return 0
end

local function copy(input: {string: Json.Value}): mut {string: Json.Value}
  local out: mut {string: Json.Value} = {}
  for k, v in pairs(input) do
    out[k] = v
  end
  return out
end

local NONE <const>: ChatState.Intent = { act = "none" }

local function answer_intent(ask: Ask, decision: string, said?: string, input?: {string: Json.Value},
                             message?: string): ChatState.Intent
  ask.answering = decision
  return { act = "answer", ask = ask, decision = decision, said = said, input = input, message = message }
end

--- Whether `line` is one cosmic answers itself, with no agent (/login, /default, /rename): a chat whose agent is
--- down takes it at once.
function ChatState.own_line(line: string): boolean
  line = ChatState.bare(line)
  return Login.is(line) or Defaults.is(line) or Name.rename(line) ~= nil
end

--- Takes one line the person typed in a chat of `kind`: what it asks of the agent. A line a frontend keyed
--- ([`ChatView.key_of`]) is kept under its key, and one whose key came before does nothing. /login and /default keep keys
--- (never sent on); /rename names the chat here; /allow, /always and /deny [why] answer the ask they number, or
--- the oldest; /answer picks an option of a question; /stop stops the turn, denying each ask. Any other line
--- answers the oldest waiting ask (a question's answer, else a denial with the line as its reason), or else is a
--- prompt, whose files `read` reads ([`Attach.expand`]) and which waits under `key`. The answer's record is the
--- backend's to keep ([`ChatState.answered`]): at once, or when the agent says it took it.
function ChatState.typed(c: Chat, kind: Kinds.Kind, line: string, at?: integer, read?: Attach.Read,
                         key?: string): ChatState.Intent
  -- A frontend's key: the prompt's for good (the backend's own gives way), and a line typed twice runs once.
  local given = ChatView.key_of(line)
  if given ~= nil then
    if ChatState.seen(c, given) then return NONE end
    line, key = ChatView.unkeyed(line), given
  end
  line = ChatState.bare(line)
  -- A key typed must never reach the agent: not as a prompt, nor as the reason an ask is denied.
  if Login.is(line) or Defaults.is(line) then
    local keep = c.login
    c.note = if keep ~= nil then keep(line) else "/login keeps cosmic's keys; " .. kind.agent .. " signs in on its own" end
    return NONE
  end
  local name = Name.rename(line)
  if name ~= nil then
    if name == "" then
      c.note = Name.RENAME_HINT
    else
      c.title, c.named, c.naming, c.title_changed, c.note = name, true, false, true, nil
    end
    return NONE
  end
  local word, rest = line:match("^(/%a+)%s*(.-)%s*$")
  if word == "/allow" or word == "/always" or word == "/deny" or word == "/answer" then
    -- A choice's call names its ask by number and id (`/allow 2@req-7`): the number alone may be another ask's
    -- once the chat starts again (numbers start at 1 in each process), so the id must match too.
    local number, guard, more = (rest or ""):match("^(%d+)@([%w_.:-]+)%s*(.-)$")
    if number == nil then
      number, more = (rest or ""):match("^(%d*)%s*(.-)$")
    end
    local i = ask_at(c, math.tointeger(tonumber(number or "")))
    local ask = c.asks[i]
    if ask ~= nil and guard ~= nil and ask.id ~= guard then ask = nil end
    if ask == nil then
      c.note = if guard ~= nil then "that ask is gone: answer the one shown" else "nothing waits for " .. word end
      return NONE
    end
    if word == "/deny" then
      local why = if more ~= nil and more ~= "" then "The person denied this: " .. more else "The person denied this." end
      return answer_intent(ask, "deny", more, nil, why)
    end
    if word == "/answer" then
      local asked = Kinds.question(ask.input)
      local pick = more or ""
      local n = math.tointeger(tonumber(pick))
      if n ~= nil and asked.labels[n] ~= nil then pick = asked.labels[n] end
      local question = asked.text
      if question == nil or pick == "" then
        c.note = "/answer takes the ask's number and an option"
        return NONE
      end
      local input = copy(ask.input)
      input["answers"] = { [question] = pick }
      return answer_intent(ask, "answer", pick, input)
    end
    local always = word == "/always" and ask.suggestions ~= nil
    return answer_intent(ask, if always then "always" else "allow" end, nil, copy(ask.input))
  elseif word == "/stop" then
    local asks: mut {Ask} = {}
    for _, ask in ipairs(c.asks) do
      asks[#asks + 1] = ask
    end
    -- A turn running stops, and so does one about to start. With neither, no end would come to put the word away.
    if c.running or c.state == "blocked" or #c.waiting > 0 then
      c.stopping = true
      -- Said at once: the turn ends when the agent answers the stop, a moment later.
      c.note = ChatView.STOPPING
    end
    return { act = "stop", asks = asks }
  end
  -- The rest of cosmic's own functions (/exit, /upgrade) the chat's loop takes before this; one that comes here
  -- anyway is said, never sent (Will: cosmic's functions never go through to the agent).
  if word ~= nil and ChatState.cosmic(kind, word) then
    c.note = word .. " is cosmic's: it did not run here"
    return NONE
  end
  local waiting = c.asks[1]
  -- A prompt with files or comments is a prompt, never an answer to what waits: it goes to the queue.
  if waiting ~= nil and not Attach.carries(line) then
    local question = Kinds.question(waiting.input).text
    if waiting.tool == "AskUserQuestion" and question ~= nil then
      local input = copy(waiting.input)
      input["answers"] = { [question] = line }
      return answer_intent(waiting, "answer", line, input)
    end
    return answer_intent(waiting, "deny", line, nil, "The person denied this: " .. line)
  end
  local when = at or now_seconds()
  -- Files attached (`[attach /path]` lines) are read here: a text file's words and each file's line go in the
  -- prompt's text, and images as image blocks after it.
  local content: Json.Value = line
  if read ~= nil then
    local text, images = Attach.expand(line, read)
    content = text
    if #images > 0 then
      local blocks: mut {Json.Value} = { { type = "text", text = text } }
      for _, image in ipairs(images) do
        blocks[#blocks + 1] = Image.block(image)
      end
      content = Json.array(blocks)
    end
  end
  c.waiting[#c.waiting + 1] = { content = content, at = when, key = key }
  -- Behind an ask still open, the chat still waits on the person.
  if c.asks[1] == nil then c.state = "working" end
  c.error = nil
  c.note = nil
  -- A new turn: the lists show its prompt until it is summed up.
  c.summary, c.summing = nil, false
  return { act = "prompt", content = content, key = key }
end

--- Takes back the prompt [`ChatState.typed`] just added, which could not be sent: its key may come again.
function ChatState.take_back(c: Chat)
  local sent = table.remove(c.waiting)
  local keys = c.keys
  if sent ~= nil and sent.key ~= nil and keys ~= nil and keys[#keys] == sent.key then
    table.remove(keys)
  end
  if #c.waiting == 0 and c.state == "working" then c.state = "idle" end
end

--- The conversation as the view draws it: the messages, then the prompts the agent has not taken yet (marked
--- `waiting`), and when each came.
function ChatState.shown(c: Chat): {Json.Value}, {integer}
  if #c.waiting == 0 then return c.messages, c.ats end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i, m in ipairs(c.messages) do
    messages[i] = m
    ats[i] = c.ats[i] or 0
  end
  for _, sent in ipairs(c.waiting) do
    messages[#messages + 1] = { role = "user", content = sent.content, waiting = true }
    ats[#ats + 1] = sent.at
  end
  return messages, ats
end

--- What the view shows of the oldest ask, as `kind` draws it ([`Kinds.Kind`] `ask`); nil where none waits. Each
--- choice's call names the ask by its number and its id (`/allow 2@req-7`), so a choice of an ask that is gone never
--- answers another that took its number.
---
---     local c = ChatState.new()
---     ChatState.asking(c, "req-7", "Bash", { command = "ls" })
---     local choices = Json.array_of((Json.object_of(ChatState.ask_view(c, Kinds.BRIDGE)) or {})["choices"]) or {}
---     assert((Json.object_of(choices[1]) or {})["call"] == "/allow 1@req-7")
function ChatState.ask_view(c: Chat, kind: Kinds.Kind): Json.Value?
  local ask = c.asks[1]
  if ask == nil then return nil end
  local ask_of = kind.ask
  if ask_of == nil then return nil end
  local view = ask_of(ask.tool, ask.input, ask.n, #(Json.array_of(ask.suggestions) or {}) > 0, #c.asks)
  local o = Json.object_of(view)
  if o == nil or ask.id:match("^[%w_.:-]+$") == nil then return view end
  local guarded: mut {string: Json.Value} = {}
  for k, value in pairs(o) do
    guarded[k] = value
  end
  local choices: mut {Json.Value} = {}
  for _, one in ipairs(Json.array_of(o["choices"]) or {}) do
    local choice = Json.object_of(one)
    local call = if choice ~= nil then Json.string_of(choice["call"]) else nil end
    if choice ~= nil and call ~= nil then
      local named: mut {string: Json.Value} = {}
      for k, value in pairs(choice) do
        named[k] = value
      end
      named["call"] = (call:gsub("^(/%a+ %d+)", "%1@" .. ask.id:gsub("%%", "%%%%"), 1))
      choices[#choices + 1] = named
    else
      choices[#choices + 1] = one
    end
  end
  guarded["choices"] = Json.array(choices)
  return guarded
end

return ChatState
