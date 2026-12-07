--- The agent's side of a snippet's calls: every call of the call table reaches the part that serves it.
local Calls = require("cosmic.agent.calls")
local Json = require("cosmic.json")
local Served = require("cosmic.agent.served")
local Worker = require("cosmic.agent.worker")

local NONE <const>: {string: Json.Value} = {}
local BUDGET <const>: Worker.Budget = { left = function(): integer? return nil end, over = function(): boolean
  return false
end }

local function test_every_call_of_the_table_reaches_a_part()
  local serve = Served.of({ cwd = "/nonexistent" })
  for _, c in ipairs(Calls.ALL) do
    local answer, why = serve(c.name, NONE, BUDGET)
    assert(answer ~= nil or not tostring(why):find("serves no call", 1, true), c.name .. ": " .. tostring(why))
  end
  local _, unknown = serve("git.nope", NONE, BUDGET)
  assert(tostring(unknown):find("serves no call \"git.nope\": it serves history", 1, true) ~= nil, tostring(unknown))
end

local function test_a_part_the_program_gives_is_refused_without_it()
  local serve = Served.of({ cwd = "/nonexistent" })
  local _, why = serve("session.start", { task = "x" }, BUDGET)
  assert(tostring(why) == "session.start: this session is of no tree of sessions: only serve's are", tostring(why))
  local _, none = serve("terminal.list", NONE, BUDGET)
  assert(tostring(none) == "terminal.list: no frontend gives this chat terminals", tostring(none))
  local listed, _ = serve("mcp.servers", NONE, BUDGET)
  local servers = Json.array_of(listed)
  assert(servers ~= nil and #servers == 0)
end

local function test_a_guard_blocks_before_the_part_serves()
  local serve = Served.of({ cwd = "/nonexistent", guard = function(name: string, _: {string: Json.Value}): string?
    return "no " .. name
  end })
  local _, why = serve("terminal.list", NONE, BUDGET)
  assert(tostring(why) == "Blocked: no terminal.list", tostring(why))
end
