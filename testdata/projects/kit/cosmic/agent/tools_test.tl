--- The tools as values: run, the one an agent offers, and a tool of one's own.

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Json = require("cosmic.json")
local Sessions = require("cosmic.agent.sessions")
local Test = require("cosmic.test")
local Tools = require("cosmic.agent.tools")

Test.policy{ env = { "TMPDIR", "COSMIC_RUN_TEXT_DROP" } }

local keyed = agent_fixture.keyed
local scratch = agent_fixture.scratch

local function test_a_run_that_ended_in_a_call_is_settled()
  local db = assert(Sessions.open(scratch() .. "/sessions.db"))
  local id = assert(Sessions.start(db, "/", "m", 0))
  local s = Agent.new({ model = "m", effort = "low", sign = keyed("k"), system = "", cwd = "/", db = db, id = id,
    messages = {
      { role = "user", content = "go" },
      { role = "assistant", content = { { type = "tool_use", id = "t9", name = "bash", input = { command = "x" } } } },
    } })
  assert(s:settle())
  assert(#s.messages == 3 and assert(Json.encode(s.messages[3])):find('"tool_use_id":"t9"', 1, true) ~= nil)
  assert(s:settle() and #s.messages == 3)
  local loaded = assert(Sessions.load(db, id))
  assert(#loaded.messages == 1 and loaded.model == "m")
  local _, _ = db:close()
end

local function names(tools: {Tools.Tool}): string
  local out: mut {string} = {}
  for _, t in ipairs(tools) do
    out[#out + 1] = t.name
  end
  return table.concat(out, " ")
end

local function test_the_run_description_is_its_template_filled()
  local tool = assert(Tools.find(Tools.all(), "run"), "run is a tool")
local function test_a_bullet_is_dropped_from_the_run_text_by_its_prefix()
local function test_tools_are_values_to_pick_and_make()
local function test_the_definitions_mark_the_cache_and_name_host_bash_with_commands()
