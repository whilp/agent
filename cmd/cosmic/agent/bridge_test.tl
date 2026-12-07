--- cmd.cosmic.agent.bridge: the stream-json lines Claude Code writes, as cosmic takes them, and what the person types,
--- as cosmic answers Claude Code. The lines are the shapes Claude Code 2.1.337 wrote in print mode.

local Bridge = require("cmd.cosmic.agent.bridge")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local Name = require("cmd.cosmic.agent.name")
local BridgeState = require("cmd.cosmic.agent.bridge_state")
local ChatState = require("cmd.cosmic.agent.chat_state")
local TermInput = require("cmd.cosmic.agent.term_input")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Entries = require("cmd.cosmic.agent.chat_entries")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Json = require("cosmic.json")
local Fs = require("cosmic.fs")

local ID <const> = "2f1c0e7a-0000-4000-8000-000000000000"

local function line(value: {string: Json.Value}): string
  return (Json.encode(value)) or "{}"
end

local function decoded(text?: string): {string: Json.Value}
  return Json.object_of((Json.decode(text or ""))) or {}
end

--- Claude Code's echo of a prompt sent, as it takes it (--replay-user-messages).
local function replay(s: BridgeState.State, text: string)
  local _, _ = BridgeState.take(s, line({ type = "user", isReplay = true, message = { role = "user", content = text } }))
end

local function test_a_prompt_goes_to_claude_code_as_a_user_message()
  local s = BridgeState.new(ID)
  local out = BridgeState.typed(s, "fix the build", 7)
  assert(#out == 1 and s.state == "working")
  local sent = decoded(out[1])
  assert(sent["type"] == "user" and sent["session_id"] == ID)
  assert((Json.object_of(sent["message"]) or {})["content"] == "fix the build")
  -- It waits, shown, until Claude Code takes it; then it joins the conversation, typed when it was.
  local shown, ats = ChatState.shown(s)
  assert(#s.messages == 0 and #s.waiting == 1 and #shown == 1 and ats[1] == 7)
  replay(s, "fix the build")
  assert(#s.messages == 1 and s.ats[1] == 7 and #s.waiting == 0)
end

-- A frontend's key: the prompt's entry carries it while it waits and once Claude Code takes it, and the same
-- prompt sent twice goes once.
local function test_a_keyed_prompt_keeps_its_key_from_waiting_to_taken_and_goes_once()
  local s = BridgeState.new(ID)
  local out = BridgeState.typed(s, "[key k1]\nfix the build", 7)
  assert(#out == 1 and (Json.object_of(decoded(out[1])["message"]) or {})["content"] == "fix the build")
  assert(#BridgeState.typed(s, "[key k1]\nfix the build", 8) == 0 and #s.waiting == 1)
  local function key_shown(): string?
    local shown, ats = ChatState.shown(s)
    local view = Json.decode_object(ChatView.view({ terminal = "t1", cwd = "/", state = s.state, messages = shown,
      ats = ats, keys = s.keys, places = ChatState.places(s), kind = Kinds.BRIDGE }, 9))!
    local entries = Json.array_of(view["entries"]) or {}
    local keys = Json.array_of(view["keys"]) or {}
    assert(keys[1] == "k1")
    return Json.string_of((Json.object_of(entries[#entries]) or {})["key"])
  end
  assert(key_shown() == "k1")
  replay(s, "fix the build")
  assert(#s.waiting == 0 and key_shown() == "k1")
end

-- Will: cosmic's own functions never go through to Claude Code, typed bare or with blanks around them (a space
-- before, a newline after, as the mod's line can send them).
local function test_cosmic_functions_never_reach_claude_code()
  local calls: mut {string} = {}
  for _, f in ipairs(Json.array_of(ChatView.functions("cosmic", Kinds.BRIDGE, { asking = true })) or {}) do
    local o = Json.object_of(f) or {}
    local act = Json.string_of(o["act"])
    if act == "send" or act == "stop" then calls[#calls + 1] = Json.string_of(o["call"]) or "" end
  end
  for _, f in ipairs(Kinds.BRIDGE.answers) do
    calls[#calls + 1] = f.call
  end
  assert(#calls >= 8)
  for _, call in ipairs(calls) do
    for _, typed in ipairs({ call, " " .. call, call .. " \n", call .. " some words" }) do
      local s = BridgeState.new(ID)
      for _, out in ipairs(BridgeState.typed(s, typed, 1)) do
        assert(decoded(out)["type"] ~= "user", typed .. " went to Claude Code")
      end
      assert(#s.waiting == 0, typed .. " waits as a prompt")
    end
  end
  -- The loop's own (/exit, /upgrade) match with blanks around them too; Claude Code's own commands still go.
  assert(ChatState.bare(" /exit\n") == "/exit" and ChatState.bare("/upgrade ") == "/upgrade")
  assert(#BridgeState.typed(BridgeState.new(ID), "/compact", 1) == 1)
  -- A key typed after a space stays out of Claude Code too.
  local s = BridgeState.new(ID)
  assert(#BridgeState.typed(s, " /login anthropic sk-ant-x", 1) == 0)
end

local function test_a_reply_written_a_block_at_a_time_is_one_message()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "hi", 1)
  replay(s, "hi")
  local _, live = BridgeState.take(s, line({ type = "stream_event", event = { type = "content_block_delta",
    delta = { type = "text_delta", text = "I'll" } } }))
  assert(live == "live" and s.live[1] == "I'll")
  local _, changed = BridgeState.take(s, line({ type = "assistant", message = { id = "msg_1", role = "assistant",
    content = { { type = "text", text = "I'll run it." } } } }), 2)
  assert(changed == "view" and #s.live == 0)
  local _, _ = BridgeState.take(s, line({ type = "assistant", message = { id = "msg_1", role = "assistant",
    content = { { type = "tool_use", id = "toolu_1", name = "Bash", input = { command = "ls" } } } } }), 2)
  assert(#s.messages == 2, "the second block joins the first")
  assert(#(Json.array_of((Json.object_of(s.messages[2]) or {})["content"]) or {}) == 2)
  -- A subagent's message is its Task call's, not the conversation's.
  local _, _ = BridgeState.take(s, line({ type = "assistant", parent_tool_use_id = "toolu_9", message = { id = "msg_2",
    role = "assistant", content = { { type = "text", text = "inner" } } } }))
  assert(#s.messages == 2)
end

local function test_usage_fills_the_context_and_a_result_ends_the_turn()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "hi")
  replay(s, "hi")
  local _, _ = BridgeState.take(s, line({ type = "stream_event", event = { type = "message_start", message = {
    model = "claude-haiku-5-5", usage = { input_tokens = 1200, cache_read_input_tokens = 3000,
      cache_creation_input_tokens = 0 } } } }))
  assert(s.context == 4200 and s.model == "claude-haiku-5-5")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false, total_cost_usd = 0.5 }))
  assert(s.state == "idle")
  local _ = BridgeState.typed(s, "again")
  replay(s, "again")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "error_during_execution", is_error = true }))
  assert(s.state == "error" and s.error == "error_during_execution")
  -- A prompt sent after a turn's last tool call is taken once the turn ends: the chat stays working until its own
  -- turn ends too.
  local _ = BridgeState.typed(s, "one")
  replay(s, "one")
  local _ = BridgeState.typed(s, "two")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false }))
  assert(s.state == "working" and #s.waiting == 1)
  replay(s, "two")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false }))
  assert(s.state == "idle" and #s.waiting == 0)
end

local function test_a_prompt_sent_during_a_turn_steers_it()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "run it", 1)
  replay(s, "run it")
  local _, _ = BridgeState.take(s, line({ type = "assistant", message = { id = "m1", role = "assistant", content = {
    { type = "tool_use", id = "toolu_1", name = "Bash", input = { command = "sleep 8" } } } } }))
  local _ = BridgeState.typed(s, "also say banana", 3)
  -- Until Claude Code takes it, the view shows it last, waiting.
  local shown, shown_ats = ChatState.shown(s)
  local e = Entries.entries(shown, shown_ats, nil, nil, nil, nil, Kinds.BRIDGE.call)
  local last = Json.object_of(e[#e]) or {}
  assert(last["kind"] == "you" and last["waiting"] == true and last["steered"] == nil)
  -- Claude Code takes it beside the tool result, within the turn: it follows the result, and the turn's one result
  -- ends the chat's work.
  local _, _ = BridgeState.take(s, line({ type = "user", message = { role = "user", content = {
    { type = "tool_result", tool_use_id = "toolu_1", content = "slept" } } } }))
  replay(s, "also say banana")
  assert(#s.waiting == 0 and #s.messages == 4 and s.ats[4] == 3)
  assert((Json.object_of(s.messages[4]) or {})["content"] == "also say banana")
  local after = Entries.entries(s.messages, s.ats, nil, nil, nil, nil, Kinds.BRIDGE.call)
  local steered = Json.object_of(after[#after]) or {}
  assert(steered["kind"] == "you" and steered["steered"] == true and steered["waiting"] == nil)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false }))
  assert(s.state == "idle")
end

-- A choice names its ask by number and id: after a restart numbers start at 1 again, and a choice of the ask that
-- was 1 never answers the new ask 1.
local function test_a_choice_of_an_ask_that_is_gone_answers_nothing()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "write it")
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "req-new", request = {
    subtype = "can_use_tool", tool_name = "Bash", input = { command = "rm -rf build" } } }))
  assert(#BridgeState.typed(s, "/allow 1@req-old") == 0 and #s.asks == 1 and s.note ~= nil)
  local out = BridgeState.typed(s, "/allow 1@req-new")
  assert(#out == 1 and #s.asks == 0)
end

-- Claude Code drops a prompt it has under the same uuid, echoing it: the echo starts no turn here. A new Claude Code
-- is sent only the prompts its session's transcript lacks.
local function test_a_prompt_claude_code_took_already_is_never_sent_again()
  local s = BridgeState.new(ID)
  local out = BridgeState.typed(s, "one")
  local uuid = Json.string_of(decoded(out[1])["uuid"]) or ""
  assert(uuid ~= "" and s.waiting[1]!.uuid == uuid)
  local _ = BridgeState.typed(s, "two")
  local again = BridgeState.again(s, '{"type":"user","uuid":"' .. uuid .. '","message":{}}')
  assert(#again == 1 and Json.string_of(decoded(again[1])["uuid"]) == s.waiting[1]!.uuid)
  assert(#s.messages == 1 and #s.waiting == 1)
  -- An echo of a uuid nothing waits under (a prompt sent again that Claude Code had) changes nothing.
  local _, changed = BridgeState.take(s, line({ type = "user", isReplay = true, uuid = uuid,
    message = { role = "user", content = "one" } }))
  assert(changed == "" and #s.waiting == 1 and #s.messages == 1)
end

local function test_a_permission_waits_and_the_person_answers_it()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "write it")
  local back, _ = BridgeState.take(s, line({ type = "control_request", request_id = "req-1", request = {
    subtype = "can_use_tool", tool_name = "Bash", input = { command = "echo hi > f.txt", description = "Write f.txt" },
    permission_suggestions = { { type = "addRules", behavior = "allow", destination = "localSettings" } } } }))
  assert(#back == 0 and s.state == "blocked")
  local ask = Json.object_of(ChatState.ask_view(s, Kinds.BRIDGE)) or {}
  assert(ask["summary"] == "Write f.txt" and ask["n"] == 1)
  local choices = Json.array_of(ask["choices"]) or {}
  assert(#choices == 3 and (Json.object_of(choices[2]) or {})["call"] == "/always 1@req-1")
  local out = BridgeState.typed(s, "/always")
  assert(#out == 1 and #s.asks == 0 and s.state == "working")
  local response = decoded(out[1])
  local inner = Json.object_of((Json.object_of(response["response"]) or {})["response"]) or {}
  assert(inner["behavior"] == "allow" and inner["updatedPermissions"] ~= nil)
  assert((Json.object_of(inner["updatedInput"]) or {})["command"] == "echo hi > f.txt")
  -- An answer with nothing waiting sends nothing, and says so.
  assert(#BridgeState.typed(s, "/allow 4") == 0 and s.note ~= nil)
end

local function test_a_denial_says_why_and_a_question_takes_its_option()
  local s = BridgeState.new(ID)
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "a", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "rm -rf /" } } }))
  local denied = Json.object_of((Json.object_of(decoded(BridgeState.typed(s, "/deny 1 too much")[1])["response"]) or {})["response"]) or {}
  assert(denied["behavior"] == "deny" and denied["message"] == "The person denied this: too much")
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "b", request = { subtype = "can_use_tool",
    tool_name = "AskUserQuestion", input = { questions = { { question = "Which?", options = { { label = "Red" },
      { label = "Blue" } } } } } } }))
  local ask = Json.object_of(ChatState.ask_view(s, Kinds.BRIDGE)) or {}
  assert(ask["summary"] == "Which?" and #(Json.array_of(ask["choices"]) or {}) == 3 and ask["typing"] == "Or type an answer")
  local answered = Json.object_of((Json.object_of(decoded(BridgeState.typed(s, "/answer 2 2")[1])["response"]) or {})["response"]) or {}
  local input = Json.object_of(answered["updatedInput"]) or {}
  assert((Json.object_of(input["answers"]) or {})["Which?"] == "Blue")
end

local function test_a_line_typed_while_an_ask_waits_answers_it()
  local s = BridgeState.new(ID)
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "a", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "rm -rf build" }, tool_use_id = "toolu_1" } }))
  local out = BridgeState.typed(s, "use make clean", 50)
  -- The answer is kept, by the tool call's id, and waits to be saved; a resumed chat takes it back.
  local kept = Json.object_of(s.asked["toolu_1"]) or {}
  assert(kept["answer"] == "denied" and kept["said"] == "use make clean" and kept["at"] == 50)
  assert(s.asked_changed)
  local back = BridgeState.new(ID)
  ChatState.load_asked(back, ChatState.asked_text(s))
  assert((Json.object_of(back.asked["toolu_1"]) or {})["said"] == "use make clean")
  -- Once the chat holds messages, only answers to their asks are taken back.
  local held = BridgeState.new(ID)
  held.messages = { { role = "assistant", content = { { type = "tool_use", id = "toolu_2", name = "Bash", input = Json.array() } } } }
  ChatState.load_asked(held, ChatState.asked_text(s))
  assert(held.asked["toolu_1"] == nil)
  local denied = Json.object_of((Json.object_of(decoded(out[1])["response"]) or {})["response"]) or {}
  assert(#out == 1 and #s.asks == 0 and #s.messages == 0)
  assert(denied["behavior"] == "deny" and denied["message"] == "The person denied this: use make clean")
  assert(denied["interrupt"] == nil)
  -- A question takes the line as its answer.
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "b", request = { subtype = "can_use_tool",
    tool_name = "AskUserQuestion", input = { questions = { { question = "Which?", options = { { label = "Red" } } } } } } }))
  local answered = Json.object_of((Json.object_of(decoded(BridgeState.typed(s, "green")[1])["response"]) or {})["response"]) or {}
  assert((Json.object_of((Json.object_of(answered["updatedInput"]) or {})["answers"]) or {})["Which?"] == "green")
  -- With nothing waiting, a line is a prompt again.
  assert(decoded(BridgeState.typed(s, "hello")[1])["type"] == "user")
  -- A line starting with a slash Claude Code knows (or a path) answers a waiting ask too.
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "c", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "ls /usr" }, tool_use_id = "toolu_3" } }))
  local slashed = Json.object_of((Json.object_of(decoded(BridgeState.typed(s, "/usr is wrong")[1])["response"]) or {})["response"]) or {}
  assert(slashed["behavior"] == "deny" and #s.asks == 0)
  -- A prompt with comments is a prompt: the ask still waits, and so does the chat.
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "d", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "ls" }, tool_use_id = "toolu_4" } }))
  local state = s.state
  local queued = BridgeState.typed(s, '[quote reply "ls"] why ls?')
  assert(decoded(queued[1])["type"] == "user" and #s.asks == 1 and s.state == state)
end

local function test_stop_interrupts_and_other_requests_are_refused()
  local s = BridgeState.new(ID)
  local stop = decoded(BridgeState.typed(s, "/stop")[1])
  assert(stop["type"] == "control_request" and (Json.object_of(stop["request"]) or {})["subtype"] == "interrupt")
  -- A permission waiting is denied first, so Claude Code stops waiting for it.
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "p", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "ls" } } }))
  local both = BridgeState.typed(s, "/stop")
  assert(#both == 2 and #s.asks == 0 and decoded(both[1])["type"] == "control_response")
  local back, _ = BridgeState.take(s, line({ type = "control_request", request_id = "h", request = { subtype = "hook_callback" } }))
  local refused = Json.object_of(decoded(back[1])["response"]) or {}
  assert(refused["subtype"] == "error" and refused["request_id"] == "h")
end

local function test_a_cancel_takes_back_the_ask_and_two_questions_are_refused()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "go")
  local _, _ = BridgeState.take(s, line({ type = "control_request", request_id = "a", request = { subtype = "can_use_tool",
    tool_name = "Bash", input = { command = "ls" } } }))
  assert(s.state == "blocked")
  local _, changed = BridgeState.take(s, line({ type = "control_cancel_request", request_id = "a" }))
  assert(changed == "view" and #s.asks == 0 and s.state == "working")
  local back, _ = BridgeState.take(s, line({ type = "control_request", request_id = "q", request = { subtype = "can_use_tool",
    tool_name = "AskUserQuestion", input = { questions = { { question = "One?" }, { question = "Two?" } } } } }))
  local denied = Json.object_of((Json.object_of(decoded(back[1])["response"]) or {})["response"]) or {}
  assert(denied["behavior"] == "deny" and #s.asks == 0 and s.state == "working")
end

local function test_stop_ends_the_turn_and_a_prompt_sent_still_runs()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "one")
  replay(s, "one")
  local _ = BridgeState.typed(s, "two")
  local _ = BridgeState.typed(s, "/stop")
  assert(s.note == ChatView.STOPPING)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "error_during_execution", is_error = true }))
  assert(s.state == "working" and s.note == ChatView.STOPPED and s.error == nil and not s.stopping)
  -- The next turn starting puts "Stopped." away.
  replay(s, "two")
  assert(s.note == nil)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success" }))
  assert(s.state == "idle" and #s.messages == 2)
end

local function test_a_stop_says_stopping_only_where_a_turn_will_end()
  local s = BridgeState.new(ID)
  -- Nothing runs or waits: no result would put "Stopping…" away.
  local _ = BridgeState.typed(s, "/stop")
  assert(s.note == nil and not s.stopping)
  -- Sent, not yet taken: Claude Code ends that turn, and its end is no failure.
  local _ = BridgeState.typed(s, "one")
  local _ = BridgeState.typed(s, "/stop")
  assert(s.note == ChatView.STOPPING and s.stopping)
  replay(s, "one")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "error_during_execution", is_error = true }))
  assert(s.state == "idle" and s.note == ChatView.STOPPED and s.error == nil)
end

local function test_a_prompt_that_could_not_be_sent_is_taken_back()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "hello", 3)
  ChatState.take_back(s)
  assert(#s.waiting == 0 and #s.messages == 0 and s.state == "idle")
end

local function test_typed_bytes_split_into_lines_pastes_and_esc()
  local rest, input = TermInput.split("hi\r\nthere", {}, false)
  assert(input == "hi" and rest == "there")
  -- A paste is one input, however many lines it holds.
  local pasting = {}
  rest, input = TermInput.split("\27[200~one\n", pasting, false)
  assert(input == nil and rest == "" and #pasting == 1)
  rest, input = TermInput.split("two\27[201~\n", pasting, false)
  assert(input == "one\ntwo" and rest == "")
  -- An Esc at the end waits for the next read, unless none came.
  rest, input = TermInput.split("\27", {}, false)
  assert(input == nil and rest == "\27")
  rest, input = TermInput.split("\27", {}, true)
  assert(input == "\27" and rest == "")
  -- Esc O and Esc [ begin keys, not Esc; blank lines are skipped.
  rest, input = TermInput.split("\27OA\n\nok\n", {}, false)
  assert(input == "\27OA" and rest == "\nok\n")
  rest, input = TermInput.split(rest, {}, false)
  assert(input == "ok" and rest == "")
end

local function test_the_transcript_gives_the_conversation_back()
  local text = table.concat({
    line({ type = "queue-operation", operation = "enqueue" }),
    line({ type = "user", message = { role = "user", content = "TOOL run echo" } }),
    line({ type = "attachment" }),
    line({ type = "assistant", message = { id = "m1", role = "assistant", model = "claude-x",
      content = { { type = "text", text = "ok" } } } }),
    line({ type = "assistant", message = { id = "m1", role = "assistant", content = { { type = "tool_use", id = "t1",
      name = "Bash", input = { command = "ls" } } } } }),
    line({ type = "attachment", timestamp = "2026-12-06T05:53:49.351Z", attachment = { type = "queued_command",
      prompt = "also say banana" } }),
    line({ type = "assistant", isSidechain = true, message = { id = "m9", role = "assistant", content = "inner" } }),
    line({ type = "user", message = { role = "user", content = { { type = "tool_result", tool_use_id = "t1", content = "a" } } } }),
  }, "\n")
  local s = BridgeState.new(ID)
  BridgeState.load_history(s, text)
  assert(#s.messages == 4 and #s.ats == 4, tostring(#s.messages))
  assert((Json.object_of(s.messages[3]) or {})["content"] == "also say banana" and (s.ats[3] or 0) > 0)
  assert(s.model == "claude-x")
end

local function test_a_long_chat_holds_only_the_newest_messages()
  local s = BridgeState.new(ID)
  local keep = Entries.MOST_MESSAGES
  local _ = BridgeState.typed(s, "fix the build", 1)
  replay(s, "fix the build")
  local _, _ = BridgeState.take(s, line({ type = "assistant", message = { id = "m1", role = "assistant", content = {
    { type = "tool_use", id = "toolu_old", name = "Bash", input = { command = "ls" } } } } }))
  s.asked["toolu_old"] = { answer = "allowed", at = 1 }
  for i = 3, 2 * keep + 1 do
    local _ = BridgeState.typed(s, "more " .. tostring(i), i)
    replay(s, "more " .. tostring(i))
  end
  assert(#s.messages == keep, tostring(#s.messages))
  assert(s.dropped == keep + 1 and s.title == "fix the build" and s.asked["toolu_old"] == nil)
  assert(s.ats[#s.ats] == 2 * keep + 1)
  -- The view's ids still count from the chat's first message.
  local e = Entries.entries(s.messages, s.ats, s.asked, s.dropped, nil, nil, Kinds.BRIDGE.call)
  assert((Json.object_of(e[#e]) or {})["id"] == tostring(2 * keep + 1))
end

local function test_claude_code_starts_in_print_mode_asking_cosmic()
  local argv = Bridge.argv({ program = "/bin/claude", session = ID, resume = true, model = "sonnet" })
  local text = table.concat(argv, " ")
  assert(text:find("--replay-user-messages", 1, true) ~= nil)
  assert(text:find("--permission-prompt-tool stdio", 1, true) ~= nil)
  assert(text:find("--resume " .. ID, 1, true) ~= nil and text:find("--model sonnet", 1, true) ~= nil)
  local fresh = table.concat(Bridge.argv({ program = "claude", session = ID, resume = false }), " ")
  assert(fresh:find("--session-id " .. ID, 1, true) ~= nil)
end

local function test_a_prompts_attached_image_goes_as_an_image_block()
  local s = BridgeState.new("abc")
  local png = "\137PNG\r\n\26\n" .. string.rep("x", 10)
  local out = BridgeState.typed(s, "[attach /a/shot.png]\nwhat is it?", 1, function(path: string, _most: integer): string?, string
    if path == "/a/shot.png" then return png, "" end
    return nil, "no such file"
  end)
  assert(#out == 1)
  local sent = assert(Json.object_of((Json.decode(out[1]))))
  local content = assert(Json.array_of(assert(Json.object_of(sent["message"]))["content"]))
  assert(#content == 2)
  local text = assert(Json.object_of(content[1]))
  assert(text["type"] == "text" and text["text"] == "[attached image /a/shot.png (PNG, 18 B)]\nwhat is it?")
  assert(assert(Json.object_of(content[2]))["type"] == "image")
end

local function test_comments_on_an_image_go_with_the_image_to_claude_code()
  local s = BridgeState.new("abc")
  local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\32\0\0\0\16" .. string.rep("x", 84)
  local out = BridgeState.typed(s, "[point /a/shot.png 16 4] bluer\nfix it", 1, function(path: string, _most: integer): string?, string
    if path == "/a/shot.png" then return png, "" end
    return nil, "no such file"
  end)
  local sent = assert(Json.object_of((Json.decode(out[1]!))))
  local content = assert(Json.array_of(assert(Json.object_of(sent["message"]))["content"]))
  assert(#content == 2 and assert(Json.object_of(content[2]))["type"] == "image")
  local text = tostring(assert(Json.object_of(content[1]))["text"])
  assert(text == "[comments on image /a/shot.png (32x16)]\n1. at x=16, y=4 (50% across, 25% down): bluer\nfix it", text)
end

local function test_the_first_turn_that_ends_well_asks_for_a_name_once()
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "List the files here, then tell me which is the server", 1)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "error_during_execution", is_error = true,
    result = "overloaded" }))
  assert(not s.naming, "a failed turn names nothing")
  local _ = BridgeState.typed(s, "again", 2)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false, result = "ok" }))
  assert(s.naming and not s.named)
  -- The chat loop takes the flag and asks the namer, once.
  s.naming, s.named = false, true
  local _ = BridgeState.typed(s, "more", 3)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false, result = "ok" }))
  assert(not s.naming)
end

local function test_rename_names_the_chat_here_alone()
  local s = BridgeState.new(ID)
  local out = BridgeState.typed(s, "/rename   fix login redirect  ", 1)
  assert(#out == 0 and #s.messages == 0, "the line is no prompt")
  assert(s.title == "fix login redirect" and s.named and s.title_changed)
  local _ = BridgeState.typed(s, "/rename", 2)
  assert(s.title == "fix login redirect" and s.note == "Name it: /rename and the name")
  -- Named by the person, the chat asks no namer after its first turn.
  local _ = BridgeState.typed(s, "go", 3)
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false, result = "ok" }))
  assert(not s.naming)
end

local function test_claude_codes_own_rename_in_the_transcript_is_the_title()
  local s = BridgeState.new(ID)
  BridgeState.load_history(s, table.concat({
    line({ type = "user", message = { role = "user", content = "List the files here," } }),
    line({ type = "custom-title", customTitle = "server entry point", sessionId = ID }),
  }, "\n"))
  assert(s.title == "server entry point" and s.named)
end

local function test_a_chat_started_again_shows_the_context_its_transcript_ends_with()
  local s = BridgeState.new(ID)
  local function reply(read: integer): string
    return line({ type = "assistant", message = { role = "assistant", content = { { type = "text", text = "ok" } },
      usage = { input_tokens = 2, cache_read_input_tokens = read, cache_creation_input_tokens = 8 } } })
  end
  BridgeState.load_history(s, table.concat({
    line({ type = "user", message = { role = "user", content = "List the files here," } }), reply(100),
    line({ type = "user", message = { role = "user", content = "and the tests" } }), reply(5000),
  }, "\n"))
  assert(s.context == 5010, tostring(s.context))
end

local function test_the_namer_is_claude_code_in_print_mode_with_no_tools()
  local argv = assert(Bridge.helper_argv(Kinds.BRIDGE, "/bin/claude", "name"))
  local text = table.concat(argv, " ")
  assert(argv[1] == "/bin/claude" and text:find("-p --model haiku --no-session-persistence --tools  ", 1, true) ~= nil)
  assert(argv[#argv - 1] == "--system-prompt" and (argv[#argv] or ""):find("You name coding sessions", 1, true) == 1)
  assert(ChatLoop.line_of("server entry point\n", 60) == "server entry point")
  assert(ChatLoop.line_of("Not logged in · Please run /login", 60) == nil)
  assert(not Name.ok(assert(ChatLoop.line_of("one", 60))))
end

local function test_a_kind_advertises_its_helpers_and_a_turn_is_summed_up()
  -- Claude Code offers both helpers through one-shot print mode; cosmic's chat does its own in its process.
  local summing = assert(Bridge.helper_argv(Kinds.BRIDGE, "/bin/claude", "summarize"))
  assert((summing[#summing] or ""):find("one line alone", 1, true) ~= nil)
  assert(Bridge.helper_argv(Kinds.COSMIC, "/bin/claude", "summarize") == nil)
  assert(Bridge.helper_argv(Kinds.BRIDGE, "/bin/claude", "nothing") == nil)
  assert(ChatLoop.line_of("\"fixed the redirect.\"\n", 120) == "fixed the redirect")
  assert(ChatLoop.line_of("Credit balance is too low", 120) == nil)
  -- A turn that ends asks for a summing up; a new prompt lets the old line go.
  local s = BridgeState.new(ID)
  local _ = BridgeState.typed(s, "fix it")
  replay(s, "fix it")
  local _, _ = BridgeState.take(s, line({ type = "result", subtype = "success", is_error = false, result = "ok" }))
  assert(s.summing)
  s.summing, s.summary = false, "fixed it"
  local _ = BridgeState.typed(s, "and the docs")
  assert(s.summary == nil and not s.summing)
end

local function test_a_login_line_never_goes_to_claude_code()
  local s = BridgeState.new(ID)
  -- With no keeper the line is still held back, even while an ask waits for a reason.
  assert(#BridgeState.typed(s, "/login anthropic sk-secret") == 0 and #s.messages == 0)
  local note = s.note!
  assert(note:find("sk-secret", 1, true) == nil)
  local kept: mut {string} = {}
  s.login = function(typed: string): string
    kept[#kept + 1] = typed
    return "kept the Anthropic key"
  end
  assert(#BridgeState.typed(s, "/login anthropic sk-secret") == 0 and #s.messages == 0)
  assert(kept[1] == "/login anthropic sk-secret" and s.note == "kept the Anthropic key")
end

--- With no effort named, the chat shows Claude Code's own: its settings' effortLevel, else medium.
local function test_the_effort_comes_from_claude_codes_settings(tmp: string)
  local env = function(name: string): string?
    return if name == "CLAUDE_CONFIG_DIR" then tmp else nil end
  end
  assert(Bridge.effort(env) == "medium")
  assert(Bridge.effort(function(_: string): string? return nil end) == "medium")
  assert(Fs.write(tmp .. "/settings.json", '{"effortLevel": "high"}'))
  assert(Bridge.effort(env) == "high")
end

--- /agent's Not open lists a folder's Claude Code sessions: each transcript, titled as the bridge named it, else as
--- the transcript says; one with no prompt never began.
local function test_the_sessions_of_a_folder_come_from_its_transcripts(tmp: string)
  local env = function(name: string): string?
    return if name == "CLAUDE_CONFIG_DIR" then tmp .. "/claude" else nil end
  end
  local dir = tmp .. "/claude/projects/-home-me-proj"
  assert(Fs.mkdirs(dir))
  assert(Fs.mkdirs(tmp .. "/data/agent/claude"))
  local a, b, c = "aaaaaaaa-0000-4000-8000-000000000001", "bbbbbbbb-0000-4000-8000-000000000002", "cccccccc-0000-4000-8000-000000000003"
  assert(Fs.write(dir .. "/" .. a .. ".jsonl", line({ type = "user", message = { role = "user", content = "fix the flaky test\nplease" } }) .. "\n"))
  assert(Fs.write(dir .. "/" .. b .. ".jsonl", line({ type = "user", message = { role = "user", content = "hi" } }) .. "\n"))
  assert(Fs.write(tmp .. "/data/agent/claude/" .. b .. ".title", "Greeting chat\n"))
  assert(Fs.write(dir .. "/" .. c .. ".jsonl", line({ type = "system", subtype = "init" }) .. "\n"))
  local got = Bridge.sessions(env, tmp .. "/data", "/home/me/proj", 10)
  assert(#got == 2, tostring(#got))
  local titles: mut {string: string} = {}
  for _, one in ipairs(got) do
    titles[one.id] = one.title
    assert(one.at > 0)
  end
  assert(titles[a] == "fix the flaky test" and titles[b] == "Greeting chat", titles[a])
  assert(#Bridge.sessions(env, nil, "/home/me/other", 10) == 0)
end

--- A skill's instructions, which Claude Code adds as a user message after the Skill call, are the call's output, not a
--- prompt the person typed: live, and from a transcript.
local function test_a_skills_instructions_are_its_calls_output_not_a_prompt()
  local use = line({ type = "assistant", message = { id = "m1", role = "assistant", content = {
    { type = "tool_use", id = "toolu_1", name = "Skill", input = { skill = "ship" } } } } })
  local result = line({ type = "user", message = { role = "user", content = {
    { type = "tool_result", tool_use_id = "toolu_1", content = "Launching skill: ship" } } } })
  local function check(s: BridgeState.State)
    local e = Entries.entries(s.messages, s.ats, nil, nil, nil, nil, Kinds.BRIDGE.call)
    local text = Json.encode(e) or ""
    for _, one in ipairs(e) do
      assert((Json.object_of(one) or {})["kind"] ~= "you", text)
    end
    assert(text:find("Base directory for this skill", 1, true) ~= nil, text)
  end
  local live = BridgeState.new(ID)
  local _, _ = BridgeState.take(live, use)
  local _, _ = BridgeState.take(live, result)
  local _, _ = BridgeState.take(live, line({ type = "user", isSynthetic = true, message = { role = "user", content = {
    { type = "text", text = "Base directory for this skill: /x" } } } }))
  check(live)
  local loaded = BridgeState.new(ID)
  BridgeState.load_history(loaded, table.concat({ use, result,
    line({ type = "user", isMeta = true, sourceToolUseID = "toolu_1", message = { role = "user", content = {
      { type = "text", text = "Base directory for this skill: /x" } } } }) }, "\n"))
  check(loaded)
end
