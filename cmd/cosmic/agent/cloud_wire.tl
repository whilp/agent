--- The messages of the invented cloud sessions API (doc/guides/cloud-sessions.proto) and its gRPC-Web framing,
--- both ways: the client ([`cmd.cosmic.agent.cloud_client`]) writes requests and reads events, the fake server
--- ([`cmd.cosmic.agent.cloud_fake`]) reads requests and writes events. Written with the wire codec
--- ([`cosmic.protobuf`]), a field at a time by its number in the .proto file.
---
---     local bytes = CloudWire.event({ seq = 3, at_ms = 5, kind = "text_delta", message_id = "m1", text = "hi" })
---     local e = assert(CloudWire.read_event(bytes))
---     assert(e.seq == 3 and e.kind == "text_delta" and e.text == "hi")

local Protobuf = require("cosmic.protobuf")

local record CloudWire
  --- One part of a prompt: text, or an image.
  record Block
    mut text?: string
    mut media_type?: string
    mut data?: string
  end

  record Session
    mut id: string
    mut title: string
    mut model: string
    --- One of [`CloudWire.STATES`]' words.
    mut state: string
    mut created_at_ms: integer
    mut updated_at_ms: integer
    mut last_seq: integer
  end

  --- One event of a session, flat: `kind` names the oneof field it carried, and the fields of that message are
  --- set (ids, text, tool, input JSON, output, decision, status, usage...).
  record Event
    mut seq: integer
    mut at_ms: integer
    mut turn_id?: string
    mut kind: string
    mut message_id?: string
    mut client_message_id?: string
    mut content?: {Block}
    mut text?: string
    mut call_id?: string
    mut name?: string
    mut input_json?: string
    mut output?: string
    mut is_error?: boolean
    mut approval_id?: string
    mut tool?: string
    --- "allow" or "deny".
    mut decision?: string
    mut message?: string
    mut by?: string
    --- "completed", "interrupted" or "failed".
    mut status?: string
    mut error?: string
    mut input_tokens?: integer
    mut output_tokens?: integer
    mut cache_read_tokens?: integer
    mut cache_write_tokens?: integer
    mut session?: Session
  end

  --- A request, flat as events are: the fields its method reads.
  record Request
    mut session_id?: string
    mut model?: string
    mut title?: string
    mut request_id?: string
    mut client_message_id?: string
    mut content?: {Block}
    mut after_seq?: integer
    mut approval_id?: string
    mut decision?: string
    mut message?: string
    mut page_size?: integer
    mut page_token?: string
  end

  --- A frame of a gRPC-Web body: a message, or the trailers (`trailers` true, `data` their text).
  record Frame
    trailers: boolean
    data: string
  end

  --- The whole frames at the start of some bytes, and the bytes after them.
  record Split
    frames: {Frame}
    rest: string
  end

  --- gRPC's status: 0 OK; `code` -1 where the call never got one (the network, HTTP, a bad body).
  record Status
    code: integer
    message: string
  end

  STATES: {integer: string}
  KINDS: {string: integer}
  SERVICE: string
end

CloudWire.SERVICE = "agentcloud.v1.Sessions"
CloudWire.STATES = { [0] = "unspecified", [1] = "idle", [2] = "running", [3] = "awaiting_approval", [4] = "failed" }

-- The Event oneof's field numbers.
CloudWire.KINDS = { user_message = 10, text_delta = 11, assistant_text = 12, tool_call = 13, tool_result = 14,
  approval_request = 15, approval_resolved = 16, turn_started = 17, turn_ended = 18, session_updated = 19,
  heartbeat = 20 }

local DECISIONS <const>: {string: integer} = { allow = 1, deny = 2 }
local DECISION_NAMES <const>: {integer: string} = { [1] = "allow", [2] = "deny" }
local STATUSES <const>: {string: integer} = { completed = 1, interrupted = 2, failed = 3 }
local STATUS_NAMES <const>: {integer: string} = { [1] = "completed", [2] = "interrupted", [3] = "failed" }

local type W = Protobuf.Writer
local type M = Protobuf.Message

local function str(w: W, n: integer, v?: string)
  if v ~= nil and v ~= "" then w:bytes(n, v) end
end

local function int(w: W, n: integer, v?: integer)
  if v ~= nil and v ~= 0 then w:int(n, v) end
end

local function state_number(word: string): integer
  for i, s in pairs(CloudWire.STATES) do
    if s == word then return i end
  end
  return 0
end

local function blocks(w: W, n: integer, content?: {CloudWire.Block})
  for _, b in ipairs(content or {}) do
    local one = Protobuf.writer()
    if b.data ~= nil then
      local image = Protobuf.writer()
      str(image, 1, b.media_type)
      str(image, 2, b.data)
      one:message(2, image)
    else
      one:bytes(1, b.text or "")
    end
    w:message(n, one)
  end
end

local function read_blocks(m: M, n: integer): {CloudWire.Block}
  local out: mut {CloudWire.Block} = {}
  local list, _ = m:repeated_message(n)
  for _, one in ipairs(list or {}) do
    if one:has(2) then
      local image = assert(one:message(2))
      out[#out + 1] = { media_type = image:bytes(1) or "", data = image:bytes(2) or "" }
    else
      out[#out + 1] = { text = one:bytes(1) or "" }
    end
  end
  return out
end

local function session_writer(s: CloudWire.Session): W
  local w = Protobuf.writer()
  str(w, 1, s.id)
  str(w, 2, s.title)
  str(w, 3, s.model)
  int(w, 4, state_number(s.state))
  int(w, 5, s.created_at_ms)
  int(w, 6, s.updated_at_ms)
  int(w, 7, s.last_seq)
  return w
end

local function read_session_message(m: M): CloudWire.Session
  return { id = m:bytes(1) or "", title = m:bytes(2) or "", model = m:bytes(3) or "",
    state = CloudWire.STATES[m:int(4) or 0] or "unspecified", created_at_ms = m:int(5) or 0,
    updated_at_ms = m:int(6) or 0, last_seq = m:int(7) or 0 }
end

--- The bytes of a Session message.
function CloudWire.session(s: CloudWire.Session): string
  return (assert(session_writer(s):encode()))
end

--- A Session message read; nil and why where the bytes are none.
function CloudWire.read_session(bytes: string): CloudWire.Session?, string
  local m, why = Protobuf.decode(bytes)
  if m == nil then return nil, why end
  return read_session_message(m), ""
end

--- The bytes of a ListSessionsResponse.
function CloudWire.sessions(list: {CloudWire.Session}, next_token?: string): string
  local w = Protobuf.writer()
  for _, s in ipairs(list) do
    w:message(1, session_writer(s))
  end
  str(w, 2, next_token)
  return (assert(w:encode()))
end

function CloudWire.read_sessions(bytes: string): {CloudWire.Session}?, string
  local m, why = Protobuf.decode(bytes)
  if m == nil then return nil, why end
  local out: mut {CloudWire.Session} = {}
  local list, _ = m:repeated_message(1)
  for _, one in ipairs(list or {}) do
    out[#out + 1] = read_session_message(one)
  end
  return out, ""
end

--- The bytes of an Event.
function CloudWire.event(e: CloudWire.Event): string
  local w = Protobuf.writer()
  int(w, 1, e.seq)
  int(w, 2, e.at_ms)
  str(w, 3, e.turn_id)
  local k = e.kind
  local body = Protobuf.writer()
  if k == "user_message" then
    str(body, 1, e.message_id)
    str(body, 2, e.client_message_id)
    blocks(body, 3, e.content)
  elseif k == "text_delta" or k == "assistant_text" then
    str(body, 1, e.message_id)
    str(body, 2, e.text)
  elseif k == "tool_call" then
    str(body, 1, e.message_id)
    str(body, 2, e.call_id)
    str(body, 3, e.name)
    str(body, 4, e.input_json)
  elseif k == "tool_result" then
    str(body, 1, e.call_id)
    str(body, 2, e.output)
    if e.is_error == true then body:bool(3, true) end
  elseif k == "approval_request" then
    str(body, 1, e.approval_id)
    str(body, 2, e.call_id)
    str(body, 3, e.tool)
    str(body, 4, e.input_json)
  elseif k == "approval_resolved" then
    str(body, 1, e.approval_id)
    int(body, 2, DECISIONS[e.decision or ""])
    str(body, 3, e.message)
    str(body, 4, e.by)
  elseif k == "turn_ended" then
    int(body, 1, STATUSES[e.status or ""])
    str(body, 2, e.error)
    local usage = Protobuf.writer()
    int(usage, 1, e.input_tokens)
    int(usage, 2, e.output_tokens)
    int(usage, 3, e.cache_read_tokens)
    int(usage, 4, e.cache_write_tokens)
    body:message(3, usage)
  elseif k == "session_updated" then
    local s = e.session
    if s ~= nil then body:message(1, session_writer(s)) end
  end
  w:message(assert(CloudWire.KINDS[k], "cloud: no event kind " .. k), body)
  return (assert(w:encode()))
end

--- An Event read; nil and why where the bytes are none. One of a kind this client does not know (a newer
--- server's) is of kind "unknown".
function CloudWire.read_event(bytes: string): CloudWire.Event?, string
  local m, why = Protobuf.decode(bytes)
  if m == nil then return nil, why end
  local kind: string? = nil
  for name, n in pairs(CloudWire.KINDS) do
    if m:has(n) then kind = name end
  end
  -- A kind a newer server sends: kept as "unknown", so the stream goes on and its seq is still counted.
  if kind == nil then
    return { seq = m:int(1) or 0, at_ms = m:int(2) or 0, kind = "unknown" }, ""
  end
  local b = assert(m:message(CloudWire.KINDS[kind]!))
  local e: CloudWire.Event = { seq = m:int(1) or 0, at_ms = m:int(2) or 0, turn_id = m:bytes(3), kind = kind }
  if kind == "user_message" then
    e.message_id, e.client_message_id, e.content = b:bytes(1), b:bytes(2), read_blocks(b, 3)
  elseif kind == "text_delta" or kind == "assistant_text" then
    e.message_id, e.text = b:bytes(1), b:bytes(2) or ""
  elseif kind == "tool_call" then
    e.message_id, e.call_id, e.name, e.input_json = b:bytes(1), b:bytes(2), b:bytes(3), b:bytes(4)
  elseif kind == "tool_result" then
    e.call_id, e.output, e.is_error = b:bytes(1), b:bytes(2) or "", b:bool(3) == true
  elseif kind == "approval_request" then
    e.approval_id, e.call_id, e.tool, e.input_json = b:bytes(1), b:bytes(2), b:bytes(3), b:bytes(4)
  elseif kind == "approval_resolved" then
    e.approval_id, e.decision, e.message, e.by = b:bytes(1), DECISION_NAMES[b:int(2) or 0], b:bytes(3), b:bytes(4)
  elseif kind == "turn_ended" then
    e.status, e.error = STATUS_NAMES[b:int(1) or 0] or "completed", b:bytes(2)
    local usage = assert(b:message(3))
    e.input_tokens, e.output_tokens = usage:int(1) or 0, usage:int(2) or 0
    e.cache_read_tokens, e.cache_write_tokens = usage:int(3) or 0, usage:int(4) or 0
  elseif kind == "session_updated" then
    if b:has(1) then e.session = read_session_message((assert(b:message(1)))) end
  end
  return e, ""
end

--- The bytes of the request `method` takes, with `r`'s fields.
function CloudWire.request(method: string, r: CloudWire.Request): string
  local w = Protobuf.writer()
  if method == "CreateSession" then
    str(w, 1, r.model)
    str(w, 2, r.title)
    str(w, 3, r.request_id)
  elseif method == "GetSession" or method == "Interrupt" then
    str(w, 1, r.session_id)
  elseif method == "ListSessions" then
    int(w, 1, r.page_size)
    str(w, 2, r.page_token)
  elseif method == "SendMessage" then
    str(w, 1, r.session_id)
    str(w, 2, r.client_message_id)
    blocks(w, 3, r.content)
  elseif method == "Watch" then
    str(w, 1, r.session_id)
    int(w, 2, r.after_seq)
  elseif method == "ResolveApproval" then
    str(w, 1, r.session_id)
    str(w, 2, r.approval_id)
    int(w, 3, DECISIONS[r.decision or ""])
    str(w, 4, r.message)
  else
    error("cloud: no method " .. method)
  end
  return (assert(w:encode()))
end

--- The request of `method` read back; nil and why where the bytes are none.
function CloudWire.read_request(method: string, bytes: string): CloudWire.Request?, string
  local m, why = Protobuf.decode(bytes)
  if m == nil then return nil, why end
  if method == "CreateSession" then
    return { model = m:bytes(1), title = m:bytes(2), request_id = m:bytes(3) }, ""
  elseif method == "GetSession" or method == "Interrupt" then
    return { session_id = m:bytes(1) }, ""
  elseif method == "ListSessions" then
    return { page_size = m:int(1), page_token = m:bytes(2) }, ""
  elseif method == "SendMessage" then
    return { session_id = m:bytes(1), client_message_id = m:bytes(2), content = read_blocks(m, 3) }, ""
  elseif method == "Watch" then
    return { session_id = m:bytes(1), after_seq = m:int(2) or 0 }, ""
  elseif method == "ResolveApproval" then
    return { session_id = m:bytes(1), approval_id = m:bytes(2), decision = DECISION_NAMES[m:int(3) or 0],
      message = m:bytes(4) }, ""
  end
  return nil, "cloud: no method " .. method
end

--- One gRPC-Web frame around `data`: a message, or the trailers where `trailers`.
---
---     assert(CloudWire.frame("ab") == "\0\0\0\0\2ab")
function CloudWire.frame(data: string, trailers?: boolean): string
  return (if trailers == true then "\128" else "\0" end) .. string.pack(">I4", #data) .. data
end

--- The trailers frame that ends a body with `status`.
function CloudWire.trailers(status: CloudWire.Status): string
  local text = "grpc-status:" .. tostring(status.code) .. "\r\n"
  if status.message ~= "" then text = text .. "grpc-message:" .. status.message .. "\r\n" end
  return CloudWire.frame(text, true)
end

--- The whole frames at the start of `held`, and the bytes after them (a frame not yet whole). A frame longer
--- than `most` bytes is refused: nil and why.
---
---     local split = assert(CloudWire.frames(CloudWire.frame("x") .. "\0\0", 100))
---     assert(#split.frames == 1 and split.frames[1].data == "x" and split.rest == "\0\0")
function CloudWire.frames(held: string, most: integer): CloudWire.Split?, string
  local out: mut {CloudWire.Frame} = {}
  local at = 1
  while #held - at + 1 >= 5 do
    local flags = held:byte(at) or 0
    local b1, b2, b3, b4 = held:byte(at + 1, at + 4)
    local n = (((b1 or 0) << 24) | ((b2 or 0) << 16) | ((b3 or 0) << 8) | (b4 or 0))
    if n > most then
      return nil, "cloud: a frame longer than " .. tostring(most) .. " (" .. tostring(n) .. ")"
    end
    if #held - at + 1 < 5 + n then break end
    out[#out + 1] = { trailers = flags & 0x80 ~= 0, data = held:sub(at + 5, at + 4 + n) }
    at = at + 5 + n
  end
  return { frames = out, rest = held:sub(at) }, ""
end

--- The status trailers (or headers) say: grpc-status and grpc-message, by lowercased name.
function CloudWire.status_of(fields: {string: string}): CloudWire.Status?
  local code = math.tointeger(tonumber(fields["grpc-status"] or ""))
  if code == nil then return nil end
  return { code = code, message = fields["grpc-message"] or "" }
end

--- The fields of a trailers frame's text: "name:value" lines, names lowercased.
function CloudWire.trailer_fields(text: string): {string: string}
  local out: mut {string: string} = {}
  for line in text:gmatch("[^\r\n]+") do
    local name, value = line:match("^%s*([^:]+):%s*(.-)%s*$")
    if name ~= nil and value ~= nil then out[name:lower()] = value end
  end
  return out
end

return CloudWire
