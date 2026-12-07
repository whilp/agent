--- One cloud session as cosmic holds it, as steps a test drives with plain values: [`CloudState.take`] takes one
--- event of the session's Watch stream and [`CloudState.typed`] one line the person typed. Both translate into the
--- neutral chat ([`ChatState`]); `typed` returns the calls to make of the service, which the process around them
--- (`cosmic agent cloud`, [`cmd.cosmic.agent.cloud`]) makes while it feeds the stream.
---
---     local s = CloudState.new("ses_1")
---     local calls = CloudState.typed(s, "hello")
---     assert(#calls == 1 and calls[1].method == "SendMessage" and s.state == "working")

local ChatState = require("cmd.cosmic.agent.chat_state")
local type Attach = require("cmd.cosmic.agent.attach")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")

local type Event = CloudWire.Event

local record CloudState
  --- One call to make of the service: its method and request.
  record Call
    method: string
    request: CloudWire.Request
  end

  --- One cloud session as cosmic holds it: the chat and the service's ids.
  record State is ChatState.Chat
    --- The service's session id.
    mut session: string
    --- The last event's seq: a Watch again starts after it.
    mut seq: integer
    --- The number the next client message id takes.
    mut next_client: integer
    --- What makes client message ids unique across restarts of this process.
    mut nonce: string
  end
end

local type State = CloudState.State

function CloudState.new(session: string, nonce?: string): State
  return { session = session, messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, state = "idle",
    context = 0, stopping = false, running = false, asked = {}, asked_changed = false, waiting = {}, dropped = 0,
    named = false, naming = false, title_changed = false, summing = false, seq = 0, next_client = 1,
    nonce = nonce or "c" }
end

local function seconds(ms: integer): integer
  return ms // 1000
end

--- A prompt's blocks as the Messages API has them: its text alone where it is all text.
local function words_of(content?: {CloudWire.Block}): Json.Value
  local blocks: mut {Json.Value} = {}
  for _, b in ipairs(content or {}) do
    local text, data = b.text, b.data
    if data ~= nil then
      blocks[#blocks + 1] = { type = "image", source = { type = "base64", media_type = b.media_type or "image/png",
        data = data } }
    elseif text ~= nil then
      blocks[#blocks + 1] = { type = "text", text = text }
    end
  end
  local first = Json.object_of(blocks[1])
  if #blocks == 1 and first ~= nil and first["type"] == "text" then
    return Json.string_of(first["text"]) or ""
  end
  return Json.array(blocks)
end

--- Takes one event: what changed for the view ("live" for streamed words, "view" for more, "" for nothing). An
--- event already taken (its seq at or below the last) changes nothing, so a stream watched again from an older
--- seq, or one that repeats, is safe.
function CloudState.take(s: State, e: Event): string
  if e.kind == "heartbeat" then return "" end
  if e.seq <= s.seq then return "" end
  s.seq = e.seq
  local at = seconds(e.at_ms)
  local k = e.kind
  if k == "user_message" then
    ChatState.taken(s, { role = "user", content = words_of(e.content) }, at, e.client_message_id)
    return "view"
  elseif k == "turn_started" then
    s.running = true
    if s.state ~= "blocked" then s.state = "working" end
    return "view"
  elseif k == "text_delta" then
    ChatState.delta(s, e.text or "")
    return "live"
  elseif k == "assistant_text" then
    s.live = {}
    ChatState.add(s, { role = "assistant", id = e.message_id or "", content = Json.array({ { type = "text",
      text = e.text or "" } }) }, at)
    return "view"
  elseif k == "tool_call" then
    s.live = {}
    local input = Json.object_of((Json.decode(e.input_json or "{}"))) or {}
    ChatState.add(s, { role = "assistant", id = e.message_id or "", content = Json.array({ { type = "tool_use",
      id = e.call_id or "", name = e.name or "tool", input = input } }) }, at)
    return "view"
  elseif k == "tool_result" then
    ChatState.add(s, { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = e.call_id or "",
      content = e.output or "", is_error = e.is_error == true } }) }, at)
    return "view"
  elseif k == "approval_request" then
    local input = Json.object_of((Json.decode(e.input_json or "{}"))) or {}
    ChatState.asking(s, e.approval_id or "", e.tool or "tool", input, e.call_id)
    return "view"
  elseif k == "approval_resolved" then
    -- Answered here, by another client, by a policy, or by the turn's stop: the record says which.
    local word = if e.by == "interrupt" then "stopped" elseif e.decision == "allow" then "allowed" else "denied" end
    local by = e.by
    if by ~= nil and by ~= "" and by ~= "client" and by ~= "interrupt" then
      word = word .. " by " .. by
    end
    ChatState.answered(s, e.approval_id or "", word, if by ~= "interrupt" then e.message else nil end, at)
    return "view"
  elseif k == "turn_ended" then
    s.context = (e.input_tokens or 0) + (e.cache_read_tokens or 0) + (e.cache_write_tokens or 0)
    ChatState.turn_ended(s, if e.status == "failed" then e.error or "the turn failed" else nil end)
    return "view"
  elseif k == "session_updated" then
    local session = e.session
    if session ~= nil then
      if session.title ~= "" and session.title ~= s.title then
        s.title, s.named = session.title, true
      end
      if session.model ~= "" then s.model = session.model end
    end
    return "view"
  end
  return ""
end

--- A prompt's content (text, or blocks with images) as the service takes it.
local function blocks_of(content: Json.Value): {CloudWire.Block}
  if content is string then return { { text = content } } end
  local out: mut {CloudWire.Block} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local b = Json.object_of(one) or {}
    if b["type"] == "image" then
      local source = Json.object_of(b["source"]) or {}
      out[#out + 1] = { media_type = Json.string_of(source["media_type"]), data = Json.string_of(source["data"]) }
    else
      out[#out + 1] = { text = Json.string_of(b["text"]) or "" }
    end
  end
  return out
end

--- Takes one line the person typed: the calls to make of the service, from what [`ChatState.typed`] makes of
--- it. An answer waits in the view until the service says it took it (approval_resolved): another client may
--- answer first. `read` reads the files a prompt attaches ([`Attach.expand`]); its images go to the service.
function CloudState.typed(s: State, line: string, at?: integer, read?: Attach.Read): {CloudState.Call}
  local key = s.nonce .. "-" .. tostring(s.next_client)
  local intent = ChatState.typed(s, Kinds.CLOUD, line, at, read, key)
  if intent.act == "prompt" then
    s.next_client = s.next_client + 1
    -- The frontend's key where it gave one: the service then takes a prompt sent twice once.
    return { { method = "SendMessage", request = { session_id = s.session, client_message_id = intent.key or key,
      content = blocks_of((if intent.content == nil then "" else intent.content end)) } } }
  elseif intent.act == "answer" then
    local ask = assert(intent.ask)
    return { { method = "ResolveApproval", request = { session_id = s.session, approval_id = ask.id,
      decision = if intent.decision == "deny" then "deny" else "allow" end, message = intent.said } } }
  elseif intent.act == "stop" then
    return { { method = "Interrupt", request = { session_id = s.session } } }
  end
  return {}
end

return CloudState
