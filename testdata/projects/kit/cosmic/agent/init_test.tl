--- The agent loop against a stand-in Messages API: the requests it
--- sends, why it stops, what it keeps of each request, and a turn left
--- unfinished taken up again.

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Auth = require("cosmic.agent.auth")
local Clock = require("cosmic.clock")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local Test = require("cosmic.test")
local Tools = require("cosmic.agent.tools")

Test.policy{ env = { "TMPDIR" }, grants = { { path = "/bin/sh", letters = "r" } } }

local keyed = agent_fixture.keyed
local scratch = agent_fixture.scratch
-- How often a turn is started again.
local RESTARTS <const> = 5

local function api(replies: {Json.Value}): Api, Agent.Send
  local a = agent_fixture.api(replies)
  return a, a.send
end
local said_whole = agent_fixture.said_whole
local sent = agent_fixture.sent
local said = agent_fixture.said
local header = agent_fixture.header
local text_reply = agent_fixture.text_reply
local say_call = agent_fixture.say_call
local function kept(replies: {Json.Value}, messages?: {Json.Value}, model?: string): Agent.Session, Api,
                    Sqlite.Handle
  local k = agent_fixture.kept(replies, messages, model)
  return k.session, k.api, k.db
end
local type Api = agent_fixture.Api

local function test_the_loop_runs_tools_until_the_turn_ends()
local function test_a_layout_lays_out_run_code_before_it_is_kept_shown_and_run()
local function test_an_answer_from_a_tool_ends_the_turn()
local function test_the_effort_is_the_models_own_unless_named()
  assert(Agent.effort(Agent.MODELS.haiku) == "low" and Agent.effort(Agent.MODELS.opus) == Agent.EFFORT)
  local function made(model: string, effort?: string): string
local function test_the_sandbox_layers_are_held_stacked()
local function test_the_loop_says_why_it_stops()
local function test_the_loop_says_why_it_stops()
  local function once(replies: {Json.Value}, sign?: Auth.Sign): boolean, string, Api
