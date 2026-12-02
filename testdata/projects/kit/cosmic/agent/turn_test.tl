--- The agent's turn as it runs a tool: each output kept before it is shown, the note that names a cut output's
--- whole, and the user's stop and steer. The tool is the tests' own ([`agent_fixture.SAY`]).

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local Test = require("cosmic.test")

Test.policy{ env = { "TMPDIR" } }

local said = agent_fixture.said
local text_reply = agent_fixture.text_reply
local say_call = agent_fixture.say_call
local function kept(replies: {Json.Value}, messages?: {Json.Value}, model?: string): Agent.Session, Api,
                    Sqlite.Handle
  local k = agent_fixture.kept(replies, messages, model)
  return k.session, k.api, k.db
end
local type Api = agent_fixture.Api

local function test_each_output_is_kept_before_it_is_shown()
  local s, _, db = kept({ { content = { say_call("t1", "one") }, stop_reason = "tool_use" }, text_reply("ok") })
  local found, kept_messages = 0, 0
  s.on = function(e: Agent.Event)
    if e.kind == "result" then
      local answer = assert(Sessions.answer(db, assert(s.id), "t1"))
      assert(answer.text == "one", answer.text)
      found = found + 1
    elseif e.kind == "message" then
      local loaded = assert(Sessions.load(db, assert(s.id)))
      assert(#loaded.messages == #s.messages)
      kept_messages = kept_messages + 1
    end
  end
  assert(s:prompt("go"))
  assert(found == 1 and kept_messages == 4, tostring(kept_messages))
  -- A whole output too long to show is kept, with what the model read.
local function test_the_user_stops_and_steers_a_turn()
  ran = 0
  local function steered(t: Agent.Session)
local function test_the_words_stream_to_on_before_the_whole_text()
local function test_a_prompt_of_a_picture_is_kept_with_it()
