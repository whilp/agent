--- The lines of `cosmic agent rpc` ([`cosmic.agent.protocol`]): commands and events each way, and what is refused.
local Json = require("cosmic.json")
local Protocol = require("cosmic.agent.protocol")

local function test_a_command_goes_through_its_line()
  local line = Protocol.encode_command({ type = "prompt", text = "hi", images = { { data = "AAAA" } } })
  local c, why = Protocol.decode_command(line)
  assert(c ~= nil, why)
  assert(c.type == "prompt" and c.text == "hi", line)
  local images = assert(c.images)
  assert(#images == 1 and (Json.object_of(images[1]) or {})["data"] == "AAAA", line)
  local abort = assert(Protocol.decode_command(Protocol.encode_command({ type = "abort" })))
  assert(abort.type == "abort" and abort.text == nil and abort.images == nil)
end

local function test_a_bad_command_says_why()
  local _, not_json = Protocol.decode_command("nope")
  assert(not_json:find("not a JSON object", 1, true) ~= nil, not_json)
  local _, unknown = Protocol.decode_command('{"type":"dance"}')
  assert(unknown:find("not a command", 1, true) ~= nil, unknown)
  local _, text = Protocol.decode_command('{"type":"model","text":3}')
  assert(text == "model: text is a string", text)
  local _, images = Protocol.decode_command('{"type":"prompt","text":"x","images":"y"}')
  assert(images == "images is a list", images)
end

local function test_an_event_goes_through_its_line()
  local line = Protocol.encode_event({ type = "propose", id = 4, kind = "change", target = 7, task = "", reason = "why",
    lines = { "model: a -> b" }, wider = {} })
  assert(line:find('"wider":[]', 1, true) ~= nil, line)
  local e, why = Protocol.decode_event(line)
  assert(e ~= nil, why)
  assert(e.type == "propose" and e.id == 4 and e.kind == "change" and e.target == 7 and e.reason == "why", line)
  assert(#assert(e.lines) == 1 and assert(e.lines)[1] == "model: a -> b" and #assert(e.wider) == 0, line)
  local ended = assert(Protocol.decode_event(Protocol.encode_event({ type = "end", ok = false, error = "stopped" })))
  assert(ended.type == "end" and ended.ok == false and ended.error == "stopped")
end

local function test_a_turns_event_is_no_event_of_the_session_but_has_a_kind()
  local line = '{"type":"delta","text":"hi","index":0}'
  local e, why = Protocol.decode_event(line)
  assert(e == nil and why:find("not an event of the session", 1, true) ~= nil, why)
  assert(Protocol.kind(line) == "delta")
  assert(Protocol.kind("nope") == "" and Protocol.kind("{}") == "")
end

local function test_a_field_of_the_wrong_type_is_left_out()
  local e = assert(Protocol.decode_event('{"type":"tell","id":"x","from":2,"text":5}'))
  assert(e.type == "tell" and e.id == nil and e.from == 2 and e.text == nil)
end
