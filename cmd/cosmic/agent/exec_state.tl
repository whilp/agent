--- One exec session as cosmic holds it, as steps a test drives with plain values: [`ExecState.take`] takes one
--- event of the program's Watch and [`ExecState.typed`] one line the person typed (doc/guides/exec-wire.md). Both
--- translate into the neutral chat ([`ChatState`]); `typed` returns the calls to send the program, which the process
--- around them (`cosmic agent exec`, [`cmd.cosmic.agent.exec`]) writes while it reads the events.
---
---     local s = ExecState.new("ses_1")
---     local calls = ExecState.typed(s, "hello")
---     assert(#calls == 1 and calls[1].method == "SendMessage" and s.state == "working")

local ChatState = require("cmd.cosmic.agent.chat_state")
local Clock = require("cosmic.clock")
local type Attach = require("cmd.cosmic.agent.attach")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")

local type Object = {string: Json.Value}

local record ExecState
  --- One call to send the program: its method and params.
  record Call
    method: string
    params: Object
  end

  --- One exec session as cosmic holds it: the chat and the program's ids.
  record State is ChatState.Chat
    --- The program's session id; "" until the first link makes it.
    mut session: string
    --- The last cursor taken: the next Watch starts after it.
    mut cursor: string
    --- The number the next client message id takes.
    mut next_client: integer
    --- What makes client message ids unique across restarts of this process.
    mut nonce: string
  end
end

local type State = ExecState.State

function ExecState.new(session: string, nonce?: string): State
  return { session = session, messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, state = "idle",
    context = 0, stopping = false, running = false, asked = {}, asked_changed = false, waiting = {}, dropped = 0,
    named = false, naming = false, title_changed = false, summing = false, cursor = "", next_client = 1,
    nonce = nonce or "c" }
end

local function text_of(e: Object, field: string): string?
  return Json.string_of(e[field])
end

local function count_of(e: Object, field: string): integer
  return Json.integer_of(e[field]) or 0
end

--- A prompt's blocks as the Messages API has them: its text alone where it is all text.
local function words_of(content?: Json.Value): Json.Value
  local blocks: mut {Json.Value} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local b = Json.object_of(one) or {}
    local text, data = text_of(b, "text"), text_of(b, "data")
    if data ~= nil then
      blocks[#blocks + 1] = { type = "image", source = { type = "base64",
        media_type = text_of(b, "media_type") or "image/png", data = data } }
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

--- Takes one event: what changed for the view ("live" for streamed words, "view" for more, "" for nothing). Its
--- cursor, where it has one, is where the next Watch starts.
function ExecState.take(s: State, e: Object): string
  local cursor = text_of(e, "cursor")
  if cursor ~= nil and cursor ~= "" then s.cursor = cursor end
  local at = count_of(e, "at_ms") // 1000
  if at <= 0 then at = Clock.now_ns() // Clock.seconds(1) end
  local k = text_of(e, "kind")
  if k == "user_message" then
    ChatState.taken(s, { role = "user", content = words_of(e["content"]) }, at, text_of(e, "client_message_id"))
    return "view"
  elseif k == "turn_started" then
    s.running = true
    if s.state ~= "blocked" then s.state = "working" end
    return "view"
  elseif k == "text_delta" then
    ChatState.delta(s, text_of(e, "text") or "")
    return "live"
  elseif k == "assistant_text" then
    s.live = {}
    ChatState.add(s, { role = "assistant", id = text_of(e, "message_id") or "", content = Json.array({ {
      type = "text", text = text_of(e, "text") or "" } }) }, at)
    return "view"
  elseif k == "tool_call" then
    s.live = {}
    ChatState.add(s, { role = "assistant", id = text_of(e, "message_id") or "", content = Json.array({ {
      type = "tool_use", id = text_of(e, "call_id") or "", name = text_of(e, "name") or "tool",
      input = Json.object_of(e["input"]) or {} } }) }, at)
    return "view"
  elseif k == "tool_result" then
    ChatState.add(s, { role = "user", content = Json.array({ { type = "tool_result",
      tool_use_id = text_of(e, "call_id") or "", content = text_of(e, "output") or "",
      is_error = Json.boolean_of(e["is_error"]) == true } }) }, at)
    return "view"
  elseif k == "approval_request" then
    -- A new link's program tells of the asks still open again: one already open is the same ask.
    local id = text_of(e, "approval_id") or ""
    for _, ask in ipairs(s.asks) do
      if id ~= "" and ask.id == id then return "" end
    end
    ChatState.asking(s, id, text_of(e, "tool") or "tool", Json.object_of(e["input"]) or {}, text_of(e, "call_id"))
    return "view"
  elseif k == "approval_resolved" then
    -- Answered here, by another client, by a policy, or by the turn's stop: the event says which.
    local decision = text_of(e, "decision")
    local by = text_of(e, "by")
    local word = if by == "interrupt" then "stopped" else ChatState.WORDS[decision or "deny"] or "denied" end
    if by ~= nil and by ~= "" and by ~= "client" and by ~= "interrupt" then
      word = word .. " by " .. by
    end
    ChatState.answered(s, text_of(e, "approval_id") or "", word,
      if by ~= "interrupt" then text_of(e, "message") else nil end, at)
    return "view"
  elseif k == "turn_ended" then
    s.context = count_of(e, "input_tokens") + count_of(e, "cache_read_tokens") + count_of(e, "cache_write_tokens")
    ChatState.turn_ended(s, if text_of(e, "status") == "failed" then text_of(e, "error") or "the turn failed"
      else nil end)
    return "view"
  elseif k == "session_updated" then
    local session = Json.object_of(e["session"]) or {}
    local title, model = text_of(session, "title") or "", text_of(session, "model") or ""
    if title ~= "" and title ~= s.title then
      s.title, s.named = title, true
    end
    if model ~= "" then s.model = model end
    return "view"
  end
  -- thinking, and kinds this cosmic does not know: the view shows none of them.
  return ""
end

--- A prompt's content (text, or blocks with images) as the wire's blocks.
local function blocks_of(content: Json.Value): Json.Value
  if content is string then return Json.array({ { text = content } }) end
  local out: mut {Json.Value} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local b = Json.object_of(one) or {}
    if b["type"] == "image" then
      local source = Json.object_of(b["source"]) or {}
      out[#out + 1] = { media_type = Json.string_of(source["media_type"]) or "image/png",
        data = Json.string_of(source["data"]) or "" }
    else
      out[#out + 1] = { text = Json.string_of(b["text"]) or "" }
    end
  end
  return Json.array(out)
end

--- Takes one line the person typed: the calls to send the program, from what [`ChatState.typed`] makes of it. An
--- answer waits in the view until the program says it was taken (approval_resolved): another client may answer
--- first. `read` reads the files a prompt attaches ([`Attach.expand`]); its images go to the program.
function ExecState.typed(s: State, line: string, at?: integer, read?: Attach.Read): {ExecState.Call}
  local key = s.nonce .. "-" .. tostring(s.next_client)
  local intent = ChatState.typed(s, Kinds.EXEC, line, at, read, key)
  if intent.act == "prompt" then
    s.next_client = s.next_client + 1
    -- The frontend's key where it gave one: the program then takes a prompt sent twice once.
    return { { method = "SendMessage", params = { session_id = s.session, client_message_id = intent.key or key,
      content = blocks_of((if intent.content == nil then "" else intent.content end)) } } }
  elseif intent.act == "answer" then
    local ask = assert(intent.ask)
    local decision = intent.decision
    local params: mut {string: Json.Value} = { session_id = s.session, approval_id = ask.id }
    if decision == "answer" then
      params["decision"] = "answer"
      params["answers"] = Json.object_of((intent.input or {})["answers"]) or {}
    elseif decision == "deny" then
      params["decision"] = "deny"
      params["message"] = intent.said or intent.message or ""
    else
      params["decision"] = "allow"
    end
    return { { method = "ResolveApproval", params = params } }
  elseif intent.act == "stop" then
    return { { method = "Interrupt", params = { session_id = s.session } } }
  end
  return {}
end

return ExecState
