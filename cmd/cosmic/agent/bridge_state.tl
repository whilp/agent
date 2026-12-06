--- One Claude Code chat as cosmic holds it, as steps a test drives with lines: [`BridgeState.take`] takes one line
--- Claude Code wrote and [`BridgeState.typed`] one line the person typed; each returns the lines to write to Claude
--- Code. The process around them, which reads and writes those lines, is `cosmic agent bridge` ([`Bridge.chat`]).
---
---     local s = BridgeState.new("2f1c0e7a-0000-4000-8000-000000000000")
---     local out = BridgeState.typed(s, "hello")
---     assert(#out == 1 and s.state == "working")

local Image = require("cosmic.agent.image")
local Clock = require("cosmic.clock")
local Entries = require("cmd.cosmic.agent.chat_entries")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Json = require("cosmic.json")
local Time = require("cosmic.time")
local Attach = require("cmd.cosmic.agent.attach")
local Name = require("cmd.cosmic.agent.name")
local Defaults = require("cmd.cosmic.agent.defaults")
local Login = require("cmd.cosmic.agent.login")

local record BridgeState
  --- A permission Claude Code asks for, waiting for the person.
  record Ask
    --- Its number, as /allow takes it.
    n: integer
    --- Claude Code's id of the request, which the answer names.
    request: string
    tool: string
    input: {string: Json.Value}
    --- The rules Claude Code suggests keeping, which /always keeps.
    suggestions?: Json.Value
    --- The id of the tool call it asks about, which its record names.
    use?: string
  end

  --- One Claude Code chat as cosmic holds it.
  record State
    --- Claude Code's session id.
    mut session: string
    --- What keeps a /login line's key ([`Login.line`]) and what it says: such a line never goes to Claude Code. Nil
    --- where it is not kept.
    mut login?: function(line: string): string
    --- The conversation, as the API takes it: the prompts sent, Claude Code's messages and the tool results.
    mut messages: mut {Json.Value}
    --- When each message came, in seconds since 1970, by its place.
    mut ats: mut {integer}
    --- The words of the message under way.
    mut live: mut {string}
    --- The permissions waiting, oldest first.
    mut asks: mut {BridgeState.Ask}
    --- The number the next ask takes.
    mut next_ask: integer
    --- The id of the request the next control request of cosmic's own takes.
    mut next_request: integer
    --- idle, working, blocked, error or ended.
    mut state: string
    --- Why the last turn failed.
    mut error?: string
    mut model?: string
    --- The input tokens of the last request, cache reads and writes too.
    mut context: integer
    --- A line for the person that is no message (an answer to an ask that is not waiting).
    mut note?: string
    --- Whether the person stopped the turn under way: its end is no failure.
    mut stopping: boolean
    --- Whether Claude Code runs a turn now: from the first prompt it takes to the turn's result.
    mut running: boolean
    --- How the person answered each ask, by the tool call's id: {answer (allowed, always allowed, denied, answered
    --- or stopped), said (the words they gave, if any), at}. The view shows it on the run.
    mut asked: mut {string: Json.Value}
    --- Whether `asked` changed since it was last saved ([`BridgeState.asked_text`]).
    mut asked_changed: boolean
    --- The prompts sent that Claude Code has not yet taken, oldest first. Claude Code echoes each as it takes it
    --- (--replay-user-messages): at a turn's start, or, sent during a turn, beside the turn's next tool result, where
    --- it steers the turn. One sent after the turn's last tool call starts a turn of its own after it.
    mut waiting: mut {BridgeState.Prompt}
    --- How many of the oldest messages were let go: cosmic holds only the newest the view draws, as Claude Code
    --- holds the conversation itself.
    mut dropped: integer
    --- The chat's title: the kind's name helper's ([`Bridge.helper_argv`]), the person's (/rename, or Claude Code's own /rename
    --- in its transcript), else the first prompt's words, kept before that prompt is let go.
    mut title?: string
    --- Whether the title is the namer's or the person's: no namer asks again.
    mut named: boolean
    --- Whether a turn ended with the chat not yet named: the namer is to be asked.
    mut naming: boolean
    --- Whether the title changed since it was last saved.
    mut title_changed: boolean
    --- What the chat does now, as the kind's `summarize` helper ([`Kinds.HELPERS`]) put it after the last turn:
    --- the lists' line. Nil while a turn runs, or before the first.
    mut summary?: string
    --- Whether a turn ended and the helper is to sum it up.
    mut summing: boolean
  end

  --- A prompt sent: what it says, as Claude Code takes it, and when it was typed.
  record Prompt
    content: Json.Value
    at: integer
  end
end

local KIND <const> = Kinds.BRIDGE

local type State = BridgeState.State
local type Ask = BridgeState.Ask

--- A new chat of Claude Code session `session`, with no messages.
function BridgeState.new(session: string): State
  return { session = session, messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, next_request = 1,
    state = "idle", context = 0, stopping = false, running = false, asked = {}, asked_changed = false,
    dropped = 0, waiting = {}, named = false, naming = false, title_changed = false,
    summing = false }
end

local function encoded(value: {string: Json.Value}): string
  local text, _ = Json.encode(value)
  return text or "{}"
end

local function now_seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- Lets the oldest messages go once `s` holds twice what the view draws (Entries.MOST_MESSAGES), down to that many;
--- the title and the count of messages let go stay, and so do the answers to asks of the messages kept.
function BridgeState.trim(s: State)
  local keep = Entries.MOST_MESSAGES
  if #s.messages <= 2 * keep then return end
  if s.title == nil then s.title = Entries.named(s.messages) end
  local gone = #s.messages - keep
  local uses: mut {string: boolean} = {}
  for i = 1, gone do
    for _, one in ipairs(Json.array_of((Json.object_of(s.messages[i]) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then uses[use] = true end
    end
  end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i, m in ipairs(s.messages) do
    if i > gone then
      messages[#messages + 1] = m
      ats[#ats + 1] = s.ats[i] or 0
    end
  end
  s.messages, s.ats = messages, ats
  s.dropped = s.dropped + gone
  for use in pairs(uses) do
    if s.asked[use] ~= nil then
      s.asked[use] = nil
      s.asked_changed = true
    end
  end
end

--- Adds `message` to the conversation, at `at`. Claude Code writes each block of a reply as a message of its own with
--- the reply's id: a block of the reply the conversation ends with joins it.
--- The tokens a reply `message` was asked with (its `usage`: the input, read from the cache and written to it); 0
--- where it says none.
local function context_of(message: {string: Json.Value}): integer
  local usage = Json.object_of(message["usage"]) or {}
  return (Json.integer_of(usage["input_tokens"]) or 0) + (Json.integer_of(usage["cache_read_input_tokens"]) or 0) +
    (Json.integer_of(usage["cache_creation_input_tokens"]) or 0)
end

local function add(s: State, message: {string: Json.Value}, at: integer)
  local n = #s.messages
  local last = Json.object_of(s.messages[n])
  local id = Json.string_of(message["id"])
  local kept: mut {string: Json.Value} = { role = Json.string_of(message["role"]) or "user" }
  local content = message["content"]
  kept["content"] = if content ~= nil then content else "" end
  if id ~= nil then kept["id"] = id end
  if n > 0 and last ~= nil and id ~= nil and last["role"] == "assistant" and Json.string_of(last["id"]) == id then
    local joined: mut {Json.Value} = {}
    for _, block in ipairs(Json.array_of(last["content"]) or {}) do
      joined[#joined + 1] = block
    end
    for _, block in ipairs(Json.array_of(message["content"]) or {}) do
      joined[#joined + 1] = block
    end
    kept["content"] = Json.array(joined)
    table.remove(s.messages)
    s.messages[#s.messages + 1] = kept
    return
  end
  s.messages[#s.messages + 1] = kept
  s.ats[#s.ats + 1] = at
  BridgeState.trim(s)
end

--- The answer to Claude Code's control request `id`: `response` where given, else an error saying `why`.
local function control_response(id: string, response?: {string: Json.Value}, why?: string): string
  if response ~= nil then
    return encoded({ type = "control_response", response = { subtype = "success", request_id = id, response = response } })
  end
  return encoded({ type = "control_response", response = { subtype = "error", request_id = id, error = why or "not done" } })
end

--- Takes one line Claude Code wrote to its standard output: the lines to write back to it, and what changed for the
--- view ("live" for streamed words alone, "view" for more, "" for nothing).
function BridgeState.take(s: State, line: string, at?: integer): {string}, string
  local o = Json.object_of((Json.decode(line)))
  if o == nil then return {}, "" end
  local kind = Json.string_of(o["type"])
  local when = at or now_seconds()
  -- A subagent's messages belong to its Task call, not to the conversation.
  if o["parent_tool_use_id"] is string then return {}, "" end
  if kind == "system" then
    local subtype = Json.string_of(o["subtype"])
    if subtype == "init" then
      -- Its session_id is the one cosmic gave (--session-id or --resume): the resume command, the transcript and the
      -- answers' file all go by that.
      s.model = Json.string_of(o["model"]) or s.model
      return {}, "view"
    elseif subtype == "status" and o["status"] == "requesting" and s.state ~= "blocked" then
      if s.state ~= "working" then
        s.state = "working"
        return {}, "view"
      end
    end
    return {}, ""
  elseif kind == "stream_event" then
    local event = Json.object_of(o["event"]) or {}
    local etype = Json.string_of(event["type"])
    if etype == "content_block_delta" then
      local delta = Json.object_of(event["delta"]) or {}
      local text = Json.string_of(delta["text"])
      if delta["type"] == "text_delta" and text ~= nil then
        s.live[#s.live + 1] = text
        return {}, "live"
      end
    elseif etype == "message_start" then
      local message = Json.object_of(event["message"]) or {}
      local used = context_of(message)
      if used > 0 then s.context = used end
      local model = Json.string_of(message["model"])
      if model ~= nil then s.model = model end
    end
    return {}, ""
  elseif kind == "assistant" or kind == "user" then
    local message = Json.object_of(o["message"])
    if message == nil then return {}, "" end
    if kind == "assistant" then s.live = {} end
    if o["isReplay"] == true then
      -- A prompt sent, as Claude Code takes it: here it joins the conversation, and a turn runs.
      local sent = table.remove(s.waiting, 1)
      add(s, message, if sent ~= nil then sent.at else when end)
      if s.state ~= "blocked" then s.state = "working" end
      s.running = true
      -- The turn a stop ended said so; the next one starting puts the word away.
      if not s.stopping and s.note == ChatView.STOPPED then s.note = nil end
      return {}, "view"
    end
    add(s, message, when)
    return {}, "view"
  elseif kind == "control_request" then
    local id = Json.string_of(o["request_id"]) or ""
    local request = Json.object_of(o["request"]) or {}
    if request["subtype"] ~= "can_use_tool" then
      return { control_response(id, nil, "cosmic does not answer " .. tostring(request["subtype"])) }, ""
    end
    local input = Json.object_of(request["input"]) or {}
    local tool = Json.string_of(request["tool_name"]) or "tool"
    -- The line answers one question at a time; Claude Code asks the rest again, one each.
    if tool == "AskUserQuestion" and #(Json.array_of(input["questions"]) or {}) > 1 then
      return { control_response(id, { behavior = "deny",
        message = "This person's screen answers one question at a time: ask each question on its own." }) }, ""
    end
    local ask: Ask = { n = s.next_ask, request = id, tool = tool, input = input,
      suggestions = request["permission_suggestions"], use = Json.string_of(request["tool_use_id"]) }
    s.next_ask = s.next_ask + 1
    s.asks[#s.asks + 1] = ask
    s.state = "blocked"
    return {}, "view"
  elseif kind == "control_cancel_request" then
    local id = Json.string_of(o["request_id"])
    for i, ask in ipairs(s.asks) do
      if ask.request == id then
        table.remove(s.asks, i)
        break
      end
    end
    if #s.asks == 0 and s.state == "blocked" then s.state = "working" end
    return {}, "view"
  elseif kind == "result" then
    -- One turn ended; a prompt Claude Code has not taken yet starts the next, so the chat stays working until none
    -- is left. A stop ends this turn alone: Claude Code runs those prompts all the same.
    s.live = {}
    s.asks = {}
    s.running = false
    if s.stopping then
      s.stopping = false
      s.error = nil
      s.note = ChatView.STOPPED
    elseif o["is_error"] == true then
      s.error = Json.string_of(o["result"]) or Json.string_of(o["subtype"]) or "the turn failed"
    else
      s.error = nil
      if not s.named then s.naming = true end
    end
    if #s.waiting > 0 then
      s.state = "working"
    else
      s.state = if s.error ~= nil then "error" else "idle" end
      s.summing = true
    end
    return {}, "view"
  end
  return {}, ""
end

--- The place of the ask numbered `n` (the oldest where nil); 0 where none waits.
local function ask_at(s: State, n?: integer): integer
  for i, ask in ipairs(s.asks) do
    if n == nil or ask.n == n then return i end
  end
  return 0
end

--- The question of an AskUserQuestion call, and its options' labels.
local function question_of(ask: Ask): string?, {string}
  local asked = Kinds.question(ask.input)
  return asked.text, asked.labels
end

--- Keeps how the person answered `ask`: `word` (allowed, always allowed, denied, answered, stopped) and the words
--- they gave.
local function record(s: State, ask: Ask, word: string, said?: string, at?: integer)
  local use = ask.use
  if use == nil then return end
  local when = at or now_seconds()
  local kept: mut {string: Json.Value} = { answer = word, at = when }
  if said ~= nil and said:match("%S") ~= nil then kept["said"] = said end
  s.asked[use] = kept
  s.asked_changed = true
end

--- The answers kept in `s.asked`, as the file cosmic saves them in: a JSON line {use, answer, said, at} each, sorted.
--- Only the answers to asks of the messages held are kept ([`BridgeState.trim`]), so the file stays small.
function BridgeState.asked_text(s: State): string
  local uses: mut {string} = {}
  for use in pairs(s.asked) do
    uses[#uses + 1] = use
  end
  table.sort(uses)
  local lines: mut {string} = {}
  for _, use in ipairs(uses) do
    local line: mut {string: Json.Value} = { use = use }
    for k, v in pairs(Json.object_of(s.asked[use]) or {}) do
      line[k] = v
    end
    lines[#lines + 1] = encoded(line)
  end
  return table.concat(lines, "\n") .. (if #lines > 0 then "\n" else "" end)
end

--- Takes the answers saved ([`BridgeState.asked_text`]) into `s`, keeping only those to asks of the messages it holds.
function BridgeState.load_asked(s: State, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local use = if o ~= nil then Json.string_of(o["use"]) else nil end
    if o ~= nil and use ~= nil then
      local kept: mut {string: Json.Value} = { answer = Json.string_of(o["answer"]) or "answered",
        at = Json.integer_of(o["at"]) or 0 }
      local said = Json.string_of(o["said"])
      if said ~= nil then kept["said"] = said end
      s.asked[use] = kept
    end
  end
  local held: mut {string: boolean} = {}
  for _, m in ipairs(s.messages) do
    for _, one in ipairs(Json.array_of((Json.object_of(m) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then held[use] = true end
    end
  end
  if #s.messages == 0 then return end
  for use in pairs(s.asked) do
    if held[use] == nil then
      s.asked[use] = nil
      s.asked_changed = true
    end
  end
end

local function answer(s: State, ask: Ask, i: integer, response: {string: Json.Value}, word: string, said?: string,
                      at?: integer): {string}
  record(s, ask, word, said, at)
  table.remove(s.asks, i)
  if #s.asks == 0 and s.state == "blocked" then s.state = "working" end
  s.note = nil
  return { control_response(ask.request, response) }
end

--- `line` without the blanks around it where it calls a function ("/exit "), else as it is.
---
---     assert(BridgeState.bare(" /exit \n") == "/exit" and BridgeState.bare(" hi ") == " hi ")
function BridgeState.bare(line: string): string
  return line:match("^%s*(/.-)%s*$") or line
end

--- Whether `word` (a line's first word, "/exit") calls one of cosmic's own functions in a bridge chat: those
--- [`ChatView.functions`] lists for it and the answers to an ask. Claude Code's own commands (/compact) are not.
---
---     assert(BridgeState.cosmic("/exit") and BridgeState.cosmic("/rename") and BridgeState.cosmic("/deny"))
---     assert(not BridgeState.cosmic("/compact") and not BridgeState.cosmic(nil))
function BridgeState.cosmic(word?: string): boolean
  if word == nil then return false end
  local calls = Json.array_of(ChatView.functions("cosmic", Kinds.BRIDGE, { asking = true })) or {}
  for _, f in ipairs(calls) do
    local call = Json.string_of((Json.object_of(f) or {})["call"]) or ""
    if call == word or call:match("^(/%S+)") == word then return true end
  end
  for _, f in ipairs(Kinds.BRIDGE.answers) do
    if f.call == word then return true end
  end
  return false
end

--- Takes one line the person typed (the mod sends each with `hc send`): the lines to write to Claude Code. /allow,
--- /always and /deny [why] answer the ask they number, or the oldest; /answer picks an option of a question; /stop
--- interrupts the turn, denying each ask first. /login keeps a key (`s.login`) and never goes on. Any other line, a slash command for Claude Code too, answers the
--- oldest waiting ask, as Claude Code's own "tell Claude what to do differently" does: it denies it with the line as
--- the reason, or answers a question with it. With no ask waiting, it is a prompt, and `read` reads the files it
--- attaches ([`Attach.expand`]). /rename name names the chat (the view's title), here alone.
function BridgeState.typed(s: State, line: string, at?: integer, read?: Attach.Read): {string}
  -- cosmic's own functions are read with the blanks around them gone (a space before, a newline after): one
  -- typed so never goes to Claude Code as a prompt.
  line = BridgeState.bare(line)
  -- A key typed must never reach Claude Code: not as a prompt, nor as the reason an ask is denied.
  if Login.is(line) or Defaults.is(line) then
    local keep = s.login
    s.note = if keep ~= nil then keep(line) else "/login keeps cosmic's keys; Claude Code signs in on its own" end
    return {}
  end
  local name = Name.rename(line)
  if name ~= nil then
    if name == "" then
      s.note = Name.RENAME_HINT
    else
      s.title, s.named, s.naming, s.title_changed, s.note = name, true, false, true, nil
    end
    return {}
  end
  local word, rest = line:match("^(/%a+)%s*(.-)%s*$")
  if word == "/allow" or word == "/always" or word == "/deny" or word == "/answer" then
    local number, more = (rest or ""):match("^(%d*)%s*(.-)$")
    local i = ask_at(s, math.tointeger(tonumber(number or "")))
    local ask = s.asks[i]
    if ask == nil then
      s.note = "nothing waits for " .. word
      return {}
    end
    if word == "/deny" then
      local why = if more ~= nil and more ~= "" then "The person denied this: " .. more else "The person denied this." end
      return answer(s, ask, i, { behavior = "deny", message = why }, "denied", more, at)
    end
    local input: mut {string: Json.Value} = {}
    for k, v in pairs(ask.input) do
      input[k] = v
    end
    if word == "/answer" then
      local question, labels = question_of(ask)
      local pick = more or ""
      local n = math.tointeger(tonumber(pick))
      if n ~= nil and labels[n] ~= nil then pick = labels[n] end
      if question == nil or pick == "" then
        s.note = "/answer takes the ask's number and an option"
        return {}
      end
      input["answers"] = { [question] = pick }
      return answer(s, ask, i, { behavior = "allow", updatedInput = input }, "answered", pick, at)
    end
    local response: mut {string: Json.Value} = { behavior = "allow", updatedInput = input }
    local suggestions = ask.suggestions
    local always = word == "/always" and suggestions ~= nil
    if always and suggestions ~= nil then response["updatedPermissions"] = suggestions end
    return answer(s, ask, i, response, if always then "always allowed" else "allowed" end, nil, at)
  elseif word == "/stop" then
    -- Claude Code waits for an answer to each permission it asked for, so each is denied first, stopping the turn.
    local out: mut {string} = {}
    for _, ask in ipairs(s.asks) do
      record(s, ask, "stopped", nil, at)
      out[#out + 1] = control_response(ask.request, { behavior = "deny", message = "The person stopped the turn.",
        interrupt = true })
    end
    s.asks = {}
    -- A turn running stops, and so does one about to start: Claude Code ends the turn of a prompt sent before the
    -- interrupt (seen with 2.1.337: its result is error_during_execution). With neither, no result would come to
    -- put the word away.
    if s.running or s.state == "blocked" or #s.waiting > 0 then
      s.stopping = true
      -- Said at once: the turn ends when Claude Code answers the interrupt, a moment later.
      s.note = ChatView.STOPPING
    end
    local id = "cosmic-" .. tostring(s.next_request)
    s.next_request = s.next_request + 1
    out[#out + 1] = encoded({ type = "control_request", request_id = id, request = { subtype = "interrupt" } })
    return out
  end
  -- The rest of cosmic's own functions (/exit, /upgrade) the chat's loop takes before this; one that comes here
  -- anyway is said, never sent (Will: cosmic's functions never go through to Claude Code).
  if word ~= nil and BridgeState.cosmic(word) then
    s.note = word .. " is cosmic's: it did not run here"
    return {}
  end
  local waiting = s.asks[1]
  -- A prompt with files or comments is a prompt, never an answer to what waits: it goes to the queue.
  if waiting ~= nil and not Attach.carries(line) then
    local ask = waiting
    local question = question_of(ask)
    if ask.tool == "AskUserQuestion" and question ~= nil then
      local input: mut {string: Json.Value} = {}
      for k, v in pairs(ask.input) do
        input[k] = v
      end
      input["answers"] = { [question] = line }
      return answer(s, ask, 1, { behavior = "allow", updatedInput = input }, "answered", line, at)
    end
    return answer(s, ask, 1, { behavior = "deny", message = "The person denied this: " .. line }, "denied", line, at)
  end
  local when = at or now_seconds()
  -- Files the mod attached (`[attach /path]` lines) are read here: a text file's words and each file's line go in
  -- the prompt's text, and images as image blocks after it, as Claude Code's stream-json takes them.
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
  s.waiting[#s.waiting + 1] = { content = content, at = when }
  -- Behind an ask still open, the chat still waits on the person.
  if s.asks[1] == nil then s.state = "working" end
  s.error = nil
  s.note = nil
  -- A new turn: the lists show its prompt until it is summed up.
  s.summary, s.summing = nil, false
  return { BridgeState.prompt_line(s, content) }
end

--- The line that gives Claude Code a prompt that says `content`.
function BridgeState.prompt_line(s: State, content: Json.Value): string
  return encoded({ type = "user", session_id = s.session, message = { role = "user", content = content } })
end

--- The conversation as the view draws it: the messages, then the prompts Claude Code has not taken yet (marked
--- `waiting`), and when each came.
function BridgeState.shown(s: State): {Json.Value}, {integer}
  if #s.waiting == 0 then return s.messages, s.ats end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i, m in ipairs(s.messages) do
    messages[i] = m
    ats[i] = s.ats[i] or 0
  end
  for _, sent in ipairs(s.waiting) do
    messages[#messages + 1] = { role = "user", content = sent.content, waiting = true }
    ats[#ats + 1] = sent.at
  end
  return messages, ats
end

--- What the view shows of the oldest ask: {n, tool, summary, code = {lang, text}, choices = {{label, call}}, waiting =
--- how many asks wait, typing = what a typed line does}; nil where none waits.
function BridgeState.ask_view(s: State): Json.Value?
  local ask = s.asks[1]
  if ask == nil then return nil end
  local ask_of = KIND.ask
  if ask_of == nil then return nil end
  return ask_of(ask.tool, ask.input, ask.n, #(Json.array_of(ask.suggestions) or {}) > 0, #s.asks)
end

--- Takes the conversation of a Claude Code transcript (its session JSONL) into `s`: its prompts and replies in order,
--- a reply's blocks joined, a subagent's left out, each at its record's timestamp; the newest only ([`BridgeState.trim`]).
function BridgeState.load_history(s: State, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local kind = if o ~= nil then o["type"] else nil end
    local custom = if o ~= nil and kind == "custom-title" then Json.string_of(o["customTitle"]) else nil end
    if custom ~= nil and custom ~= "" then
      -- The person named the chat in Claude Code itself (its /rename).
      s.title, s.named = custom, true
    end
    if o ~= nil and (kind == "user" or kind == "assistant") and o["isSidechain"] ~= true and o["isMeta"] ~= true then
      local message = Json.object_of(o["message"])
      local stamp = Json.string_of(o["timestamp"])
      local ns = if stamp ~= nil then (Time.parse_rfc3339(stamp)) else nil end
      if message ~= nil then
        add(s, message, if ns ~= nil then ns // Clock.seconds(1) else 0 end)
        -- The context a reply was asked with: a chat started again (an upgrade, a restart) shows it before it replies.
        local used = if kind == "assistant" then context_of(message) else 0 end
        if used > 0 then s.context = used end
        -- The model line shows the last model that answered, until Claude Code's start says which it runs.
        local model = Json.string_of(message["model"])
        if kind == "assistant" and model ~= nil and model:sub(1, 1) ~= "<" then s.model = model end
      end
    end
    -- A prompt sent during a turn that steered it is kept as an attachment beside the tool result it came with.
    local attachment = if o ~= nil and kind == "attachment" then Json.object_of(o["attachment"]) else nil end
    local steered = if attachment ~= nil and attachment["type"] == "queued_command" then
      Json.string_of(attachment["prompt"]) else nil end
    if o ~= nil and steered ~= nil and o["isSidechain"] ~= true then
      local stamp = Json.string_of(o["timestamp"])
      local ns = if stamp ~= nil then (Time.parse_rfc3339(stamp)) else nil end
      add(s, { role = "user", content = steered }, if ns ~= nil then ns // Clock.seconds(1) else 0 end)
    end
  end
end

--- Takes back the prompt [`BridgeState.typed`] just added, which could not be sent.
function BridgeState.take_back(s: State)
  table.remove(s.waiting)
  if #s.waiting == 0 and s.state == "working" then s.state = "idle" end
end

return BridgeState
