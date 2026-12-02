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
local function test_a_config_is_written_as_flags()
local function test_what_a_change_widens()
local function test_a_role_is_kept_as_json_and_flags_and_restarts()
local function test_a_restart_is_for_a_held_field()
local function test_describe_names_each_change()
local function test_merge_keeps_what_is_unset()
local function test_a_session_keeps_its_config()
local function test_a_config_replaces_the_flags_it_sets()
local function test_a_tight_config_takes_out_what_widens()
