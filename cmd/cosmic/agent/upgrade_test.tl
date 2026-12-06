--- cmd.cosmic.agent.upgrade: a chat sees a newer cosmic once an install renames one over its file, and not before.

local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Upgrade = require("cmd.cosmic.agent.upgrade")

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
  -- No file at the restart's path: only the file this process runs is watched.
  local running = Upgrade.watch(tmp .. "/none")
  for _, watched in ipairs(running and running.paths or {}) do assert(watched ~= tmp .. "/none") end
end

local function test_a_restart_that_cannot_run_says_why_and_waits_for_another(tmp: string)
  local path = tmp .. "/cosmic"
  -- Not a program: it does not start, so the chat stays and takes this file as seen.
  assert(Fs.write(path, "not a program", 0x1ed))
  local w = assert(Upgrade.watch(path, 0))
  local was: mut {string} = {}
  for i, mark in ipairs(w.was) do
    was[#was + 1] = if i == #w.was then "other" else mark end
  end
  w.was, w.asked = was, true
  local why = Upgrade.restart({ path, "agent", "chat" }, w)
  assert(why ~= "", why)
  assert(not w.asked and w.paths[#w.paths] == path and w.was[#w.was] == Upgrade.mark(path))
  assert(Upgrade.restart({ tmp .. "/none", "x" }):find("no ", 1, true) == 1)
end

local function test_a_held_chat_upgrades_once_flagged(tmp: string)
  local w = Upgrade.flagged(tmp .. "/1.lines" .. Upgrade.DUE, 0)
  assert(not Upgrade.due(w, Clock.seconds(3)))
  assert(Fs.write(tmp .. "/1.lines" .. Upgrade.DUE, "", 0x180))
  assert(Upgrade.due(w, Clock.seconds(6)))
end
