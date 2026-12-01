--- The stand-in model API of a replay run (`cosmic eval run --replay`): an Anthropic Messages endpoint at a loopback
--- port that answers each turn's request with the next assistant message of a recorded transcript, so a task runs
--- through the whole harness (the checker, the worker, the sandbox, Host) with no model and no cost. A request with
--- no tools (the session's namer) gets a fixed short reply and takes no message from the transcript. Once the
--- transcript's messages are spent, each request gets a closing text, so a harness that asks more than the recording
--- did ends its turn rather than waits.
---
--- A transcript is what a run wrote, one JSON event a line (`cosmic agent rpc`'s events): the messages whose role is
--- "assistant" are replayed, in order.
---
---     local wire = StandIn.sse({ role = "assistant", content = { { type = "text", text = "hi" } } })
---     assert(wire:find("event: message_stop", 1, true) ~= nil)

local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Net = require("cosmic.net")
local Server = require("cosmic.http.server")
local Stream = require("cosmic.stream")

local record StandIn
  --- What a request past the recording is answered with.
  SPENT: string
end

StandIn.SPENT = "(the replay has no more recorded replies)"

local NONE <const>: {string: Json.Value} = {}

--- The assistant messages of transcript `text`, in order.
function StandIn.replies(text: string): {{string: Json.Value}}
  local out: mut {{string: Json.Value}} = {}
  for line in text:gmatch("[^\n]+") do
    local event, _ = Json.decode_object(line)
    local message = if event ~= nil and event["type"] == "message" then Json.object_of(event["message"]) else nil end
    if message ~= nil and message["role"] == "assistant" then out[#out + 1] = message end
  end
  return out
end

--- `message` as a whole reply of the API: an id, a model, a stop reason (tool_use where it calls a tool) and usage.
function StandIn.whole(message: {string: Json.Value}, n: integer): {string: Json.Value}
  local content = Json.array_of(message["content"]) or {}
  local stop = "end_turn"
  for _, one in ipairs(content) do
    local block = Json.object_of(one)
    if block ~= nil and block["type"] == "tool_use" then stop = "tool_use" end
  end
  return { id = "msg_replay_" .. tostring(n), type = "message", role = "assistant", model = "replay",
    content = Json.array(content), stop_reason = stop, usage = { input_tokens = 0, output_tokens = 0 } }
end

--- `message` as the server-sent events of a streamed reply.
function StandIn.sse(message: {string: Json.Value}): string
  local m = StandIn.whole(message, 0)
  local events: mut {Json.Value} = {}
  local start: {string: Json.Value} = { id = m["id"]!, type = "message", role = "assistant", model = m["model"]!,
    content = Json.array({}), usage = { input_tokens = 0 } }
  events[#events + 1] = { type = "message_start", message = start }
  for i, item in ipairs(Json.array_of(m["content"]) or {}) do
    local block = Json.object_of(item) or {}
    local index = i - 1
    local first: mut {string: Json.Value} = {}
    for k, v in pairs(block) do
      first[k] = v
    end
    local delta: Json.Value? = nil
    local kind = block["type"]
    if kind == "text" then
      first["text"] = ""
      delta = { type = "text_delta", text = Json.string_of(block["text"]) or "" }
    elseif kind == "tool_use" then
      first["input"] = NONE
      local input = block["input"]
      delta = { type = "input_json_delta", partial_json = assert(Json.encode(if input == nil then NONE else input end)) }
    elseif kind == "thinking" then
      first["thinking"], first["signature"] = "", ""
      delta = { type = "thinking_delta", thinking = Json.string_of(block["thinking"]) or "" }
    end
    events[#events + 1] = { type = "content_block_start", index = index, content_block = first }
    if delta ~= nil then
      events[#events + 1] = { type = "content_block_delta", index = index, delta = delta }
    end
    if kind == "thinking" then
      events[#events + 1] = { type = "content_block_delta", index = index,
        delta = { type = "signature_delta", signature = Json.string_of(block["signature"]) or "" } }
    end
    events[#events + 1] = { type = "content_block_stop", index = index }
  end
  events[#events + 1] = { type = "message_delta", delta = { stop_reason = m["stop_reason"]! }, usage = { output_tokens = 0 } }
  events[#events + 1] = { type = "message_stop" }
  local wire: mut {string} = {}
  for _, e in ipairs(events) do
    local name = (Json.object_of(e) or {})["type"]
    wire[#wire + 1] = "event: " .. tostring(name) .. "\ndata: " .. assert(Json.encode(e)) .. "\n\n"
  end
  return table.concat(wire)
end

--- A text message.
local function said(text: string): {string: Json.Value}
  return { role = "assistant", content = Json.array({ { type = "text", text = text } }) }
end

--- The reply to the request `body`, which is the `n`th that asked with tools: the `n`th of `replies`, or the
--- closing text past them. A request with no tools gets a short text and leaves `n` as it was. The status, the
--- reply's text, its content type, and whether it took a reply.
function StandIn.answer(replies: {{string: Json.Value}}, n: integer, body: string): integer, string, string, boolean
  local request, _ = Json.decode_object(body)
  if request == nil then
    return 400, '{"type":"error","error":{"type":"invalid_request_error","message":"not JSON"}}', "application/json", false
  end
  local tools = Json.array_of(request["tools"])
  local took = tools ~= nil and #tools > 0
  local message = if not took then said("eval") else (replies[n] or said(StandIn.SPENT)) end
  if request["stream"] == true then return 200, StandIn.sse(message), "text/event-stream", took end
  return 200, assert(Json.encode(StandIn.whole(message, n))), "application/json", took
end

--- Serves the transcript at `replay` on a loopback port the kernel picks, and writes that port to `port_file` once
--- it serves; it serves until it is stopped. Nil and why where it cannot.
function StandIn.main(replay: string, port_file: string): (true) | (nil, string)
  local text, why = Fs.read(replay)
  if text == nil then return nil, "the replay " .. replay .. ": " .. tostring(why) end
  local replies = StandIn.replies(text)
  local n = 1
  local ok, serve_why = Server.serve({
    listeners = { Net.tcp("127.0.0.1", 0) },
    on_ready = function(addresses: {Net.Address}, _server: Net.Server)
      assert(Fs.write(port_file, tostring(assert(addresses[1]).port)))
    end,
    handle = function(req: Server.Request): Server.Reply
      if req.method ~= "POST" or req.path ~= "/v1/messages" then
        return { status = 404, body = "" }
      end
      local body = assert(Stream.read_all(req.body))
      local status, reply, kind, took = StandIn.answer(replies, n, body)
      if took then n = n + 1 end
      return { status = status, headers = { ["content-type"] = kind, ["request-id"] = "req_replay" }, body = reply }
    end,
  })
  if not ok then return nil, tostring(serve_why) end
  return true
end

return StandIn
