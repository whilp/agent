local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Supervise = require("cmd.cosmic.agent.supervise")
local Test = require("cosmic.test")

Test.policy{ profiles = { "cosmic", "system" }, env = { "PATH" }, grants = { { path = "o/bin", letters = "rx" } } }

--- A clean exit starts serve again; a failure rolls back once, and a failure after that retries, waiting longer
--- each time, until a run of 60 s resets it.
local function test_a_failure_rolls_back_once_then_backs_off()
  local s = Supervise.state()
  local again = Supervise.exited(s, 0, 0, 5)
  assert(not again.rollback and again.wait == 0)
  local first = Supervise.exited(s, 1, 0, 5)
  assert(first.rollback and first.wait == 0, first.note)
  s.rolled = true
  local second = Supervise.exited(s, 1, 0, 5)
  assert(not second.rollback and second.wait == 30, second.note)
  local third = Supervise.exited(s, 1, 0, 5)
  assert(third.wait == 60, third.note)
  -- A long run clears it: the next failure rolls back again.
  local after = Supervise.exited(s, 1, 0, 61)
  assert(after.rollback, after.note)
  -- Ended by SIGTERM from outside is no failure.
  assert(not Supervise.exited(Supervise.state(), 0, 15, 1).rollback)
end

--- More than 3 starts in 60 s count as a failure, and the count starts again.
local function test_more_than_three_starts_in_a_minute_is_a_failure()
  local s = Supervise.state()
  assert(not Supervise.started(s, 100) and not Supervise.started(s, 110) and not Supervise.started(s, 120))
  assert(Supervise.started(s, 130))
  assert(not Supervise.started(s, 131))
  -- Starts a minute apart never add up.
  local spaced = Supervise.state()
  for i = 0, 5 do
    assert(not Supervise.started(spaced, i * 61))
  end
end

--- A rollback swaps the links, and refuses where there is nothing to go back to.
local function test_a_rollback_swaps_live_and_previous(tmp: string)
  assert(Fs.write(tmp .. "/a", ""))
  assert(Fs.write(tmp .. "/b", ""))
  assert(Fs.symlink(tmp .. "/b", tmp .. "/live"))
  assert(Supervise.rollback(tmp):find("no previous", 1, true) ~= nil)
  assert(Fs.symlink(tmp .. "/a", tmp .. "/previous"))
  assert(Supervise.rollback(tmp) == "")
  assert(Fs.readlink(tmp .. "/live") == tmp .. "/a" and Fs.readlink(tmp .. "/previous") == tmp .. "/b")
end

--- The supervisor end to end: a live release that fails is rolled back to the previous one, which runs; a SIGTERM
--- to the supervisor ends that one, then the supervisor.
local function test_supervise_rolls_back_a_failing_release_and_stops_on_term(tmp: string)
  local dir = tmp .. "/releases"
  assert(Fs.mkdirs(dir .. "/bad"))
  assert(Fs.mkdirs(dir .. "/good"))
  assert(Fs.write(dir .. "/bad/cosmic", "#!/bin/sh\nexit 3\n", tonumber("755", 8)))
  assert(Fs.write(dir .. "/good/cosmic", "#!/bin/sh\necho \"$@\" > " .. tmp .. "/ran\nexec sleep 30\n",
    tonumber("755", 8)))
  assert(Fs.symlink(dir .. "/bad/cosmic", dir .. "/live"))
  assert(Fs.symlink(dir .. "/good/cosmic", dir .. "/previous"))
  local env = Test.environment()
  env["HOME"] = tmp
  local started = Test.cosmic({ "agent", "serve", "--supervise", "--releases", dir, "--port", "39861" },
    { env = env, cwd = tmp, stdout = "capture", stderr = "stdout", timeout_ns = Clock.seconds(60) })
  local child = assert(Child.start(started.argv, started.options))
  local deadline = Clock.monotonic_ns() + Clock.seconds(20)
  local ran: string? = nil
  while ran == nil and Clock.monotonic_ns() < deadline do
    local _, _ = Clock.sleep(Clock.ms(100))
    ran = Fs.read(tmp .. "/ran")
  end
  local _, _ = child:stop()
  local result = assert(child:wait(Clock.seconds(20)))
  local said = tostring(result.stdout)
  assert(ran ~= nil, "the previous release runs: " .. said)
  -- serve's own line, less --supervise, with a restart file in the releases directory.
  assert(ran:find("agent serve --releases " .. dir .. " --port 39861 --restart-file " .. dir .. "/reload", 1, true) ~= nil, ran)
  assert(Fs.readlink(dir .. "/live") == dir .. "/good/cosmic", said)
  assert(said:find("rolled back to " .. dir .. "/good/cosmic", 1, true) ~= nil, said)
  assert(said:find("serve ended; stopping", 1, true) ~= nil, said)
end

--- With a tailscaled directory, its tailscaled runs beside serve in userspace networking, is started again where it
--- ends, and is stopped with the supervisor.
local function test_supervise_keeps_tailscaled_up(tmp: string)
  local ts = tmp .. "/ts"
  assert(Fs.mkdirs(ts .. "/bin"))
  -- A stand-in that notes each start and makes its socket; the first ends at once, the next stays.
  assert(Fs.write(ts .. "/bin/tailscaled", "#!/bin/sh\necho \"$@\" >> " .. tmp .. "/starts\n" ..
      "touch " .. tmp .. "/sock\n[ \"$(wc -l < " .. tmp .. "/starts)\" -gt 1 ] && exec sleep 30\nexit 0\n",
    tonumber("755", 8)))
  local dir = tmp .. "/releases"
  assert(Fs.mkdirs(dir))
  -- serve, which runs long enough for tailscaled to be started again, then exits as a restart does.
  assert(Fs.write(dir .. "/serve", "#!/bin/sh\nsleep 2\nexit 0\n", tonumber("755", 8)))
  assert(Fs.symlink(dir .. "/serve", dir .. "/live"))
  local said: mut {string} = {}
  local code = Supervise.main({ args = {}, releases = dir, tailscaled = ts, socket = tmp .. "/sock", rounds = 1,
    say = function(line: string) said[#said + 1] = line end })
  local log = table.concat(said, "\n")
  assert(code == 0, log)
  local starts = assert(Fs.read(tmp .. "/starts"), log)
  assert(starts:find("--tun=userspace-networking --statedir=" .. ts .. "/state --socket=" .. tmp .. "/sock", 1, true) ~= nil, starts)
  assert(log:find("tailscaled ended; starting it again", 1, true) ~= nil, log)
end

--- --user is for a root supervisor: one that is not root refuses it, rather than start serve as itself.
local function test_user_needs_a_root_supervisor()
  local sys = require("cosmic.sys")
  if sys.getuid() == 0 then
    Test.skip("this test runs as root, where --user is taken")
  end
  local why = Supervise.prepare(1001, 1001, {}, function(_line: string) end)
  assert(why:find("runs as root", 1, true) ~= nil, why)
end
