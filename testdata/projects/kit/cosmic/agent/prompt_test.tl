--- The system prompt: its tools, rules, project context and directory.

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local AgentMcp = require("cosmic.agent.mcp")
local Fs = require("cosmic.fs")
local type Json = require("cosmic.json")
local Prompt = require("cosmic.agent.prompt")
local Test = require("cosmic.test")
local Tools = require("cosmic.agent.tools")

Test.policy{ env = { "TMPDIR" } }

local scratch = agent_fixture.scratch

local NO_PROPERTIES <const>: {string: Json.Value} = {}

--- A tool of the tests' own, for the model, with a rule of its own.
local NOTE <const>: Tools.Tool = { name = "note", snippet = "Note a word", guidelines = { "Note what matters." },
  description = "Notes a word.", schema = { type = "object", properties = NO_PROPERTIES },
  run = function(_: Tools.Object, _: Tools.Context): Tools.Result
    return { text = "", is_error = false }
  end }

local function test_the_prompt_lists_tools_rules_and_context_by_relative_path()
  local dir = scratch()
  assert(Fs.mkdirs(dir .. "/sub"))
  assert(Fs.write(dir .. "/AGENTS.md", "top rules"))
  assert(Fs.write(dir .. "/CLAUDE.md", "not read: AGENTS.md is"))
  assert(Fs.write(dir .. "/sub/CLAUDE.md", "sub rules"))
  local mine: mut {Prompt.Context} = {}
  for _, c in ipairs(Prompt.contexts(dir .. "/sub")) do
    if c.path:sub(1, #dir) == dir then mine[#mine + 1] = c end
  end
  assert(#mine == 2 and mine[1].path == dir .. "/AGENTS.md" and mine[2].content == "sub rules")
  local p = Prompt.build(dir .. "/sub", mine, { tools = Tools.all() })
  assert(p:find("^You are a coding assistant running inside cosmic agent") ~= nil)
  assert(p:find("<tools>\n- run: ", 1, true) ~= nil, p)
  assert(p:find("- Each tool's output is kept in sessions.db", 1, true) ~= nil, p)
  assert(p:find('<project_instructions path="../AGENTS.md">\ntop rules\n</project_instructions>', 1, true) ~= nil, p)
local function test_code_mode_adds_no_section_to_the_prompt()
local function test_the_prompt_names_the_tools_offered_and_whether_programs_run()
local function test_the_prompt_is_exactly_its_sections()
local function test_the_prompt_lists_the_tools_code_may_call()
local function test_a_prompt_that_offers_run_lists_the_modules_a_snippet_may_require()
local function test_a_prompt_whose_binary_withholds_its_docs_lists_no_modules()
