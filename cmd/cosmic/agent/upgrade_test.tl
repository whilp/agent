--- cmd.cosmic.agent.upgrade: a chat sees a newer cosmic once an install renames one over its file, and not before; a
--- held chat and the process outside hand the upgrade over; a restart keeps the chat's options.

local Clock = require("cosmic.clock")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Test = require("cosmic.test")
local sys = require("cosmic.sys")
local Upgrade = require("cmd.cosmic.agent.upgrade")

Test.policy{ grants = { { path = "/bin/sh", letters = "r" } } }

local function test_a_file_renamed_over_is_seen_once_looked_at(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "old", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  assert(not Upgrade.due(w, Clock.seconds(3)))
  assert(Fs.write(tmp .. "/cosmic.new", "newer", 0x1ed))
  assert(Fs.rename(tmp .. "/cosmic.new", path))
  -- Looked at once each EVERY: too soon after the last look, nothing yet.
  assert(not Upgrade.due(w, Clock.seconds(4)))
  assert(Upgrade.due(w, Clock.seconds(6)))
  Upgrade.seen(w)
  assert(not Upgrade.due(w, Clock.seconds(9)))
end

local function test_the_person_asking_is_reason_enough(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "old", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  w.asked = true
  assert(Upgrade.due(w, 1))
  assert(not Upgrade.due(nil))
end

local function test_a_file_gone_is_no_reason(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "old", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  assert(Fs.remove(path))
  assert(not Upgrade.due(w, Clock.seconds(10)))
  assert(Upgrade.watch(tmp .. "/none") == nil)
end

local function test_a_restart_that_cannot_run_says_why_and_waits_for_another(tmp: string)
  local path = tmp .. "/cosmic"
  -- Not a program: it does not start, so the chat stays and takes this file as seen.
  assert(Fs.write(path, "not a program", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  w.was, w.asked = "other", true
  local why = Upgrade.restart({ path, "agent", "chat" }, w)
  assert(why ~= "", why)
  assert(not w.asked and w.was == Upgrade.mark(path))
  assert(Upgrade.restart({ tmp .. "/none", "x" }):find("no ", 1, true) == 1)
end

local function test_a_restart_keeps_the_options_but_those_that_pick_the_session()
  local spec: {string: boolean | Flags.Option} = { ["--model"] = { value = "model" }, ["--commands"] = false,
    ["--grant"] = { value = "path" }, ["--new"] = false, ["--session"] = { value = "id" } }
  local got = assert(Flags.parse({ "--new", "--model", "haiku", "--grant", "/a", "--commands", "--grant", "/b",
    "fix", "it" }, 1, spec))
  local kept = Upgrade.carried(got)
  assert(table.concat(kept, " ") == "--model=haiku --grant=/a --grant=/b --commands", table.concat(kept, " "))
  assert(table.concat(Upgrade.again("cosmic", 7, kept), " ") ==
      "cosmic agent chat --session 7 --model=haiku --grant=/a --grant=/b --commands")
  -- A value that begins with "-" stays one word, which the restarted command line reads back.
  local dashed = assert(Flags.parse({ "--model=-x" }, 1, spec))
  local again = assert(Flags.parse(Upgrade.carried(dashed), 1, spec))
  assert(again.values["--model"] == "-x")
end

-- Outside: the relay's turns until the check of the new cosmic, run beside it, has answered (or five seconds pass).
local function settle(h: Upgrade.Handoff, w: Upgrade.Watch?, path: string, from: integer)
  local at = from
  for _ = 1, 200 do
    Upgrade.answer(h, w, path, at)
    if Upgrade.answered(h) then return end
    at = at + Clock.seconds(1)
    local _, _ = sys.nanosleep(Clock.ms(25))
  end
end

local function test_a_held_chat_goes_only_once_told_go(tmp: string)
  -- The restart's program: one that starts.
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "#!/bin/sh\nexit 0\n", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  local h = Upgrade.handoff(tmp .. "/9")
  -- The chat asks (/upgrade); nothing answered yet: it waits.
  local code, why = Upgrade.ask(h, 3)
  assert(code == nil and why == "" and not Upgrade.answered(h))
  settle(h, w, path, Clock.seconds(1))
  assert(Upgrade.answered(h))
  local go, _ = Upgrade.ask(h, 3)
  assert(go == Upgrade.CODE)
  assert(Upgrade.taken(h) == 3)
  -- Taken clears the handoff: a second exit with the code starts nothing.
  assert(Upgrade.taken(h) == nil and not Upgrade.answered(h))
end

local function test_a_held_chat_stays_where_the_new_cosmic_does_not_start(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "#!/bin/sh\nexit 0\n", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  local h = Upgrade.handoff(tmp .. "/9")
  -- Nothing new, nothing asked: no answer.
  Upgrade.answer(h, w, path, Clock.seconds(3))
  assert(not Upgrade.answered(h))
  assert(Fs.write(tmp .. "/cosmic.new", "#!/bin/sh\nexit 3\n", 0x1ed))
  assert(Fs.rename(tmp .. "/cosmic.new", path))
  settle(h, w, path, Clock.seconds(6))
  assert(Upgrade.answered(h))
  local code, why = Upgrade.ask(h, 3)
  assert(code == nil and why:find("exited 3", 1, true) ~= nil, why)
  -- Told once: the answer is gone, and the file is seen, so nothing is answered until another lands.
  assert(not Upgrade.answered(h))
  Upgrade.answer(h, w, path, Clock.seconds(9))
  assert(not Upgrade.answered(h))
end

local function test_a_newer_cosmic_is_flagged_to_a_held_chat_unasked(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "#!/bin/sh\nexit 0\n", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  local h = Upgrade.handoff(tmp .. "/9")
  assert(Fs.write(tmp .. "/cosmic.new", "#!/bin/sh\nexit 0\n\n", 0x1ed))
  assert(Fs.rename(tmp .. "/cosmic.new", path))
  settle(h, w, path, Clock.seconds(3))
  -- Go: the chat asks with its number and exits for it at once.
  assert(Upgrade.answered(h))
  local go, _ = Upgrade.ask(h, 4)
  assert(go == Upgrade.CODE and Upgrade.taken(h) == 4)
end

local function test_a_restart_runs_the_program_path_finds_with_the_words_given(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "#!/bin/sh\nexit 0\n", 0x1ed))
  local ran = ""
  local why = Upgrade.restart({ path, "agent", "chat", "--session", "2" }, nil, function(argv: {string}): string
    ran = table.concat(argv, " ")
    return "not this time"
  end)
  assert(why == "not this time" and ran == path .. " agent chat --session 2", ran)
end

local function test_old_handoffs_are_swept(tmp: string)
  assert(Fs.write(tmp .. "/11.ask", "1", 0x180))
  assert(Fs.write(tmp .. "/12.due", "", 0x180))
  Upgrade.sweep(tmp, function(pid: integer): boolean return pid == 12 end)
  assert(Fs.read(tmp .. "/11.ask") == nil and Fs.read(tmp .. "/12.due") == "")
end

local function test_a_taken_ask_must_be_a_short_file_with_a_session_number(tmp: string)
  local h = Upgrade.handoff(tmp .. "/9")
  assert(Fs.write(tmp .. "/9.ask", "3 --sandbox off", 0x180))
  assert(Fs.write(tmp .. "/9.due", "", 0x180))
  assert(Upgrade.taken(h) == nil)
  assert(Fs.write(tmp .. "/9.due", "", 0x180))
  -- A link (here to a number) is not read: the sandbox may write the folder.
  assert(Fs.write(tmp .. "/n", "5", 0x180))
  assert(sys.symlink(tmp .. "/n", tmp .. "/9.ask"))
  assert(Upgrade.taken(h) == nil)
  -- And an ask with no go starts nothing.
  assert(Fs.write(tmp .. "/9.ask", "5", 0x180))
  assert(Upgrade.taken(h) == nil)
  assert(Fs.write(tmp .. "/9.ask", "5", 0x180))
  assert(Fs.write(tmp .. "/9.due", "", 0x180))
  assert(Upgrade.taken(h) == 5)
end

local function test_a_go_older_than_the_file_now_there_is_checked_anew(tmp: string)
  local path = tmp .. "/cosmic"
  assert(Fs.write(path, "#!/bin/sh\nexit 0\n", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  local h = Upgrade.handoff(tmp .. "/9")
  local code, _ = Upgrade.ask(h, 3)
  assert(code == nil)
  settle(h, w, path, Clock.seconds(1))
  assert(Fs.read(tmp .. "/9.due") == Upgrade.mark(path))
  -- While the chat finishes its turn, a broken cosmic lands: the go is dropped, and the check says why.
  assert(Fs.write(tmp .. "/cosmic.new", "#!/bin/sh\nexit 4\n#\n", 0x1ed))
  assert(Fs.rename(tmp .. "/cosmic.new", path))
  settle(h, w, path, Clock.seconds(100))
  local go, why = Upgrade.ask(h, 3)
  assert(go == nil and why:find("exited 4", 1, true) ~= nil, why)
end
