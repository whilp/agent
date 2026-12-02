--- The MCP config of cosmic agent ([`cosmic.agent.mcp`]): what it takes and what it refuses.
local AgentMcp = require("cosmic.agent.mcp")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local type Failure = require("cosmic.failure")
local Poll = require("cosmic.poll")
local Sandbox = require("cosmic.sandbox")
local Test = require("cosmic.test")

--- A server that never replies, and one that ends saying why: the system's programs.
Test.policy{ profiles = { "system" } }

--- The servers of the config `text`, or why there are none, as a test reads it.
local function loaded(tmp: string, text: string): ({AgentMcp.Server}) | (nil, Failure)
  local path = tmp .. "/mcp.json"
  assert(Fs.write(path, text))
  return AgentMcp.load(path)
end

local function test_a_config_names_servers_over_stdio_and_http_sandboxed_by_default(tmp: string)
  local servers = assert(loaded(tmp, [[{"servers": {
    "notes": {"command": ["/usr/bin/notes-mcp", "--dir", "/n"], "description": "my notes",
              "policy": {"grants": [{"path": "/tmp", "letters": "r"}, {"env": "NOTES_KEY"}]}},
    "docs": {"url": "https://docs.example.com/mcp"},
    "mine": {"command": ["/opt/srv"], "sandbox": "off"}
  }}]]))
  assert(#servers == 3)
  local docs, mine, notes = servers[1], servers[2], servers[3]
  assert(docs.name == "docs" and docs.url == "https://docs.example.com/mcp" and docs.policy == nil)
  assert(mine.name == "mine" and mine.policy == nil and assert(mine.command)[1] == "/opt/srv")
  assert(notes.name == "notes" and notes.description == "my notes" and assert(notes.command)[3] == "/n")
  local policy = assert(notes.policy)
  assert(assert(policy.setup).tmp == true and Sandbox.env(policy)[1] == "NOTES_KEY", "the config's policy is merged with the default")
  local granted = false
  for _, grant in ipairs(Sandbox.paths(policy)) do
    if grant.path == "/tmp" then granted = true end
  end
  assert(granted and #(policy.grants or {}) > 1, "the system profile's grants are merged in")
  local bare = assert(loaded(tmp, '{"servers": {"plain": {"command": ["/p"]}}}'))
local function test_a_config_it_cannot_follow_is_refused_naming_what(tmp: string)
local function test_a_server_not_configured_is_named_so(tmp: string)
local function test_a_program_the_tools_could_write_is_not_run(tmp: string)
local function test_a_call_cut_off_ends_its_server(tmp: string)
local function test_a_server_that_ends_unanswered_tells_the_end_of_its_standard_error(tmp: string)
