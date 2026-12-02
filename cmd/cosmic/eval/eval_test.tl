--- `cosmic eval`'s parts that run no program: a run's tally from its events, the stand-in's replies, a task's form.

local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Runner = require("cmd.cosmic.eval.runner")
local StandIn = require("cmd.cosmic.eval.standin")
local Task = require("cmd.cosmic.eval.task")
local Test = require("cosmic.test")

Test.policy{ grants = { { path = "eval/tasks", letters = "r" }, { path = "eval/testdata", letters = "r" },
  { path = "testdata/projects", letters = "r" } } }

local function line(v: Json.Value): string
  return assert(Json.encode(v))
end

local function test_a_tally_counts_requests_tools_and_refusals()
  local t = Runner.tally()
  local refused = Runner.REFUSED .. ":\nsnippet.tl:2:20: `\"a\"` is no integer (not_assignable): fix it\n"
  local events: {Json.Value} = {
    { type = "request", request = { input_tokens = 10, output_tokens = 5, cache_read = 100, cache_write_5m = 7,
      cost = 0.25 } },
    { type = "request", request = { warm = true, cache_read = 3 } },
    { type = "tool", name = "run" },
    { type = "message", message = { role = "user", content = Json.array({
      { type = "tool_result", is_error = true, content = refused },
      { type = "tool_result", is_error = true, content = Json.array({ { type = "text", text = "boom" } }) },
      { type = "tool_result", is_error = false, content = "ok" } }) } },
    { type = "spawn", id = 9, task = "x" },
    { type = "end", ok = false, error = "budget" },
  }
  for _, e in ipairs(events) do
    Runner.add(t, line(e))
  end
  assert(t.requests == 1 and t.input == 10 and t.output == 5 and t.cache_read == 103 and t.cache_write == 7)
  assert(t.cost == 0.25 and t.tools == 1 and t.errors == 2 and t.refused == 1 and t.spawns == 1)
  assert(t.codes["not_assignable"] == 1, line(t.codes))
  assert(t.turns == 1 and t.failed[1] == "budget")
end

local function test_the_stand_in_replays_assistant_messages_and_spares_the_namer()
  local transcript = table.concat({
    line({ type = "session", id = 2 }),
    line({ type = "message", message = { role = "user", content = "hi" } }),
    line({ type = "message", message = { role = "assistant", content = Json.array({
      { type = "tool_use", id = "t1", name = "run", input = { code = "print(1)" } } }) } }),
    line({ type = "message", message = { role = "assistant", content = Json.array({ { type = "text", text = "done" } }) } }),
  }, "\n")
  local replies = StandIn.replies(transcript)
  assert(#replies == 2)
  local turn = line({ stream = true, tools = Json.array({ { name = "run" } }) })
  local status, body, kind, took = StandIn.answer(replies, 1, turn)
  assert(status == 200 and kind == "text/event-stream" and took)
  assert(body:find('"stop_reason":"tool_use"', 1, true) ~= nil and body:find("print(1)", 1, true) ~= nil, body)
  local _, named, _, named_took = StandIn.answer(replies, 2, line({ stream = false }))
  assert(not named_took and named:find('"eval"', 1, true) ~= nil, named)
  local _, past, _, _ = StandIn.answer(replies, 3, turn)
  assert(past:find(StandIn.SPENT, 1, true) ~= nil, past)
end

local function test_a_task_loads_its_fixture_and_replay(tmp: string)
  local dir = tmp .. "/t1"
  assert(Fs.mkdirs(dir .. "/fixture"))
  assert(Fs.write(dir .. "/task.json", '{"prompt": "p", "check": "cat a", "config": {"sandbox": "write"}, "role": "meta"}'))
  assert(Fs.write(dir .. "/replay.jsonl", "\n"))
  local t, why = Task.load(dir)
  assert(t ~= nil, why)
  assert(t.name == "t1" and t.prompt == "p" and t.check == "cat a" and t.role == "meta")
  assert(t.config.sandbox == "write" and t.fixture == t.dir .. "/fixture" and t.replay == t.dir .. "/replay.jsonl")
  assert(Fs.mkdirs(tmp .. "/t2"))
  assert(Fs.write(tmp .. "/t2/task.json", '{"prompt": "p"}'))
  local bad, bad_why = Task.load(tmp .. "/t2")
  assert(bad == nil and bad_why:find("check", 1, true) ~= nil, bad_why)
  local listed, list_why = Task.list(tmp, { "t1" })
  assert(listed ~= nil and #listed == 1, list_why)
  local missing, missing_why = Task.list(tmp, { "nope" })
  assert(missing == nil and missing_why:find("no task nope", 1, true) ~= nil, missing_why)
end

local function test_every_task_of_the_tree_loads()
  local tasks, why = Task.list("eval/tasks")
  assert(tasks ~= nil, why)
  assert(#tasks >= 46, tostring(#tasks))
  local mcp, web, round = 0, 0, 0
  for _, t in ipairs(tasks) do
    if #t.servers > 0 then mcp = mcp + 1 end
    if t.site ~= nil then web = web + 1 end
    if t.round_tree then round = round + 1 end
  end
  assert(mcp == 4 and web == 3 and round == 0, ("%d %d %d"):format(mcp, web, round))
end
