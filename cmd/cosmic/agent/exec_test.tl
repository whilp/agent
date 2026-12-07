--- `cosmic agent exec`, a bridge backend that speaks doc/guides/exec-wire.md with a program it runs: its steps, and
--- the whole chat process against a fake program (a shell script of builtins alone).

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Exec = require("cmd.cosmic.agent.exec")
local ExecState = require("cmd.cosmic.agent.exec_state")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")
-- The tool the chat test starts carries the verbs (agent exec among them).
local type _ = require("cmd.cosmic.verb_list")

Test.policy{ profiles = { "cosmic" }, grants = { { path = "/bin/sh", letters = "r" } } }

local type Object = {string: Json.Value}

local function texts(s: ExecState.State): string
  local out: mut {string} = {}
  for _, m in ipairs(s.messages) do
    local o = Json.object_of(m) or {}
    local content = o["content"]
    if content is string then
      out[#out + 1] = Json.string_of(o["role"])! .. ":" .. content
    else
      for _, b in ipairs(Json.array_of(content) or {}) do
        local block = Json.object_of(b) or {}
        out[#out + 1] = Json.string_of(o["role"])! .. ":" .. (Json.string_of(block["text"]) or
          Json.string_of(block["name"]) or Json.string_of(block["content"]) or "?")
      end
    end
  end
  return table.concat(out, "|")
end

local function event(line: string): Object
  return (assert(Json.object_of((Json.decode(line))), line))
end

local function test_a_prompt_is_taken_streamed_and_answered_and_thinking_is_not_shown()
  local s = ExecState.new("s1", "n")
  local calls = ExecState.typed(s, "hello there")
  assert(#calls == 1 and calls[1]!.method == "SendMessage" and calls[1]!.params["client_message_id"] == "n-1")
  assert(s.state == "working" and #s.waiting == 1)
  assert(ExecState.take(s, event('{"kind":"user_message","cursor":"c1","client_message_id":"n-1",' ..
      '"content":[{"text":"hello there"}]}')) == "view")
  assert(#s.waiting == 0 and s.cursor == "c1")
  assert(ExecState.take(s, event('{"kind":"thinking","cursor":"c2","text":"a secret thought"}')) == "")
  -- Streamed words have no cursor: a Watch again starts after the last event that has one.
  assert(ExecState.take(s, event('{"kind":"text_delta","text":"You said"}')) == "live" and s.cursor == "c2")
  ExecState.take(s, event('{"kind":"assistant_text","cursor":"c3","text":"You said: hello there"}'))
  ExecState.take(s, event('{"kind":"turn_ended","cursor":"c4","status":"completed","input_tokens":40,' ..
      '"cache_read_tokens":2}'))
  assert(s.state == "idle" and s.context == 42 and s.cursor == "c4", s.state)
  assert(texts(s) == "user:hello there|assistant:You said: hello there", texts(s))
  assert(texts(s):find("secret", 1, true) == nil)
end

local function test_a_keyed_prompt_goes_under_its_key_and_sent_twice_goes_once()
  local s = ExecState.new("s1", "n")
  local calls = ExecState.typed(s, "[key k7]\nhello there")
  assert(#calls == 1 and calls[1]!.params["client_message_id"] == "k7")
  -- The same prompt again (a send tried again): nothing more goes.
  assert(#ExecState.typed(s, "[key k7]\nhello there") == 0 and #s.waiting == 1)
end

local QUESTION <const> = '{"kind":"approval_request","cursor":"c1","approval_id":"q1","tool":"AskUserQuestion",' ..
  '"input":{"questions":[{"question":"Which color?","options":[{"label":"red"},{"label":"blue"}]}]}}'

local function test_a_question_is_answered_with_the_answer_decision()
  local s = ExecState.new("s1")
  ExecState.take(s, event(QUESTION))
  assert(#s.asks == 1 and s.state == "blocked")
  local calls = ExecState.typed(s, "/answer 1 2")
  assert(#calls == 1 and calls[1]!.method == "ResolveApproval", tostring(#calls))
  local p = calls[1]!.params
  local answers = Json.object_of(p["answers"]) or {}
  assert(p["decision"] == "answer" and p["approval_id"] == "q1" and answers["Which color?"] == "blue",
    Json.encode(p)!)
  -- The ask stays until the program says it was answered.
  assert(#s.asks == 1)
  ExecState.take(s, event('{"kind":"approval_resolved","cursor":"c2","approval_id":"q1","decision":"answer"}'))
  assert(#s.asks == 0)
end

local function test_an_ask_told_again_is_the_same_ask()
  local s = ExecState.new("s1")
  ExecState.take(s, event(QUESTION))
  assert(ExecState.take(s, event(QUESTION)) == "" and #s.asks == 1, tostring(#s.asks))
end

local function test_a_denial_says_why_and_stop_interrupts()
  local s = ExecState.new("s1")
  ExecState.take(s, event('{"kind":"approval_request","approval_id":"a1","call_id":"k1","tool":"Bash",' ..
      '"input":{"command":"rm -rf /"}}'))
  local calls = ExecState.typed(s, "no, list it")
  local p = calls[1]!.params
  assert(p["decision"] == "deny" and p["message"] == "no, list it", Json.encode(p)!)
  local stop = ExecState.typed(s, "/stop")
  assert(stop[1]!.method == "Interrupt" and stop[1]!.params["session_id"] == "s1")
  ExecState.take(s, event('{"kind":"approval_resolved","approval_id":"a1","decision":"deny","by":"interrupt"}'))
  local answer = Json.object_of(s.asked["k1"]) or {}
  assert(#s.asks == 0 and answer["answer"] == "stopped", Json.encode(s.asked)!)
end

local function test_a_prompts_attached_image_goes_to_the_program_as_an_image_block()
  local s = ExecState.new("s1", "n")
  local png = "\137PNG\r\n\26\n" .. string.rep("x", 10)
  local calls = ExecState.typed(s, "[attach /a/shot.png]\nwhat is it?", 1, function(path: string, _most: integer): string?, string
    if path == "/a/shot.png" then return png, "" end
    return nil, "no such file"
  end)
  local content = Json.array_of(calls[1]!.params["content"]) or {}
  assert(#content == 2, tostring(#content))
  local image = Json.object_of(content[2]) or {}
  assert(image["media_type"] == "image/png" and Json.string_of(image["data"]) ~= nil)
  -- An image the program sends back shows as one.
  ExecState.take(s, event('{"kind":"user_message","content":[{"text":"look"},{"media_type":"image/png","data":"eA=="}]}'))
  local last = Json.object_of(s.messages[#s.messages]) or {}
  local blocks = Json.array_of(last["content"]) or {}
  assert(#blocks == 2 and (Json.object_of(blocks[2]) or {})["type"] == "image")
end

local function test_an_event_of_a_kind_this_cosmic_does_not_know_changes_only_the_cursor()
  local s = ExecState.new("s1")
  assert(ExecState.take(s, event('{"kind":"from_the_future","cursor":"c9"}')) == "")
  assert(#s.messages == 0 and s.cursor == "c9")
end

local function test_a_read_of_a_silent_program_ends_when_cancelled_and_no_more_is_wanted()
  local child = assert(Child.start({ "/bin/sh", "-c", "sleep 5" }, { stdin = "null", stdout = "stream",
    stderr = "null", timeout_ns = Clock.seconds(8) }))
  local lines = Stream.lines(assert(child.stdout_stream), 1024)
  local wanted = true
  local ended = false
  Poll.run(function()
    local task = Poll.spawn(function()
      local _ = Exec.read_lines(lines, function(_line: string): boolean return true end,
        function(): boolean return wanted end)
      ended = true
    end)
    local joined, _ = task:join(Clock.seconds(1) // 10)
    assert(joined == nil, "the program said nothing, so the read waits")
    wanted = false
    task:cancel()
    local _, _ = task:join(Clock.seconds(2))
  end)
  local _, _ = child:stop()
  assert(ended, "the cancelled read ended")
end

--- A fake program in `dir`, of shell builtins alone: it keeps the session's events in `dir`/history (so a resume
--- replays them) and each call in `dir`/log. Its agent echoes a prompt, asks to run Bash for `run <command>`, and
--- asks a question for `ask`. `wire` is the version its hello says.
local function fake(dir: string, wire: integer): string
  local path = dir .. "/fake-agent"
  local script = ([[#!/bin/sh
log='DIR/log'; hist='DIR/history'
if [ "$1" = sessions ]; then
  echo '{"sessions":[{"id":"s2","title":"newer one","state":"idle","updated_at_ms":2000},{"id":"s1","title":"","state":"idle","updated_at_ms":1000}]}'
  exit 0
fi
echo '{"hello":{"wire":WIRE,"does":["rename"]}}'
wid=0; n=0; cmd=''
if [ -f "$hist" ]; then while IFS= read -r l; do n=$((n+1)); done < "$hist"; fi
emit() {
  n=$((n+1))
  echo "{\"cursor\":\"$n\",$1}" >> "$hist"
  echo "{\"id\":$wid,\"event\":{\"cursor\":\"$n\",$1}}"
}
field() {
  v=${2#*\"$1\":\"}
  if [ "$v" = "$2" ]; then v=''; fi
  v=${v%%\"*}
}
while IFS= read -r line; do
  id=${line#\{\"id\":}; id=${id%%,*}
  field method "$line"; m=$v
  echo "$m $line" >> "$log"
  case $m in
  CreateSession|GetSession) echo "{\"id\":$id,\"result\":{\"session\":{\"id\":\"s1\",\"title\":\"\"}}}" ;;
  Watch)
    wid=$id; field after "$line"; after=${v:-0}; i=0
    if [ -f "$hist" ]; then
      while IFS= read -r l; do i=$((i+1)); if [ "$i" -gt "$after" ]; then echo "{\"id\":$wid,\"event\":$l}"; fi; done < "$hist"
    fi ;;
  SendMessage)
    echo "{\"id\":$id,\"result\":{}}"
    field text "$line"; t=$v; field client_message_id "$line"; c=$v
    emit "\"kind\":\"user_message\",\"client_message_id\":\"$c\",\"content\":[{\"text\":\"$t\"}]"
    emit '"kind":"turn_started"'
    echo "{\"id\":$wid,\"event\":{\"kind\":\"thinking\",\"text\":\"a secret thought\"}}"
    case $t in
    'run '*)
      cmd=${t#run }; call=k$n
      emit "\"kind\":\"tool_call\",\"call_id\":\"$call\",\"name\":\"Bash\",\"input\":{\"command\":\"$cmd\"}"
      emit "\"kind\":\"approval_request\",\"approval_id\":\"a$n\",\"tool\":\"Bash\",\"input\":{\"command\":\"$cmd\"}" ;;
    ask)
      emit "\"kind\":\"approval_request\",\"approval_id\":\"q$n\",\"tool\":\"AskUserQuestion\",\"input\":{\"questions\":[{\"question\":\"Which color?\",\"options\":[{\"label\":\"red\"},{\"label\":\"blue\"}]}]}" ;;
    *)
      echo "{\"id\":$wid,\"event\":{\"kind\":\"text_delta\",\"text\":\"You said\"}}"
      emit "\"kind\":\"assistant_text\",\"text\":\"You said: $t\""
      emit '"kind":"turn_ended","status":"completed","input_tokens":10' ;;
    esac ;;
  ResolveApproval)
    echo "{\"id\":$id,\"result\":{}}"
    field decision "$line"; d=$v; field approval_id "$line"; a=$v
    emit "\"kind\":\"approval_resolved\",\"approval_id\":\"$a\",\"decision\":\"$d\""
    case $d in
    answer)
      p=${line#*\"answers\":\{}; p=${p#*\":\"}; p=${p%%\"*}
      emit "\"kind\":\"assistant_text\",\"text\":\"You picked: $p\"" ;;
    allow)
      emit "\"kind\":\"tool_result\",\"call_id\":\"$call\",\"output\":\"ran: $cmd\""
      emit '"kind":"assistant_text","text":"done"' ;;
    *) emit '"kind":"assistant_text","text":"not run"' ;;
    esac
    emit '"kind":"turn_ended","status":"completed"' ;;
  Rename)
    echo "{\"id\":$id,\"result\":{}}"
    field title "$line"
    emit "\"kind\":\"session_updated\",\"session\":{\"title\":\"$v\"}" ;;
  Interrupt)
    echo "{\"id\":$id,\"result\":{}}"
    emit '"kind":"turn_ended","status":"interrupted"' ;;
  *) echo "{\"id\":$id,\"error\":{\"code\":12,\"message\":\"no method $m\"}}" ;;
  esac
done
]]):gsub("DIR", dir):gsub("WIRE", tostring(wire))
  assert(Fs.write(path, script, 0x1ed))
  return path
end

--- Waits until the chat's view file holds `want`, or 20 seconds: whether it did.
local function view_shows(path: string, want: string): boolean
  for _ = 1, 200 do
    local text = Fs.read(path)
    if text ~= nil and text:find(want, 1, true) ~= nil then return true end
    local _, _ = Clock.sleep(Clock.seconds(1) // 10)
  end
  return false
end

local function env_of(tmp: string, name: string): {string: string}
  local env = Test.environment()
  env["COSMIC_CHAT_DIR"] = tmp .. "/chats"
  env["COSMIC_CHAT_NAME"] = name
  env["XDG_DATA_HOME"] = tmp .. "/data"
  env["HOME"] = tmp
  return env
end

--- Starts a chat of `args` in `tmp`, typing each of `steps` ({line, what the view shows after it}) in turn, then
--- /exit: nil where each showed, else what did not and the view.
local function chat(tmp: string, name: string, args: {string}, steps: {{string}}): string?
  assert(Fs.mkdirs(tmp .. "/chats", 0x1c0))
  local view = tmp .. "/chats/" .. name .. ".json"
  local argv: mut {string} = { "agent", "exec" }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  local started = Test.cosmic(argv, { env = env_of(tmp, name), cwd = tmp, stdin = "stream", stdout = "null",
    stderr = "capture", timeout_ns = Clock.seconds(60) })
  local child = assert(Child.start(started.argv, started.options))
  local stdin = assert(child.stdin_stream)
  local missed: string? = nil
  for _, step in ipairs(steps) do
    if step[1]! ~= "" then assert(stdin:write(step[1]! .. "\n")) end
    if not view_shows(view, step[2]!) then
      missed = "after " .. step[1]! .. ", no " .. step[2]! .. " in the view: " .. (Fs.read(view) or "no view")
      break
    end
  end
  assert(stdin:write("/exit\n"))
  local _, _ = stdin:close()
  local result = child:wait(Clock.seconds(20))
  local why = (if result ~= nil then result.stderr else nil end) or ""
  if missed ~= nil then return missed .. why end
  if result == nil or result.code ~= 0 then return "the chat did not end well: " .. why end
  return nil
end

local function test_the_chat_runs_against_a_fake_program(tmp: string)
  local program = fake(tmp, 1)
  local missed = chat(tmp, "c1", { "--program", program, "--key", "chat-key-1" }, {
    { "hello exec", "You said: hello exec" },
    { "run ls -l", "\"Allow\"" },
    { "/allow", "ran: ls -l" },
    { "ask", "Which color?" },
    { "blue", "You picked: blue" },
    { "/rename the fake one", "The fake one" },
  })
  assert(missed == nil, missed)
  local view = assert(Fs.read(tmp .. "/chats/c1.json"))
  assert(view:find("a secret thought", 1, true) == nil, "thinking is not shown")
  local log = assert(Fs.read(tmp .. "/log"))
  assert(log:find("CreateSession", 1, true) ~= nil and log:find("chat-key-1", 1, true) ~= nil, log)
  assert(log:find('Rename {"id":%d+,"method":"Rename","params":{"session_id":"s1","title":"the fake one"}}') ~= nil, log)
  -- Started again by the session, it watches from the start: the first prompt comes back.
  missed = chat(tmp, "c1", { "--program", program, "--resume", "s1" }, {
    { "", "You said: hello exec" },
    { "again", "You said: again" },
  })
  assert(missed == nil, missed)
  log = assert(Fs.read(tmp .. "/log"))
  assert(log:find("GetSession", 1, true) ~= nil, log)
end

local function test_a_program_of_another_wire_is_refused(tmp: string)
  -- A line typed then starts a link again, which is refused again: the line is not sent, and /exit still ends it.
  local missed = chat(tmp, "w1", { "--program", fake(tmp, 2) }, { { "", "speaks wire 2" },
    { "hello", "not sent: hello" } })
  assert(missed == nil, missed)
end

local function test_list_shows_the_programs_sessions(tmp: string)
  local started = Test.cosmic({ "agent", "exec", "--program", fake(tmp, 1), "--list" }, { env = env_of(tmp, "l1"),
    cwd = tmp, stdout = "capture", stderr = "capture", timeout_ns = Clock.seconds(20) })
  local done = assert(Child.run(started.argv, started.options))
  assert(done.ok, done.stderr)
  local out = done.stdout or ""
  local first, second = out:find("s2  idle  newer one", 1, true), out:find("s1  idle  (untitled)", 1, true)
  assert(first ~= nil and second ~= nil and first < second, out)
end

local function test_a_missing_program_is_refused(tmp: string)
  local started = Test.cosmic({ "agent", "exec", "--program", tmp .. "/nothing" }, { env = env_of(tmp, "m1"),
    cwd = tmp, stdout = "capture", stderr = "capture", timeout_ns = Clock.seconds(20) })
  local done = assert(Child.run(started.argv, started.options))
  assert(not done.ok and (done.stderr or ""):find("no program at", 1, true) ~= nil, done.stderr)
end
