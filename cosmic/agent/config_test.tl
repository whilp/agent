-- cosmic.agent.config: a session's settings as JSON and as flags, and what a change widens.

local Config = require("cosmic.agent.config")
local Sessions = require("cosmic.agent.sessions")
local Test = require("cosmic.test")

Test.policy{}

local function test_a_config_round_trips_through_json()
  local c: Config.Settings = { model = "opus", effort = "high", sandbox = "read", network = true,
    connect = { "127.0.0.1:8123" }, grants = { "/data:rw" }, commands = false, modules = "cosmic", budget = "turns=5", mcp = "m.json" }
  local text = assert(Config.encode(c))
  local back = assert(Config.decode(text))
  assert(assert(Config.encode(back)) == text)
  assert(back.grants![1] == "/data:rw" and back.commands == false)
  assert(assert(Config.encode({})) == "{}")
end

local function test_a_bad_config_is_refused()
  local _, why = Config.decode('{"colour":"red"}')
  assert(why:find("no setting colour", 1, true) ~= nil, why)
  _, why = Config.decode('{"effort":"loud"}')
  assert(why:find("effort is low", 1, true) ~= nil, why)
  local text, bad = Config.encode({ sandbox = "off", network = true })
  assert(text == nil and bad:find("sandbox off", 1, true) ~= nil, bad)
  _, why = Config.decode('{"network":"yes"}')
  assert(why:find("true or false", 1, true) ~= nil, why)
  text, bad = Config.encode({ grants = { "/x:rq" } })
  assert(text == nil and bad:find("rwxc", 1, true) ~= nil, bad)
end

local function test_a_default_is_checked_as_a_config_is()
  assert(Config.default("effort", "xhigh"))
  local ok, why = Config.default("effort", "loud")
  assert(not ok and why:find("effort is low", 1, true) ~= nil, why)
  assert(Config.default("model", "anthropic/claude-haiku-4.5") and Config.default("model", "opus"))
  ok, why = Config.default("model", "two words")
  assert(not ok and why:find("model is", 1, true) ~= nil, why)
  ok, why = Config.default("sandbox", "read")
  assert(not ok and why:find("no default", 1, true) ~= nil, why)
end

local function test_flags_and_config_go_both_ways()
  local c: Config.Settings = { model = "sonnet", sandbox = "read", network = true, connect = { "a:1", "b:2" }, commands = true, budget = "cost=1" }
  local flags = Config.flags(c)
  assert(table.concat(flags, " ") == "--model sonnet --sandbox read --network --connect a:1 --connect b:2 --commands --budget cost=1")
  local parsed = Config.of_flags({ "--sandbox=write", "--port", "9", "--grant", "/x:w", "--network", "--new" })
  local back = parsed.settings
  assert(back.sandbox == "write" and back.network == true and back.grants![1] == "/x:w")
  assert(table.concat(parsed.rest, " ") == "--port 9 --new")
end

local function test_what_a_change_widens()
  local from: Config.Settings = { sandbox = "read", grants = { "/a:r" }, connect = { "h:1" } }
  assert(#Config.widens(from, { model = "opus", effort = "max" }) == 0)
  assert(#Config.widens(from, { sandbox = "read", grants = { "/a:r" } }) == 0)
  assert(#Config.widens(from, { network = false, commands = false }) == 0)
  local wide = Config.widens(from, { sandbox = "write", network = true, commands = true, connect = { "h:1", "k:2" },
    grants = { "/a:rw", "/b:r" }, budget = "turns=9" })
  assert(table.concat(wide, ";") == "sandbox: read → write;network: off → on;commands: off → on;connect: + k:2;" ..
      "grant: /a:r → rw;grant: + /b:r;budget: turns=9", table.concat(wide, ";"))
  -- Narrowing is not wider, and a default sandbox is write.
  assert(#Config.widens({}, { sandbox = "read" }) == 0)
  assert(#Config.widens({}, { sandbox = "off" }) == 1)
end

local function test_a_role_is_kept_as_json_and_flags_and_restarts()
  local text = assert(Config.encode({ role = "tutorial" }))
  assert(text == '{"role":"tutorial"}' and assert(Config.decode(text)).role == "tutorial", text)
  assert(table.concat(Config.flags({ role = "tutorial" }), " ") == "--role tutorial")
  assert(Config.of_flags({ "--role", "tutorial" }).settings.role == "tutorial")
  assert(table.concat(Config.apply({ "rpc", "--role", "x" }, { role = "tutorial" }), " ") == "rpc --role tutorial")
  assert(Config.restarts({}, { role = "tutorial" }) and #Config.widens({}, { role = "tutorial" }) == 0)
  local bad, why = Config.encode({ role = "no such" })
  assert(bad == nil and why:find("role", 1, true) ~= nil, why)
end

local function test_a_restart_is_for_a_held_field()
  assert(not Config.restarts({ sandbox = "read" }, { model = "opus", effort = "low" }))
  assert(not Config.restarts({ sandbox = "read" }, { sandbox = "read" }))
  assert(Config.restarts({ sandbox = "read" }, { sandbox = "write" }))
  assert(Config.restarts({}, { network = true }))
  assert(not Config.restarts({ network = true }, { network = true }))
end

local function test_describe_names_each_change()
  local lines = Config.describe({ sandbox = "read" }, { sandbox = "write", network = true, model = "opus" })
  assert(table.concat(lines, ";") == "model: default → opus;sandbox: read → write;network: off → on", table.concat(lines, ";"))
  assert(#Config.describe({ network = true }, { network = true }) == 0)
end

local function test_merge_keeps_what_is_unset()
  local m = Config.merge({ sandbox = "read", network = true }, { network = false, effort = "low" })
  assert(m.sandbox == "read" and m.network == false and m.effort == "low")
end

local function test_a_session_keeps_its_config()
  local db = assert(Sessions.open(":memory:"))
  local id = assert(Sessions.start(db, "/", "m", 0))
  local none = assert(Sessions.config(db, id))
  assert(Config.encode(none) == "{}")
  assert(Sessions.set_config(db, id, { sandbox = "read", commands = false }))
  local got = assert(Sessions.config(db, id))
  assert(got.sandbox == "read" and got.commands == false)
  local ok, why = Sessions.set_config(db, 999, {})
  assert(not ok and why:find("no session 999", 1, true) ~= nil, why)
  local missing, miss_why = Sessions.config(db, 999)
  assert(missing == nil and miss_why:find("no session", 1, true) ~= nil, miss_why)
  assert(db:close())
end

local function test_a_config_replaces_the_flags_it_sets()
  local base = { "--model", "opus", "--sandbox=write", "--network", "--connect", "a:1", "--commands", "--port", "9", "--new" }
  local got = Config.apply(base, { sandbox = "read", network = false, connect = { "b:2" }, effort = "high" })
  assert(table.concat(got, " ") == "--model opus --commands --port 9 --new --effort high --sandbox read --connect b:2",
    table.concat(got, " "))
  assert(table.concat(Config.apply(base, {}), " ") == table.concat(base, " "))
end

--- What a session manager's root is held to takes out the flags that widen, whatever was given.
local function test_a_tight_config_takes_out_what_widens()
  local tight: Config.Settings = { sandbox = "read", network = false, commands = false, modules = "none", connect = {}, grants = {} }
  local base = { "agent", "rpc", "--commands", "--network", "--grant", "/x:w", "--connect", "a:1", "--sandbox", "write", "--mcp", "m.json" }
  local got = Config.apply(base, tight)
  assert(table.concat(got, " ") == "agent rpc --mcp m.json --sandbox read --modules none", table.concat(got, " "))
  assert(#Config.widens(tight, { sandbox = "write" }) == 1)
end
