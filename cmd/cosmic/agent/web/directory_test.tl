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
