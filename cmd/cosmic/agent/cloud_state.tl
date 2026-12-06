--- One cloud session as cosmic holds it, as steps a test drives with plain values: [`CloudState.take`] takes one
--- event of the session's Watch stream and [`CloudState.typed`] one line the person typed. `typed` returns the
--- calls to make of the service; the process around them (`cosmic agent cloud`, [`cmd.cosmic.agent.cloud`]) makes
--- them and feeds the stream. The conversation is kept as the Messages API has it, which the view is built from.
---
---     local s = CloudState.new("ses_1")
---     local calls = CloudState.typed(s, "hello")
---     assert(#calls == 1 and calls[1].method == "SendMessage" and s.state == "working")

local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Defaults = require("cmd.cosmic.agent.defaults")
local Json = require("cosmic.json")
local Login = require("cmd.cosmic.agent.login")
local Name = require("cmd.cosmic.agent.name")

local type Event = CloudWire.Event

local record CloudState
  --- An approval the agent waits for.
  record Ask
    n: integer
    approval: string
    call: string
    tool: string
    input: {string: Json.Value}
  end

  --- A prompt sent and not yet echoed back (user_message), by the id the client gave it.
  record Sent
    client: string
    text: string
    at: integer
  end

  --- One call to make of the service: its method and request.
  record Call
    method: string
    request: CloudWire.Request
  end

  record State
    --- The service's session id.
    mut session: string
    mut messages: mut {Json.Value}
    mut ats: mut {integer}
    mut live: mut {string}
    mut asks: mut {Ask}
    mut next_ask: integer
    --- idle, working, blocked, error or ended.
    mut state: string
    mut error?: string
    mut note?: string
    mut model?: string
    mut title?: string
    mut context: integer
    --- The last event's seq: a Watch again starts after it.
    mut seq: integer
    mut waiting: mut {Sent}
    mut asked: mut {string: Json.Value}
    --- The number the next client message id takes.
    mut next_client: integer
    --- What makes client message ids unique across restarts of this process.
    mut nonce: string
    mut stopping: boolean
    mut login?: function(line: string): string
  end
end

local type State = CloudState.State

function CloudState.new(session: string, nonce?: string): State
  return { session = session, messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, state = "idle",
    context = 0, seq = 0, waiting = {}, asked = {}, next_client = 1, nonce = nonce or "c", stopping = false }
end

local function seconds(ms: integer): integer
  return ms // 1000
end

-- Adds a block to the assistant message `id`, joining it to the last message where that is the same reply.
local function add_block(s: State, id: string, block: Json.Value, at: integer)
  local last = Json.object_of(s.messages[#s.messages])
  if last ~= nil and last["role"] == "assistant" and Json.string_of(last["id"]) == id then
    local joined: mut {Json.Value} = {}
    for _, b in ipairs(Json.array_of(last["content"]) or {}) do
      joined[#joined + 1] = b
    end
    joined[#joined + 1] = block
    local merged: Json.Value = { role = "assistant", id = id, content = Json.array(joined) }
    table.remove(s.messages)
    s.messages[#s.messages + 1] = merged
    return
  end
  local first: Json.Value = { role = "assistant", id = id, content = Json.array({ block }) }
  s.messages[#s.messages + 1] = first
  s.ats[#s.ats + 1] = at
end

local function user(s: State, content: Json.Value, at: integer)
  s.messages[#s.messages + 1] = { role = "user", content = content }
  s.ats[#s.ats + 1] = at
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
    local text: mut {string} = {}
    for _, b in ipairs(e.content or {}) do
      local t = b.text
      if t ~= nil then text[#text + 1] = t end
    end
    for i, sent in ipairs(s.waiting) do
      if sent.client == e.client_message_id then
        table.remove(s.waiting, i)
        break
      end
    end
    user(s, table.concat(text, "\n"), at)
    return "view"
  elseif k == "turn_started" then
    s.state = if #s.asks > 0 then "blocked" else "working" end
    if s.note == ChatView.STOPPED then s.note = nil end
    return "view"
  elseif k == "text_delta" then
    s.live[#s.live + 1] = e.text or ""
    return "live"
  elseif k == "assistant_text" then
    s.live = {}
    add_block(s, e.message_id or "", { type = "text", text = e.text or "" }, at)
    return "view"
  elseif k == "tool_call" then
    s.live = {}
    local input = Json.object_of((Json.decode(e.input_json or "{}"))) or {}
    add_block(s, e.message_id or "", { type = "tool_use", id = e.call_id or "", name = e.name or "tool",
      input = input }, at)
    return "view"
  elseif k == "tool_result" then
    user(s, Json.array({ { type = "tool_result", tool_use_id = e.call_id or "", content = e.output or "",
      is_error = e.is_error == true } }), at)
    return "view"
  elseif k == "approval_request" then
    local input = Json.object_of((Json.decode(e.input_json or "{}"))) or {}
    s.asks[#s.asks + 1] = { n = s.next_ask, approval = e.approval_id or "", call = e.call_id or "",
      tool = e.tool or "tool", input = input }
    s.next_ask = s.next_ask + 1
    s.state = "blocked"
    return "view"
  elseif k == "approval_resolved" then
    for i, ask in ipairs(s.asks) do
      if ask.approval == e.approval_id then
        table.remove(s.asks, i)
        -- Answered here, by another client, or by a policy: the record says which.
        local word = if e.decision == "allow" then "allowed" else "denied" end
        if e.by == "interrupt" then word = "stopped" end
        local kept: mut {string: Json.Value} = { answer = word, at = at }
        local said = e.message
        if said ~= nil and said ~= "" and e.by ~= "interrupt" then kept["said"] = said end
        s.asked[ask.call] = kept
        break
      end
    end
    if #s.asks == 0 and s.state == "blocked" then s.state = "working" end
    return "view"
  elseif k == "turn_ended" then
    s.live = {}
    s.asks = {}
    s.context = (e.input_tokens or 0) + (e.cache_read_tokens or 0) + (e.cache_write_tokens or 0)
    if e.status == "interrupted" then
      s.stopping = false
      s.error = nil
      s.note = ChatView.STOPPED
    elseif e.status == "failed" then
      s.error = e.error or "the turn failed"
    else
      s.error = nil
    end
    s.state = if #s.waiting > 0 then "working" elseif s.error ~= nil then "error" else "idle" end
    return "view"
  elseif k == "session_updated" then
    local session = e.session
    if session ~= nil then
      if session.title ~= "" then s.title = session.title end
      if session.model ~= "" then s.model = session.model end
    end
    return "view"
  end
  return ""
end

local function ask_at(s: State, n?: integer): integer
  for i, ask in ipairs(s.asks) do
    if n == nil or ask.n == n then return i end
  end
  return 0
end

local function resolve(s: State, ask: CloudState.Ask, decision: string, message?: string): {CloudState.Call}
  s.note = nil
  -- The ask stays until the service says it is resolved (approval_resolved): another client may have answered it.
  return { { method = "ResolveApproval", request = { session_id = s.session, approval_id = ask.approval,
    decision = decision, message = message } } }
end

--- Takes one line the person typed: the calls to make of the service. /allow and /deny [why] answer the ask
--- they number, or the oldest; /stop interrupts the turn; /rename names the chat, here alone (the API has no
--- rename); any other line denies the oldest ask with it as the reason where one waits, else is a prompt.
function CloudState.typed(s: State, line: string, at?: integer): {CloudState.Call}
  line = line:match("^%s*(/.-)%s*$") or line
  if Login.is(line) or Defaults.is(line) then
    local keep = s.login
    s.note = if keep ~= nil then keep(line) else "/login keeps cosmic's keys" end
    return {}
  end
  local name = Name.rename(line)
  if name ~= nil then
    if name == "" then s.note = Name.RENAME_HINT else s.title, s.note = name, nil end
    return {}
  end
  local word, rest = line:match("^(/%a+)%s*(.-)%s*$")
  if word == "/allow" or word == "/deny" then
    local number, more = (rest or ""):match("^(%d*)%s*(.-)$")
    local i = ask_at(s, math.tointeger(tonumber(number or "")))
    local ask = s.asks[i]
    if ask == nil then
      s.note = "nothing waits for " .. word
      return {}
    end
    if word == "/deny" then return resolve(s, ask, "deny", if more ~= "" then more else nil end) end
    return resolve(s, ask, "allow")
  elseif word == "/stop" then
    if s.state == "working" or s.state == "blocked" then
      s.stopping = true
      s.note = ChatView.STOPPING
    end
    return { { method = "Interrupt", request = { session_id = s.session } } }
  end
  local waiting = s.asks[1]
  if waiting ~= nil then return resolve(s, waiting, "deny", line) end
  local client = s.nonce .. "-" .. tostring(s.next_client)
  s.next_client = s.next_client + 1
  local sent: CloudState.Sent = { client = client, text = line, at = at or Clock.now_ns() // Clock.seconds(1) }
  s.waiting[#s.waiting + 1] = sent
  s.state = "working"
  s.error, s.note = nil, nil
  return { { method = "SendMessage", request = { session_id = s.session, client_message_id = client,
    content = { { text = line } } } } }
end

--- The conversation as the view draws it: the messages, then the prompts the service has not echoed yet.
function CloudState.shown(s: State): {Json.Value}, {integer}
  if #s.waiting == 0 then return s.messages, s.ats end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i, m in ipairs(s.messages) do
    messages[i] = m
    ats[i] = s.ats[i] or 0
  end
  for _, sent in ipairs(s.waiting) do
    messages[#messages + 1] = { role = "user", content = sent.text, waiting = true }
    ats[#ats + 1] = sent.at
  end
  return messages, ats
end

return CloudState
