--- `cosmic eval run --replay` end to end: the tasks of eval/tasks run through the tool's own serve lines and `agent
--- rpc`, two at once (--jobs), each turn answered by the stand-in API from the task's replay.jsonl, then graded and kept in runs.db.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Test = require("cosmic.test")

Test.policy{ profiles = { "cosmic", "system" }, env = { "PATH" }, loopback = { "127.0.0.1" },
  grants = { { path = "o/bin", letters = "rx" }, { path = "eval/tasks", letters = "r" } } }

local function test_a_replay_round_passes_and_reports(tmp: string)
  local env = Test.environment()
  env["HOME"] = tmp
  local out = tmp .. "/out"
  local function eval(words: {string}): Child.Result
    local started = Test.cosmic(words, { env = env, cwd = tmp, stdout = "capture", stderr = "capture",
      timeout_ns = Clock.seconds(240) })
    return (assert(Child.run(started.argv, started.options)))
  end
  local tasks = assert(Fs.absolute("eval/tasks"))
  local only = "count-txt,refused-then-fixed"
  local ran = eval({ "eval", "run", "--tasks", tasks, "--task", only, "--replay", "--out", out, "--round", "r",
    "--serve=--sandbox off", "--jobs", "2" })
  local said = tostring(ran.stdout) .. tostring(ran.stderr)
  assert(ran.code == 0, said)
  assert(said:find("pass count-txt #1", 1, true) ~= nil and said:find("pass refused-then-fixed #1", 1, true) ~= nil, said)
  assert(said:find("(1 refused)", 1, true) ~= nil and said:find("round r: 0 failed", 1, true) ~= nil, said)
  -- A round goes on where it ended: nothing is left to run.
  local again = eval({ "eval", "run", "--tasks", tasks, "--task", only, "--replay", "--out", out, "--round", "r" })
  assert(again.code == 0 and (again.stdout or ""):find("pass ", 1, true) == nil, tostring(again.stdout))
  local report = eval({ "eval", "report", "--out", out })
  local text = tostring(report.stdout)
  assert(report.code == 0 and text:find("count-txt: 1/1 passed", 1, true) ~= nil, text .. tostring(report.stderr))
  assert(text:find("not_assignable: 1", 1, true) ~= nil, text)
end
