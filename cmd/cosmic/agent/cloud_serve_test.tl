--- cosmic's agent behind the cloud sessions API ([`CloudServe`]): a prompt to a service session runs a turn of a
--- sessions.db session, whose messages come back as the API's events. The model is a fixture of replies.

local agent_fixture = require("build.agent_fixture")
local type Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local CloudFake = require("cmd.cosmic.agent.cloud_fake")
local CloudServe = require("cmd.cosmic.agent.cloud_serve")
local type CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Test = require("cosmic.test")
local type SnippetWorker = require("cmd.cosmic.agent.worker")

Test.policy{ profiles = { "cosmic" }, env = { "PATH", "TMPDIR" } }

local function run_of(home: string, a: agent_fixture.Api): Base.Run
  local env: {string: string} = { HOME = home, ANTHROPIC_API_KEY = "k", ANTHROPIC_BASE_URL = "https://api.test" }
  return {
    io = {
      out = function(_: string) end,
      err = function(_: string) end,
      read_line = function(_: string): string? return nil end,
      read_all = function(): string?, string return nil, "none" end,
      typed = function(): string? return nil end,
      hold = function(): Base.Hold
        return { caught = function(): integer return 0 end, release = function() end }
      end,
      tty = function(): boolean return false end,
      env = function(name: string): string? return env[name] end,
      send = a.send,
    },
    complain = function(_: string) end,
    environment = { HOME = home },
    kit = { format = function(_: string): string? return nil end,
      check = function(_: SnippetWorker.CheckerOptions): (SnippetWorker.Checker?, string)
        return nil, "none"
      end },
  }
end

local function kinds_of(events: {CloudWire.Event}): string
  local out: mut {string} = {}
  for _, e in ipairs(events) do
    out[#out + 1] = e.kind
  end
  return table.concat(out, ",")
end

local function test_a_prompt_runs_a_turn_of_cosmics_agent_and_comes_back_as_events()
  local home = agent_fixture.scratch()
  local a = agent_fixture.api({ agent_fixture.text_reply("the entry point is main.tl"),
    agent_fixture.text_reply("entry point question") })
  local f = CloudFake.new()
  local events: {CloudWire.Event} = {}
  Poll.run(function()
    local agent, close = CloudServe.agent(run_of(home, a), f)
    f.options.agent = agent
    local sid = CloudFake.create(f)
    assert(CloudFake.prompt(f, sid, "where is the entry point?", "c1"))
    local h = assert(f.sessions[sid])
    local deadline = Clock.monotonic_ns() + Clock.seconds(8)
    while h.running and Clock.monotonic_ns() < deadline do
      local _, _ = Clock.sleep(Clock.ms(10))
    end
    events = h.events
    close()
  end)
  local kinds = kinds_of(events)
  assert(kinds:find("user_message,turn_started", 1, true) == 1, kinds)
  assert(kinds:find("assistant_text", 1, true) ~= nil and kinds:find("turn_ended", 1, true) ~= nil, kinds)
  local said = ""
  local ended = ""
  for _, e in ipairs(events) do
    if e.kind == "assistant_text" then said = e.text or "" end
    if e.kind == "turn_ended" then ended = e.status or "" end
  end
  assert(said == "the entry point is main.tl", said)
  assert(ended == "completed", ended)
end

local function must_json(text: string): Json.Value
  return Json.decode_object(text)!
end

local function test_a_kept_message_becomes_the_apis_events()
  local n = 0
  local function id(prefix: string): string
    n = n + 1
    return prefix .. tostring(n)
  end
  local said = CloudServe.events_of(must_json('{"role":"assistant","content":[{"type":"text","text":"Running it."},' ..
      '{"type":"tool_use","id":"t1","name":"run","input":{"code":"return 1"}}]}'), id)
  assert(#said == 2 and said[1]!.kind == "assistant_text" and said[1]!.text == "Running it.")
  assert(said[2]!.kind == "tool_call" and said[2]!.call_id == "t1" and said[2]!.name == "run")
  assert(said[2]!.input_json == '{"code":"return 1"}', said[2]!.input_json)
  local result = CloudServe.events_of(must_json('{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1",' ..
      '"content":[{"type":"text","text":"1"}],"is_error":false}]}'), id)
  assert(#result == 1 and result[1]!.kind == "tool_result" and result[1]!.output == "1" and result[1]!.is_error == false)
  -- The person's words are the service's own event already.
  assert(#CloudServe.events_of(must_json('{"role":"user","content":"hello"}'), id) == 0)
end
