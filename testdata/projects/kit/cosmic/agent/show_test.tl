--- How the agent's events are shown: at a terminal, and as lines of JSON.

local Agent = require("cosmic.agent")
local Json = require("cosmic.json")
local Sessions = require("cosmic.agent.sessions")
local Show = require("cosmic.agent.show")
local Test = require("cosmic.test")

Test.policy{}

--- What [`Show.text`] writes for `events`: the lines to its out, and to its err.
local function shown(events: {Agent.Event}): {string}, {string}
  local outs: mut {string} = {}
  local errs: mut {string} = {}
  local text = Show.text(function(line: string) outs[#outs + 1] = line end,
    function(line: string) errs[#errs + 1] = line end)
  for _, e in ipairs(events) do
    text(e)
  end
  return outs, errs
end

local EVENTS <const>: {Agent.Event} = {
  { kind = "text", text = "hi" },
  { kind = "tool", name = "read", input = { path = "a.tl", offset = 3 } },
  { kind = "result", name = "read", result = { text = "fine", is_error = false } },
  { kind = "result", name = "edit", result = { text = "no match\nfor this", is_error = true } },
  { kind = "message", message = { role = "user", content = "go" } },
}

local function test_text_shows_words_and_each_call()
  local outs, errs = shown(EVENTS)
  assert(#outs == 1 and outs[1] == "hi", outs[1])
  assert(#errs == 5, tostring(#errs))
  assert(errs[1] == "read a.tl, from line 3", errs[1])
  -- A failure shows in a fence named error; read's result, which is not run's or bash's, shows nothing.
  assert(table.concat(errs, "|", 2) == "```error|no match|for this|```", table.concat(errs, "|"))
  assert(Show.input({ command = "ls", path = "x" }) == "ls")
  assert(Show.input({ n = 1 }) == '{"n":1}', Show.input({ n = 1 }))
  assert(Show.brief(string.rep("x", 100)) == string.rep("x", 77) .. "...")
local function test_json_writes_a_line_an_event_but_text()
local function test_a_picture_in_a_message_is_its_sha_in_an_event()
local function test_a_delta_is_a_json_line_and_not_shown_at_a_terminal()
local function test_text_sends_words_on_the_way_to_err()
local function test_a_run_shows_the_files_its_snippet_changed()
local function test_call_shows_code_commands_and_edits()
local function test_call_shows_code_commands_and_edits()
  local function joined(name: string, input: {string: Json.Value}): string
  -- A layout shows run's code as it lays it out, and one that returns nil shows it as written.
  local function upper(code: string): string? return code:upper() end
  local function upper(code: string): string? return code:upper() end
  local function none(_: string): string? return nil end
local function test_a_fence_outlasts_the_backticks_it_holds()
local function test_diff_keeps_one_line_of_context()
local function test_diff_ignores_one_final_newline()
local function test_diff_tells_far_changes_apart()
local function test_session_shows_as_markdown()
local function test_session_holds_no_control_or_forged_heading()
local function test_json_tells_what_a_snippet_changed()
