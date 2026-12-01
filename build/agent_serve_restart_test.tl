--- `cosmic agent serve --restart-file` ([`cmd.cosmic.agent.web.serve`]): a supervisor's
--- reload by a file, which serve consumes, ending its rpc child, before it exits 0.
--- A module of its own, since it starts the tool and its child (a program and
--- loopback), which the page's other tests do not.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Net = require("cosmic.net")
local Test = require("cosmic.test")

Test.policy{ profiles = { "cosmic", "system" }, env = { "PATH" }, loopback = { "127.0.0.1" },
  grants = { { path = "o/bin", letters = "rx" } } }

local function test_a_restart_file_lets_serve_exit_after_consuming_it(tmp: string)
  local path = tmp .. "/restart"
  -- A key makes serve start its rpc child, which a restart must end too, or serve waits on it.
  local env = Test.environment()
  env["ANTHROPIC_API_KEY"] = "sk-test"
  local started = Test.cosmic({ "agent", "serve", "--port", "39847", "--sandbox", "off", "--restart-file", path },
    { env = env, cwd = tmp, stdout = "capture", stderr = "stdout", timeout_ns = Clock.seconds(30) })
  local child = assert(Child.start(started.argv, started.options))
  local status = assert(child:try_wait())
  assert(not status.finished, "serve is running before a restart is requested")
  -- Up and serving first, so its timers (the events' flush, the signal's wait) are asleep when the request comes.
  local up = false
  for _ = 1, 200 do
    local conn, _ = Net.connect(Net.tcp("127.0.0.1", 39847))
    if conn ~= nil then
      local _, _ = conn:close()
      up = true
      break
    end
    local _, _ = Clock.sleep(Clock.ms(50))
  end
  assert(up, "serve listens")
  local asked = Clock.monotonic_ns()
  assert(Fs.write(path, ""))
  local result, trouble = child:wait(Clock.seconds(25))
  assert(result ~= nil, tostring(trouble))
  assert(result.code == 0 and not result.timed_out, tostring(result.code) .. ": " .. tostring(result.stdout))
  assert(assert(Fs.status(path)).exists == false, "serve consumed the restart request")
  -- A stop cancels serve's own timers: it is not held to their sleeps (the events' 2 s), which slowed every restart.
  local took = Clock.monotonic_ns() - asked
  assert(took < Clock.ms(900), "serve exits soon after the request: " .. tostring(took // 1000000) .. " ms")
end
