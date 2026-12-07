--- One Claude Code chat as cosmic holds it, as steps a test drives with lines: [`BridgeState.take`] takes one line
--- Claude Code wrote and [`BridgeState.typed`] one line the person typed; each returns the lines to write to Claude
--- Code. Both translate into the neutral chat ([`ChatState`]); the process around them, which reads and writes
--- those lines, is `cosmic agent bridge` ([`Bridge.chat`]).
---
---     local s = BridgeState.new("2f1c0e7a-0000-4000-8000-000000000000")
---     local out = BridgeState.typed(s, "hello")
---     assert(#out == 1 and s.state == "working")

local ChatState = require("cmd.cosmic.agent.chat_state")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Json = require("cosmic.json")
local Rand = require("cosmic.rand")
local Time = require("cosmic.time")
local Attach = require("cmd.cosmic.agent.attach")

local record BridgeState
  --- One Claude Code chat as cosmic holds it: the chat ([`ChatState.Chat`]) and Claude Code's own ids.
  record State is ChatState.Chat
    --- Claude Code's session id.
    mut session: string
    --- The id of the request the next control request of cosmic's own takes.
    mut next_request: integer
  end
end

local KIND <const> = Kinds.BRIDGE

local type State = BridgeState.State

--- A new chat of Claude Code session `session`, with no messages.
--- `message` (a user turn's), marked as Claude Code's own words, not the person's ([`ChatState.add`]).
local function meta_of(message: {string: Json.Value}): {string: Json.Value}
  local meta: mut {string: Json.Value} = { role = "user", meta = true }
  local content = message["content"]
  if content ~= nil then meta["content"] = content end
  return meta
end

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

--- The tokens a reply `message` was asked with (its `usage`: the input, read from the cache and written to it); 0
--- where it says none.
local function context_of(message: {string: Json.Value}): integer
  local usage = Json.object_of(message["usage"]) or {}
  return (Json.integer_of(usage["input_tokens"]) or 0) + (Json.integer_of(usage["cache_read_input_tokens"]) or 0) +
    (Json.integer_of(usage["cache_creation_input_tokens"]) or 0)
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
        ChatState.delta(s, text)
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
    -- Claude Code's own words in a user turn (a skill's instructions after its call), not a prompt the person sent.
    if kind == "user" and (o["isSynthetic"] == true or o["isMeta"] == true) then
      ChatState.add(s, meta_of(message), when)
      return {}, "view"
    end
    if o["isReplay"] == true then
      -- A prompt sent again under a uuid Claude Code has (a new Claude Code given the prompts an earlier one may
      -- have taken): it echoes it and runs nothing, so nothing changes here either.
      local uuid = Json.string_of(o["uuid"])
      if uuid ~= nil and not BridgeState.waits(s, uuid) then return {}, "" end
      -- A prompt sent, as Claude Code takes it: here it joins the conversation, and a turn runs.
      ChatState.taken(s, message, when, nil, uuid)
      return {}, "view"
    end
    ChatState.add(s, message, when)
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
    ChatState.asking(s, id, tool, input, Json.string_of(request["tool_use_id"]), request["permission_suggestions"])
    return {}, "view"
  elseif kind == "control_cancel_request" then
    ChatState.withdrawn(s, Json.string_of(o["request_id"]) or "")
    return {}, "view"
  elseif kind == "result" then
    -- One turn ended; a prompt Claude Code has not taken yet starts the next, so the chat stays working until none
    -- is left. A stop ends this turn alone: Claude Code runs those prompts all the same.
    ChatState.turn_ended(s, if o["is_error"] == true then
      Json.string_of(o["result"]) or Json.string_of(o["subtype"]) or "the turn failed" else nil end)
    return {}, "view"
  end
  return {}, ""
end

--- Takes one line the person typed (a frontend sends each): the lines to write to Claude Code, from what
--- [`ChatState.typed`] makes of it. An answer goes as a control response, and is kept at once; /stop denies each ask
--- and interrupts the turn; a prompt goes as a user message.
function BridgeState.typed(s: State, line: string, at?: integer, read?: Attach.Read): {string}
  local intent = ChatState.typed(s, KIND, line, at, read)
  if intent.act == "prompt" then
    -- Under a uuid of its own: Claude Code runs a prompt it has under that uuid only once, in this process or a new
    -- one on the session.
    local sent = s.waiting[#s.waiting]
    local id, _ = Rand.uuid()
    if sent ~= nil and id ~= nil then sent.uuid = id end
    return { BridgeState.prompt_line(s, (if intent.content == nil then "" else intent.content end), id) }
  elseif intent.act == "answer" then
    local ask = assert(intent.ask)
    local decision = intent.decision or "deny"
    local response: mut {string: Json.Value}
    if decision == "deny" then
      response = { behavior = "deny", message = intent.message or "The person denied this." }
    else
      response = { behavior = "allow", updatedInput = intent.input or ask.input }
      if decision == "always" and ask.suggestions ~= nil then
        response["updatedPermissions"] = ask.suggestions
      end
    end
    ChatState.answered(s, ask.id, ChatState.WORDS[decision] or decision, intent.said, at)
    return { control_response(ask.id, response) }
  elseif intent.act == "stop" then
    -- Claude Code waits for an answer to each permission it asked for, so each is denied first, stopping the turn.
    local out: mut {string} = {}
    for _, ask in ipairs(intent.asks or {}) do
      ChatState.answered(s, ask.id, "stopped", nil, at)
      out[#out + 1] = control_response(ask.id, { behavior = "deny", message = "The person stopped the turn.",
        interrupt = true })
    end
    -- The note answered() put away says the stop again.
    if s.stopping then s.note = ChatView.STOPPING end
    local id = "cosmic-" .. tostring(s.next_request)
    s.next_request = s.next_request + 1
    out[#out + 1] = encoded({ type = "control_request", request_id = id, request = { subtype = "interrupt" } })
    return out
  end
  return {}
end

--- The line that gives Claude Code a prompt that says `content`.
function BridgeState.prompt_line(s: State, content: Json.Value, uuid?: string): string
  local line: mut {string: Json.Value} = { type = "user", session_id = s.session, message = { role = "user",
    content = content } }
  if uuid ~= nil then line["uuid"] = uuid end
  return encoded(line)
end

--- Whether a prompt waits under `uuid`.
function BridgeState.waits(s: State, uuid: string): boolean
  for _, sent in ipairs(s.waiting) do
    if sent.uuid == uuid then return true end
  end
  return false
end

--- The prompts to send a new Claude Code (`transcript`: its session's JSONL as it is now): those waiting that the
--- transcript lacks. One it holds, by its uuid, an earlier Claude Code took and the chat never heard of: it joins
--- the conversation and is not sent again.
---
---     local s = BridgeState.new("s1")
---     local _ = BridgeState.typed(s, "one")
---     local _ = BridgeState.typed(s, "two")
---     local taken = '{"type":"user","uuid":"' .. s.waiting[1]!.uuid .. '"}'
---     local again = BridgeState.again(s, taken)
---     assert(#again == 1 and #s.messages == 1 and #s.waiting == 1)
function BridgeState.again(s: State, transcript: string): {string}
  local out: mut {string} = {}
  local left: mut {ChatState.Prompt} = {}
  for _, sent in ipairs(s.waiting) do
    local uuid = sent.uuid
    if uuid ~= nil and transcript:find('"uuid":"' .. uuid .. '"', 1, true) ~= nil then
      ChatState.add(s, { role = "user", content = sent.content }, sent.at)
    else
      left[#left + 1] = sent
      out[#out + 1] = BridgeState.prompt_line(s, sent.content, uuid)
    end
  end
  s.waiting = left
  return out
end

--- Takes the conversation of a Claude Code transcript (its session JSONL) into `s`: its prompts and replies in order,
--- a reply's blocks joined, a subagent's left out, each at its record's timestamp; the newest only ([`ChatState.trim`]).
function BridgeState.load_history(s: State, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local kind = if o ~= nil then o["type"] else nil end
    local custom = if o ~= nil and kind == "custom-title" then Json.string_of(o["customTitle"]) else nil end
    if custom ~= nil and custom ~= "" then
      -- The person named the chat in Claude Code itself (its /rename).
      s.title, s.named = custom, true
    end
    -- Claude Code's own words in a user turn are left out, but for those a call brought (a skill's instructions),
    -- which show under it.
    local brought = o ~= nil and o["isMeta"] == true and o["sourceToolUseID"] ~= nil
    if o ~= nil and (kind == "user" or kind == "assistant") and o["isSidechain"] ~= true and (o["isMeta"] ~= true or brought) then
      local message = Json.object_of(o["message"])
      if message ~= nil and brought then
        message = meta_of(message)
      end
      local stamp = Json.string_of(o["timestamp"])
      local ns = if stamp ~= nil then (Time.parse_rfc3339(stamp)) else nil end
      if message ~= nil then
        ChatState.add(s, message, if ns ~= nil then ns // Clock.seconds(1) else 0 end)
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
      ChatState.add(s, { role = "user", content = steered }, if ns ~= nil then ns // Clock.seconds(1) else 0 end)
    end
  end
end

return BridgeState
