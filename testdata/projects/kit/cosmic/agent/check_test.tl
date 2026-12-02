--- An agent's before and after hooks, and the checks of cosmic.agent.check.

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Check = require("cosmic.agent.check")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Test = require("cosmic.test")
local Tools = require("cosmic.agent.tools")

Test.policy{ env = { "TMPDIR" }, profiles = { "system" } }

local keyed = agent_fixture.keyed
local said = agent_fixture.said
local scratch = agent_fixture.scratch

--- A tool call to make: the tool's name and its input.
local record Asked
  name: string
  input: Json.Value
end

--- A reply that calls each of `calls`.
local function calling(calls: {Asked}): Json.Value
  local content: mut {Json.Value} = {}
  for i, c in ipairs(calls) do
    content[#content + 1] = { type = "tool_use", id = "t" .. tostring(i), name = c.name, input = c.input }
  end
  return { content = Json.array(content), stop_reason = "tool_use" }
end

local DONE <const>: Json.Value = { content = { { type = "text", text = "done" } }, stop_reason = "end_turn" }

--- What a tool of one `path` touches, from `cwd`: that path, once for each of `actions`.
local function touches(actions: {string}): function(input: Tools.Object, cwd: string): {Tools.Touch}
  return function(input: Tools.Object, cwd: string): {Tools.Touch}
    local path = input["path"]
    if not path is string then return {} end
    local full = if path:sub(1, 1) == "/" then path else cwd .. "/" .. path end
    local out: mut {Tools.Touch} = {}
local function test_checks_block_calls_and_after_changes_results()
    if e.kind == "text" then error("a bug in the UI") end
local function test_a_hook_that_raises_fails_closed()
    if call.name == "write" then error("no rule for write") end
  s.after = function(_: Agent.Call, _: Tools.Result): Tools.Result? error("broken") end
    paths = function(_: Tools.Object, _: string): {Tools.Touch} error("no paths here") end }
local function test_paths_are_checked_as_granted()
  local check = Check.paths({ grants = { { path = "/a/b", letters = "r" } } })
  local function asked(path: string): string?
  local system = Check.paths({ grants = { { profile = "system" } } })
  local function read_of(path: string): string?
local function test_ask_blocks_what_the_user_says_no_to()
