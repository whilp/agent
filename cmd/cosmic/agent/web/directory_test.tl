--- The page's directory of kept sessions ([`cmd.cosmic.agent.web.directory`]): a read that fails is told once.
local Directory = require("cmd.cosmic.agent.web.directory")
local type Sessions = require("cosmic.agent.sessions")

local function test_a_read_that_fails_is_nothing_and_told_once_until_it_changes()
  local why = "the store is locked"
  local told: mut {string} = {}
  local d = Directory.new({
    list = function(): ({Sessions.Summary}?, string) return nil, why end,
    settings = function(): ({string: boolean}?, string) return {}, "" end,
  }, function(): integer return 0 end, function(_: integer): boolean return false end,
    function(what: string, said: string) told[#told + 1] = what .. ": " .. said end)
  assert(#d.listed() == 0 and #d.listed() == 0)
  assert(#told == 1 and told[1] == "the sessions: the store is locked", table.concat(told, "|"))
  why = "the store is gone"
  local _ = d.listed()
  assert(#told == 2 and told[2] == "the sessions: the store is gone", table.concat(told, "|"))
end

local function test_pins_are_kept_as_ids()
  local kept: mut {string: string} = {}
  local d = Directory.new({
    list = function(): ({Sessions.Summary}?, string) return {}, "" end,
    settings = function(): ({string: boolean}?, string) return {}, "" end,
    held = function(name: string): string? return kept[name] end,
    hold = function(name: string, value?: string): (boolean, string)
      if value == nil then kept[name] = nil else kept[name] = value end
      return true, ""
    end,
  }, function(): integer return 0 end, function(_: integer): boolean return false end)
  assert(next(d.pins()) == nil)
  assert(d.pin(12, true) and d.pin(4, true))
  assert(kept["agent_pins"] == "4.12" and d.pins()[4] == true and d.pins()[12] == true, tostring(kept["agent_pins"]))
  assert(d.pin(4, false) and kept["agent_pins"] == "12")
  assert(d.pin(12, false) and kept["agent_pins"] == nil)
  local bare = Directory.new({ list = function(): ({Sessions.Summary}?, string) return {}, "" end,
    settings = function(): ({string: boolean}?, string) return {}, "" end },
    function(): integer return 0 end, function(_: integer): boolean return false end)
  local ok, why = bare.pin(3, true)
  assert(not ok and why == "pins are not kept here")
end
