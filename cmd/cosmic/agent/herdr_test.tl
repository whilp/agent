--- cmd.cosmic.agent.herdr: the OSC 7501 and 7577 reports herdr-core reads, the view the cosmic mod draws, and the
--- install that keeps the person's own edits.

local Assets = require("cosmic.web.assets")
local Attach = require("cmd.cosmic.agent.attach")
local Herdr = require("cmd.cosmic.agent.herdr")
local HostCalls = require("cmd.cosmic.agent.host_calls")
local Paste = require("cmd.cosmic.agent.paste")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local Front = require("cmd.cosmic.agent.front")
local Entries = require("cmd.cosmic.agent.chat_entries")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Json = require("cosmic.json")

-- herdr-core's own test vectors (crates/herdr-core/src/resume/protocol.rs), so a report here is one it takes.
-- The entries of a conversation whose tools are cosmic's run and Claude Code's (a capital first letter).
local function entries_of(messages: {Json.Value}, ats?: {integer}, asked?: {string: Json.Value}, dropped?: integer,
                          settled?: boolean, pictures?: Attach.Pictures): {Json.Value}, boolean
  return Entries.entries(messages, ats, asked, dropped, settled, pictures, function(name: string, input: {string: Json.Value}): Entries.Call
    if name:match("^%u") ~= nil then return Kinds.BRIDGE.call(name, input) end
    return Kinds.COSMIC.call(name, input)
  end)
end

local TOKEN <const> = "dummy-token-replace-me"
local TIME <const> = 1795543200

local function test_a_resume_report_is_signed_as_herdr_core_checks_it()
  local r = Herdr.resume(TOKEN, 74877, TIME, { "lazygit" }, "/home/user/src/project")
  assert(r == "\27]7577;pid=74877:time=1795543200:argv=bGF6eWdpdA==:cwd=L2hvbWUvdXNlci9zcmMvcHJvamVjdA==:mac=" ..
      "35cb909805c380336efd3689a125acc774a9dec8422a1d21492ebec06ca758e1\7", r)
  assert(Herdr.forget(TOKEN, 74877, TIME) == "\27]7577;pid=74877:time=1795543200:clear=1:mac=" ..
      "c30603369f98fef581a4098be889175b0c74f0641e49f8b25f4326cb38f97c93\7")
  -- A relative directory is no cwd the core takes: it is left out.
  assert(Herdr.resume(TOKEN, 1, TIME, { "x" }, "rel"):find("cwd=", 1, true) == nil)
end

local function test_a_turn_waiting_on_the_model_says_so_and_prompts_typed_meanwhile_wait()
  local function viewed(state: string, messages: {Json.Value}, ats: {integer}): {string: Json.Value}
    return assert(Json.object_of((Json.decode(ChatView.view({ terminal = "t7", cwd = "/src", state = state,
      messages = messages, ats = ats }, 50)))))
  end
  local asked: Json.Value = { role = "user", content = "hi" }
  local doing = Json.object_of(viewed("working", { asked }, { 40 })["doing"])
  assert(doing ~= nil and doing["word"] == ChatView.THINKING and doing["at"] == 40)
  -- A prompt typed after the last reply shows waiting, and the turn thinks from the time it was typed.
  local said: Json.Value = { role = "assistant", content = { { type = "text", text = "Hello" } } }
  local typed: Json.Value = { role = "user", content = "also this", waiting = true }
  local going = viewed("working", { asked, said, typed }, { 40, 41, 42 })
  local thinking = Json.object_of(going["doing"])
  assert(thinking ~= nil and thinking["at"] == 42)
  -- The reply last and nothing waiting: the words are what moves, no Thinking.
  assert(viewed("working", { asked, said }, { 40, 41 })["doing"] == nil)
  local entries = assert(Json.array_of(going["entries"]))
  local last = assert(Json.object_of(entries[#entries]))
  assert(last["kind"] == "you" and last["waiting"] == true)
  -- Idle, nothing is done.
  assert(viewed("idle", { asked }, { 40 })["doing"] == nil)
end

local function test_a_waiting_prompt_never_seals_the_turn_still_running()
  local going: {Json.Value} = { { role = "user", content = "go" },
    { role = "assistant", content = { { type = "text", text = string.rep("x", 60000) },
      { type = "tool_use", id = "a", name = "run", input = { code = string.rep("y", 60000) } },
      { type = "tool_use", id = "b", name = "run", input = { code = string.rep("z", 60000) } } } },
    { role = "user", content = "also", waiting = true } }
  assert(ChatView.next_page({ terminal = "t1", cwd = "/", state = "working", messages = going }, 0) == nil)
end

local function test_a_chats_shell_is_found_by_its_label_live_only()
  assert(HerdrView.shell_label("box/t3") == "cosmic.shell=box/t3")
  assert(HerdrView.live_address('{"terminals":[{"address":"t2","state":"finished"},{"address":"t5","state":"live"}]}') == "t5")
  assert(HerdrView.live_address('{"terminals":[]}') == nil)
  assert(HerdrView.live_address("not json") == nil)
  local made = HerdrView.shell("t5", true)
  assert(made["shell"] == "t5" and made["started"] == true and made["error"] == nil)
  assert(HerdrView.shell(nil, true, "core did not start")["error"] == "core did not start")
  assert(HerdrView.shell(nil, false)["error"] == "no shell")
end

local function test_status_reports_carry_the_word_and_base64_text()
  assert(Herdr.status({ state = "working", app = "cosmic" }) == "\27]7501;state=working:app=cosmic\27\\")
  assert(Herdr.status({ state = "error", msg = "no key" }) == "\27]7501;state=error:msg=bm8ga2V5\27\\")
  -- An app name the protocol cannot carry is dropped, not sent broken.
  assert(Herdr.status({ state = "idle", app = "a:b" }) == "\27]7501;state=idle\27\\")
end

local function test_the_app_home_is_herdr_apps()
  local function env_of(t: {string: string}): function(string): string?
    return function(name: string): string? return t[name] end
  end
  assert(Herdr.app_home(env_of({ HOME = "/h" })) == "/h/.config/herdr-app")
  assert(Herdr.app_home(env_of({ HOME = "/h", XDG_CONFIG_HOME = "/x" })) == "/x/herdr-app")
  assert(Herdr.app_home(env_of({ HOME = "/h", HERDR_APP_HOME = "/a" })) == "/a")
  assert(Herdr.app_home(env_of({})) == nil)
  assert(ChatView.file_name("vps/t7") == "vps_t7.json")
end

local function test_entries_join_a_call_to_its_result_and_drop_added_lines()
  local messages: {Json.Value} = {
    { role = "user", content = "[you ran /model haiku]\nlist the files" },
    { role = "assistant", content = Json.array({
      { type = "text", text = "Looking." },
      { type = "tool_use", id = "u1", name = "run", input = { code = "print(1)", reply = "Done: **1**." } },
    }) },
    { role = "user", content = Json.array({
      { type = "tool_result", tool_use_id = "u1", content = "1\n", is_error = false },
    }) },
    { role = "user", content = "[begin]" },
  }
  local e = entries_of(messages)
  assert(#e == 4, tostring(#e))
  local you, said, group, reply = Json.object_of(e[1]), Json.object_of(e[2]), Json.object_of(e[3]), Json.object_of(e[4])
  assert(group ~= nil and group["kind"] == "runs" and group["title"] == "Ran 1 action" and group["id"] == "g2.2" and
      group["note"] == nil)
  local runs = Json.array_of(group["runs"]) or {}
  local run = Json.object_of(runs[1])
  local function prose(entry?: {string: Json.Value}): string?
    local parts = if entry ~= nil then Json.array_of(entry["parts"]) else nil end
    local first = if parts ~= nil then Json.object_of(parts[1]) else nil end
    return if first ~= nil then Json.string_of(first["text"]) else nil end
  end
  assert(you ~= nil and you["kind"] == "you" and prose(you) == "list the files")
  assert(said ~= nil and said["kind"] == "said" and prose(said) == "Looking.")
  local code = if run ~= nil then Json.object_of(run["code"]) else nil end
  assert(run ~= nil and run["kind"] == "run" and run["summary"] == "print(1)" and run["status"] == "ran" and
      run["id"] == "2.2" and code ~= nil and code["lang"] == "lua" and code["text"] == "print(1)" and run["output"] == "1")
  assert(reply ~= nil and reply["kind"] == "said" and prose(reply) == "Done: **1**.")
  local view = Json.object_of((Json.decode(ChatView.view({ terminal = "t7", session = 3, cwd = "/src", state = "idle",
    messages = messages }, 9))))
  assert(view ~= nil and view["title"] == "List the files" and view["session"] == 3 and view["updated"] == 9)
  assert(view["error"] == nil and view["live"] == nil and view["context"] == nil)
  -- A "you" entry carries its message's time, and the view the context and its target.
  local timed = Json.object_of((Json.decode(ChatView.view({ terminal = "t7", cwd = "/src", state = "idle",
    messages = messages, ats = { 100, 0, 0, 0 }, context = 1200, target = 250000 }, 9))))
  local entries = if timed ~= nil then Json.array_of(timed["entries"]) else nil end
  local first = if entries ~= nil then Json.object_of(entries[1]) else nil end
  local second = if entries ~= nil then Json.object_of(entries[2]) else nil end
  local context = if timed ~= nil then Json.object_of(timed["context"]) else nil end
  assert(context ~= nil and context["label"] == "context 1% of 250k" and context["target"] == 250000 and
      context["share"] == 0.005, tostring(context and context["label"]))
  assert(timed ~= nil and timed["place"] == "src" and #(Json.array_of(timed["functions"]) or {}) == #ChatView.FUNCTIONS + 1)
  -- What the session is about, for the lists: the person's last prompt.
  assert(timed["about"] == "list the files", tostring(timed["about"]))
  -- Where the namer summed up the last turn, its line instead.
  local summed = Json.object_of((Json.decode(ChatView.view({ terminal = "t7", cwd = "/src", state = "idle",
    messages = messages, summary = "listed the files" }, 9)))) or {}
  assert(summed["about"] == "listed the files", tostring(summed["about"]))
  assert(first ~= nil and first["at"] == 100 and second ~= nil and second["at"] == nil)
  -- The lists' time: when the last turn ended (its last known message), none while a turn runs.
  assert(timed["done"] == 100 and view["done"] == nil, tostring(timed["done"]))
  local working = Json.object_of((Json.decode(ChatView.view({ terminal = "t7", cwd = "/src", state = "working",
    messages = messages, ats = { 100, 0, 0, 120 } }, 9)))) or {}
  assert(working["done"] == nil)
end

local function test_herdrs_note_about_a_helper_is_a_note()
  local messages: {Json.Value} = { { role = "user", content = "<hc>t9 fixer exited (exit 0). Read: hc read t9</hc>" } }
  local entries = entries_of(messages)
  local note = Json.object_of(entries[1]) or {}
  assert(note["kind"] == "note" and note["text"] == "t9 fixer exited (exit 0).", tostring(note["kind"]))
end

local function test_a_prompt_hc_relays_shows_the_persons_words_alone()
  local messages: {Json.Value} = { { role = "user", content = "<hc from=\"t4z\">where are we\n</hc>" } }
  local entries = entries_of(messages)
  local said = Json.object_of(entries[1]) or {}
  local part = Json.object_of((Json.array_of(said["parts"]) or {})[1]) or {}
  assert(said["kind"] == "you" and part["text"] == "where are we", tostring(part["text"]))
  -- The lists show the same words: the chat's line and, before the namer, its title.
  local view = Json.object_of((Json.decode(ChatView.view({ terminal = "t7", cwd = "/src", state = "idle",
    messages = messages }, 9)))) or {}
  assert(view["about"] == "where are we" and view["title"] == "Where are we", tostring(view["about"]) ..
      " / " .. tostring(view["title"]))
end

local function test_a_background_tasks_notice_is_a_note_of_its_summary()
  local messages: {Json.Value} = { { role = "user", content = "<task-notification>\n<task-id>b1</task-id>\n" ..
      "<output-file>/tmp/tasks/b1.output</output-file>\n<status>completed</status>\n" ..
      "<summary>Background command \"Boot\" completed (exit code 0)</summary>\n</task-notification>" } }
  local entries = entries_of(messages)
  local note = Json.object_of(entries[1]) or {}
  assert(#entries == 1 and note["kind"] == "note" and note["text"] == "Background command \"Boot\" completed (exit code 0)",
    tostring(note["text"]))
end

local function test_a_compaction_summary_is_a_note_not_a_prompt()
  local messages: {Json.Value} = { { role = "user", content = "This session is being continued from a previous " ..
      "conversation that ran out of context. The summary below covers the earlier portion of the conversation.\n\nSummary:\n1. Hi" } }
  local entries = entries_of(messages)
  local note = Json.object_of(entries[1]) or {}
  assert(#entries == 1 and note["kind"] == "note" and note["text"] == "Conversation compacted", tostring(note["text"]))
end

local function test_runs_side_by_side_fold_into_one_titled_group()
  local function use(id: string): Json.Value
    return { type = "tool_use", id = id, name = "run", input = { code = id } }
  end
  local e = entries_of({
    { role = "assistant", content = Json.array({ use("a"), use("b") }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "a", content = "no", is_error = true },
      { type = "tool_result", tool_use_id = "b", content = "ok" } }) },
    { role = "assistant", content = Json.array({ { type = "text", text = "Next." }, use("c") }) },
  }, { 100, 165, 170 })
  assert(#e == 3, tostring(#e))
  local done, said, now = Json.object_of(e[1]) or {}, Json.object_of(e[2]) or {}, Json.object_of(e[3]) or {}
  assert(done["title"] == "Ran 2 actions" and done["note"] == "1 failed" and #(Json.array_of(done["runs"]) or {}) == 2)
  assert(done["at"] == 100 and done["took"] == "1m 5s", tostring(done["took"]))
  local first = Json.object_of((Json.array_of(done["runs"]) or {})[1]) or {}
  assert(first["at"] == 100 and first["took"] == "1m 5s")
  assert(said["kind"] == "said")
  assert(now["at"] == 170 and now["took"] == nil)
  assert(now["title"] == "Running actions" and now["running"] == true and now["took"] == nil, tostring(now["title"]))
  -- Runs that end a turn still going stay "Running actions", though each has its result: more may come.
  local going = entries_of({
    { role = "assistant", content = Json.array({ use("x") }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "x", content = "no", is_error = true } }) },
  }, nil, nil, nil, false)
  local held = Json.object_of(going[1]) or {}
  assert(held["title"] == "Running actions" and held["note"] == nil and held["running"] == true, tostring(held["title"]))
  -- With no turn running, a call with no result was stopped: its process died.
  local settled = entries_of({ { role = "assistant", content = Json.array({ use("d") }) } }, nil, nil, nil, true)
  local stopped = Json.object_of(settled[1]) or {}
  assert(stopped["title"] == "Ran 1 action" and stopped["note"] == "1 stopped", tostring(stopped["note"]))
end

local function test_a_pasted_prompt_is_echoed_again_without_its_marks()
  assert(Paste.reecho(1, "> ", "hi") == "\27[1A\r\27[J> hi\n")
  assert(Paste.reecho(3, "> ", "a\nb\nc") == "\27[3A\r\27[J> a\nb\nc\n")
end

local function test_a_long_text_is_cut_and_a_view_names_its_chat()
  local long = string.rep("y", Entries.MOST_TEXT * 2)
  local e = entries_of({ { role = "user", content = long } })
  local you = Json.object_of(e[1]) or {}
  local part = Json.object_of((Json.array_of(you["parts"]) or {})[1]) or {}
  assert(#(Json.string_of(part["text"]) or "") < Entries.MOST_TEXT + 8 and you["id"] == "1")
  local view = Json.object_of((Json.decode(ChatView.view({ terminal = "t", cwd = "/", state = "idle", session = 4,
    messages = { { role = "user", content = Json.array({ { type = "text", text = "fix the build" } }) } } }, 1)))) or {}
  assert(view["title"] == "Fix the build", tostring(view["title"]))
  local unnamed = Json.object_of((Json.decode(ChatView.view({ terminal = "t", cwd = "/", state = "idle", session = 4,
    messages = {} }, 1)))) or {}
  assert(unnamed["title"] == "New chat" and unnamed["earlier"] == false)
  -- Words cut from a sentence lose its marks, and an ellipsis says the prompt goes on.
  local cut = Json.object_of((Json.decode(ChatView.view({ terminal = "t", cwd = "/", state = "idle",
    messages = { { role = "user", content = "List the files here, then write a function" } } }, 1)))) or {}
  assert(cut["title"] == "List the files here…", tostring(cut["title"]))
end

local function test_a_long_output_is_cut()
  local long = string.rep("é", Entries.MOST_OUTPUT)
  local e = entries_of({
    { role = "assistant", content = Json.array({ { type = "tool_use", id = "a", name = "run", input = { code = "x" } } }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "a", content = long } }) },
  })
  local group = Json.object_of(e[1]) or {}
  local run = Json.object_of((Json.array_of(group["runs"]) or {})[1]) or {}
  local output = Json.string_of(run["output"]) or ""
  assert(#output < #long and output:sub(-4) == "\n…" and utf8.len(output) ~= nil)
end

local function test_an_answered_ask_is_kept_on_its_run_and_its_words_follow_as_yours()
  local e = entries_of({
    { role = "assistant", content = Json.array({ { type = "tool_use", id = "a", name = "Bash",
      input = { command = "rm -rf build", description = "Clear the build" } } }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "a", is_error = true,
      content = "The person denied this: use make clean" } }) },
    { role = "assistant", content = Json.array({ { type = "text", text = "OK." } }) },
  }, nil, { a = { answer = "denied", said = "use make clean", at = 9 } })
  local group = Json.object_of(e[1]) or {}
  local run = Json.object_of((Json.array_of(group["runs"]) or {})[1]) or {}
  assert(run["asked"] == "you denied" and group["asked"] == "you denied")
  local you = Json.object_of(e[2]) or {}
  assert(you["kind"] == "you" and you["asked"] == "Clear the build" and you["at"] == 9 and you["id"] == "1.1y")
  assert((Json.object_of((Json.array_of(you["parts"]) or {})[1]) or {})["text"] == "use make clean")
  assert((Json.object_of(e[3]) or {})["kind"] == "said")
end

local function test_a_wait_names_the_files_changed_at_or_after_its_since()
  local files = { ["t3.json"] = 20, ["t3.live.json"] = 10, ["t4.json"] = 5 }
  local all = HerdrView.changes("/d", files, 30)
  assert(#(Json.array_of(all["changed"]) or {}) == 3 and all["dir"] == "/d" and all["now"] == 30)
  local some = Json.array_of(HerdrView.changes("/d", files, 30, 10)["changed"]) or {}
  assert(#some == 2 and some[1] == "t3.json" and some[2] == "t3.live.json")
  assert(#(Json.array_of(HerdrView.changes("/d", files, 30, 21)["changed"]) or {}) == 0)
end

local function test_a_chat_paces_its_view_and_reports_to_its_front()
  local wrote: mut {string} = {}
  local now = 0
  local said: mut {string} = {}
  local report = Herdr.direct({ put = function(text: string) said[#said + 1] = text end, pid = 1, program = "c", cwd = "/" })
  local here = ChatFiles.open({ name = "t7", front = report, dir = "/v",
    time = function(): integer return TIME end, clock = function(): integer return now end,
    write = function(path: string, _data: string): boolean
      wrote[#wrote + 1] = path
      return true
    end })
  assert(here.path == "/v/t7.json")
  local view: ChatView.View = { terminal = "t7", cwd = "/", state = "working", messages = {} }
  here.show(view)
  here.show(view)
  now = ChatFiles.EVERY_NS
  here.show(view)
  here.show(view, true)
  assert(#wrote == 3, tostring(#wrote))
  -- No token, no resume: a direct reporter still reports status.
  here.front.resume(3)
  here.front.status("idle")
  assert(#said == 1 and said[1] == "\27]7501;state=idle:app=cosmic\27\\")
end

-- A chat of another agent reports that agent's app, so herdr names the program as it would the agent alone.
-- Cosmic's chat names its session by number: the terminal keeps it as cosmic.session, so /agent knows it is open.
local function test_a_resumed_chat_labels_its_session()
  local labels: mut {string} = {}
  local front = Herdr.direct({ put = function(_: string) end, pid = 1, program = "c", cwd = "/",
    label = function(key: string, value: string): (boolean, string)
      labels[#labels + 1] = key .. "=" .. value
      return true, ""
    end })
  front.resume(0)
  front.resume(12)
  assert(#labels == 1 and labels[1] == "cosmic.session=12", labels[1])
  local out = HerdrView.sessions({ { kind = "cosmic", command = "chat", flag = "--session", sessions = {
    { id = "12", title = "Fix it", state = "idle", at = 5 } } } }, "cosmic")
  local argv = Json.array_of((Json.object_of(Json.array_of(out["sessions"])![1]) or {})["argv"])!
  assert(argv[3] == "chat" and argv[4] == "--session" and argv[5] == "12")
end

local function test_a_bridge_chat_reports_its_agents_app()
  local said: mut {string} = {}
  local front = Herdr.direct({ put = function(text: string) said[#said + 1] = text end, pid = 1, program = "c", cwd = "/",
    app = Kinds.BRIDGE.app })
  front.status("working")
  assert(said[1] == "\27]7501;state=working:app=claude-code\27\\", said[1])
  local layout = Json.decode_object(HerdrView.layout('{"apps": "@APPS@"}', "/v", "cosmic"))!
  local apps = Json.array_of(layout["apps"])!
  assert(apps[1] == "cosmic" and apps[2] == "claude-code" and #apps == 2)
end

local function test_the_terminal_title_follows_the_chats_name_once_each_change()
  local said: mut {string} = {}
  local report = Herdr.direct({ put = function(text: string) said[#said + 1] = text end, pid = 1, program = "c", cwd = "/" })
  local here = ChatFiles.open({ name = "t7", front = report })
  here.show({ terminal = "t7", cwd = "/", state = "idle", messages = {} })
  assert(#said == 0, "a chat with no name leaves the title alone")
  local prompt: {Json.Value} = { { role = "user", content = "fix the flaky retry test" } }
  here.show({ terminal = "t7", cwd = "/", state = "working", messages = prompt })
  here.show({ terminal = "t7", cwd = "/", state = "working", messages = prompt })
  assert(#said == 1 and said[1]:match("^\27%]2;") ~= nil, said[1])
  here.show({ terminal = "t7", cwd = "/", state = "idle", messages = prompt, title = "Flaky retry test" })
  assert(#said == 2 and said[2] == "\27]2;Flaky retry test\27\\", said[2])
  -- A held chat's title goes as a line the process outside makes into the same report.
  local lines: mut {string} = {}
  Front.lines(function(line: string) lines[#lines + 1] = line end).title("Flaky retry test")
  local relayed: mut {string} = {}
  Front.relay(Herdr.direct({ put = function(text: string) relayed[#relayed + 1] = text end, pid = 1, program = "c",
    cwd = "/" }))(lines[1]!)
  assert(relayed[1] == said[2], relayed[1])
  assert(#Herdr.title(string.rep("a", 200)) == Herdr.TITLE_MOST + 6)
end

local function test_a_blocked_chat_says_on_what_and_what_it_asks_through_a_held_line_too()
  local direct: mut {string} = {}
  local front = Herdr.direct({ put = function(text: string) direct[#direct + 1] = text end, pid = 1, program = "c",
    cwd = "/" })
  front.status("blocked", "rm -rf build", "permission")
  assert(direct[1] == "\27]7501;state=blocked:kind=permission:app=cosmic:msg=cm0gLXJmIGJ1aWxk\27\\", direct[1])
  -- A kind is only blocked's.
  front.status("working", nil, "question")
  assert(direct[2] == "\27]7501;state=working:app=cosmic\27\\", direct[2])
  local lines: mut {string} = {}
  local held = Front.lines(function(line: string) lines[#lines + 1] = line end)
  held.status("blocked", "Which color?", "question")
  held.status("idle")
  local relayed: mut {string} = {}
  local relay = Front.relay(Herdr.direct({ put = function(text: string)
    relayed[#relayed + 1] = text
  end, pid = 1,
    program = "c", cwd = "/" }))
  relay(table.concat(lines))
  assert(relayed[1] == Herdr.status({ state = "blocked", kind = "question", app = "cosmic", msg = "Which color?" }),
    relayed[1])
  assert(relayed[2] == "\27]7501;state=idle:app=cosmic\27\\", relayed[2])
end

local function test_streaming_words_go_to_the_live_file_and_a_view_empties_it()
  local paths: mut {string} = {}
  local datas: mut {string} = {}
  local now = 0
  local here = (ChatFiles.open({ name = "t7", dir = "/v",
    front = Herdr.direct({ put = function(_: string) end, pid = 1, program = "c", cwd = "/" }),
    time = function(): integer return TIME end, clock = function(): integer return now end,
    write = function(path: string, data: string): boolean
      paths[#paths + 1] = path
      datas[#datas + 1] = data
      return true
    end }))
  here.show({ terminal = "t7", cwd = "/", state = "working", messages = {}, live = "Here:\n```lua\nlocal x" })
  assert(#paths == 1 and paths[1] == "/v/t7.live.json", tostring(#paths))
  local live = Json.object_of((Json.decode(datas[1]!))) or {}
  local parts = Json.array_of(live["parts"]) or {}
  assert(live["holding"] == 1 and #parts == 1 and (Json.object_of(parts[1]) or {})["text"] == "Here:")
  now = ChatFiles.EVERY_NS
  here.show({ terminal = "t7", cwd = "/", state = "idle", messages = {} }, true)
  assert(#paths == 3 and paths[2] == "/v/t7.json" and paths[3] == "/v/t7.live.json" and datas[3] == "")
  -- Once empty, later views leave it alone.
  here.show({ terminal = "t7", cwd = "/", state = "idle", messages = {} }, true)
  assert(#paths == 4)
  local closed = Json.object_of((Json.decode(ChatView.live("a\n```sh\nls\n```\n", 2, 9)))) or {}
  assert(closed["holding"] == 0 and #(Json.array_of(closed["parts"]) or {}) == 2 and closed["seq"] == 2)
end

local function test_herdr_calls_run_hc_and_send_only_to_the_chats_own_helpers()
  local ran: mut {string} = {}
  local function run(args: {string}): (string, integer)
    local said = table.concat(args, " ")
    ran[#ran + 1] = said
    if args[1] == "ls" then return "{\"terminals\": [{\"address\": \"t2\"}]}", 0 end
    if args[1] == "run" then return "{\"address\": \"t9\"}", 0 end
    if args[1] == "get" then
      local which = args[2] or ""
      local parent = if which == "t9" then "t7" else "t1" end
      return "{\"address\": \"" .. which .. "\", \"parent\": \"" .. parent .. "\", \"state\": \"live\", \"status\": {\"app\": \"cosmic\", \"state\": \"idle\"}}", 0
    end
    if args[1] == "read" then return "screen", 0 end
    return "", 0
  end
  local serve = Herdr.unheld({ terminal = "t7", program = "/bin/cosmic", model = "haiku", run = run,
    sleep = function(_: integer) end, clock = function(): integer return 0 end })
  local listed = Json.array_of((serve("terminal.list", {}))) or {}
  assert(#listed == 1 and (Json.object_of(listed[1]) or {})["address"] == "t2")
  assert(serve("terminal.start", { task = "fix it", name = "fixer" }) == "t9")
  assert(ran[2] == "run --bg --json --name fixer -- /bin/cosmic agent chat --new --model haiku -- fix it", ran[2])
  -- A task is words for the helper, never its flags.
  assert(serve("terminal.start", { task = "--sandbox=off" }) == "t9")
  assert(ran[3] == "run --bg --json -- /bin/cosmic agent chat --new --model haiku -- --sandbox=off", ran[3])
  table.remove(ran, 3)
  assert(serve("terminal.read", { terminal = "t2", lines = 5 }) == "screen" and ran[3] == "read t2 --lines 5")
  assert(serve("terminal.send", { terminal = "t9", text = "more" }) == true and ran[#ran] == "send t9 more")
  local refused, why = serve("terminal.send", { terminal = "t2", text = "hi" })
  assert(refused == nil and tostring(why):find("no helper", 1, true) ~= nil, tostring(why))
  local bad, bad_why = serve("terminal.read", { terminal = "--all" })
  assert(bad == nil and tostring(bad_why):find("names no terminal", 1, true) ~= nil)
  assert(serve("terminal.wait", { terminal = "t9", seconds = 1 }) == "idle")
  -- Any hc command only where the chat may run any program.
  local none, none_why = serve("terminal.hc", { args = Json.array({ "ls" }) })
  assert(none == nil and tostring(none_why):find("--commands", 1, true) ~= nil)
  local full = Herdr.unheld({ terminal = "t7", program = "/bin/cosmic", run = run, full = true })
  local out = Json.object_of((full("terminal.hc", { args = Json.array({ "kill", "t2" }) }))) or {}
  assert(out["code"] == 0 and ran[#ran] == "kill t2")
  -- Held, the same calls go as lines, and answers come back by id; a line split anywhere is served once whole.
  local answers: mut {string: string} = {}
  local answer = HostCalls.answering(Herdr.serving({ terminal = "t7", program = "/bin/cosmic", run = run }),
    function(id: string, text: string) answers[id] = text end)
  answer("{\"id\":\"1-1\",\"name\":\"terminal.read\",\"args\":{\"terminal\":\"t2\"}}\n{\"id\":\"1-2\",")
  assert(answers["1-1"] == "{\"ok\":\"screen\"}" and answers["1-2"] == nil, tostring(answers["1-1"]))
  answer("\"name\":\"nope\"}\n{\"id\":\"../x\",\"name\":\"terminal.list\"}\n")
  assert(tostring(answers["1-2"]):find("error", 1, true) ~= nil and answers["../x"] == nil)
  -- A wait ends where the person stopped the turn.
  local working = Herdr.unheld({ terminal = "t7", program = "/bin/cosmic", sleep = function(_: integer)
  end,
    clock = function(): integer return 0 end, run = function(_: {string}): (string, integer)
      return "{\"state\": \"live\", \"status\": {\"state\": \"working\"}}", 0
    end })
  assert(working("terminal.wait", { terminal = "t9" }, function(): boolean return true end) == "working")
end

local function test_a_held_chats_lines_become_the_outer_processes_reports()
  local said: mut {string} = {}
  local outer = Herdr.direct({ put = function(text: string) said[#said + 1] = text end, token = TOKEN, pid = 74877,
    program = "/bin/cosmic", cwd = "/src", time = function(): integer return TIME end })
  local lines: mut {string} = {}
  local inner = Front.lines(function(line: string) lines[#lines + 1] = line end)
  inner.status("error", "no key")
  inner.resume(12)
  inner.forget()
  local relay = Front.relay(outer)
  local all = table.concat(lines)
  -- Split anywhere, a line is reported once whole; what is not a line it knows is dropped.
  relay(all:sub(1, 5))
  assert(#said == 0)
  relay(all:sub(6) .. "resume 1;rm -rf /\nnonsense\nstatus bogus\n")
  assert(#said == 3, tostring(#said))
  assert(said[1] == Herdr.status({ state = "error", app = "cosmic", msg = "no key" }))
  assert(said[2] == Herdr.resume(TOKEN, 74877, TIME, { "/bin/cosmic", "agent", "chat", "--session", "12" }, "/src"))
  assert(said[3] == Herdr.forget(TOKEN, 74877, TIME))
  assert(Herdr.reports_path("/d", "vps/t7") == "/d/agent/herdr-reports/vps_t7.lines")
end

local function test_install_writes_its_own_files_and_leaves_the_persons()
  local disk: mut {string: string} = { ["/h/programs.json"] = "{\"programs\":{\"pi\":{\"name\":\"Pi\"}}}" }
  local function read(path: string): string? return disk[path] end
  local function write(path: string, text: string): boolean
    disk[path] = text
    return true
  end
  local entry = Herdr.programs("cosmic")
  local files: {Herdr.File} = { { path = "mods/cosmic/main.js", text = "one" }, { path = "layouts/cosmic.json", text = "{}" } }
  local done = Herdr.install("/h", files, entry, read, write)
  assert(#done.written == 3 and #done.left == 0)
  local programs = Json.object_of((Json.decode(disk["/h/programs.json"]!))) or {}
  local listed = Json.object_of(programs["programs"]) or {}
  assert(listed["pi"] ~= nil and listed["cosmic"] ~= nil)
  -- herdr's own Claude Code entry starts it through cosmic.
  local claude = Json.object_of(listed["claude"]) or {}
  assert(Json.string_of((Json.array_of(claude["run"]) or {})[3]) == "bridge")
  -- A new version replaces what cosmic wrote; a file the person edited is theirs.
  disk["/h/layouts/cosmic.json"] = "{\"mine\":true}"
  local again = Herdr.install("/h", { { path = "mods/cosmic/main.js", text = "two" },
    { path = "layouts/cosmic.json", text = "{\"new\":1}" } }, entry, read, write)
  assert(disk["/h/mods/cosmic/main.js"] == "two" and disk["/h/layouts/cosmic.json"] == "{\"mine\":true}")
  assert(#again.written == 1 and again.left[1] == "layouts/cosmic.json")
  -- programs.json with a cosmic entry, or that is not JSON, is not touched.
  disk["/h/programs.json"] = "not json"
  local third = Herdr.install("/h", files, entry, read, write)
  assert(disk["/h/programs.json"] == "not json")
  for _, path in ipairs(third.written) do
    assert(path ~= "programs.json")
  end
  -- keys.json gets the cosmic layout's section where it is there and lacks one; an absent file stays absent.
  assert(disk["/h/keys.json"] == nil and third.keys_absent)
  disk["/h/keys.json"] = "{\"global\":{\"alt-1\":\"space.select:1\"}}"
  local fourth = Herdr.install("/h", files, entry, read, write)
  assert(not fourth.keys_absent)
  local keys = Json.object_of((Json.decode(disk["/h/keys.json"]!))) or {}
  local section = Json.object_of(keys[Herdr.KEYS_SECTION]) or {}
  assert(keys["global"] ~= nil and section["ctrl-shift-p"] == "cosmic.palette", disk["/h/keys.json"])
  assert(fourth.written[#fourth.written] == "keys.json")
  local fifth = Herdr.install("/h", files, entry, read, write)
  for _, path in ipairs(fifth.written) do
    assert(path ~= "keys.json")
  end
  -- A chat of an older cosmic leaves a newer kit alone; `cosmic agent herdr` installs its own all the same.
  disk["/h/mods/cosmic/.installed"] = "{\"@version\":" .. tostring(Herdr.KIT_VERSION + 1) .. "}"
  disk["/h/mods/cosmic/main.js"] = nil
  assert(#Herdr.install("/h", files, entry, read, write, true).written == 0 and disk["/h/mods/cosmic/main.js"] == nil)
  assert(#Herdr.install("/h", files, entry, read, write).written > 0 and disk["/h/mods/cosmic/main.js"] == "one")
  -- A section from an older kit gets the keys it lacks; a key the person bound stays theirs.
  disk["/h/keys.json"] = "{\"layout:cosmic\":{\"f2\":\"tab.rename\",\"ctrl-shift-p\":\"cosmic.palette\"}}"
  local _ = Herdr.install("/h", files, entry, read, write)
  local merged = Json.object_of((Json.object_of((Json.decode(disk["/h/keys.json"]!))) or {})[Herdr.KEYS_SECTION]) or {}
  assert(merged["f2"] == "tab.rename" and merged["ctrl-shift-w"] == "cosmic.close", disk["/h/keys.json"])
  -- A key an older kit took from herdr goes back to it; one the person bound to anything else stays.
  disk["/h/keys.json"] = "{\"layout:cosmic\":{\"cmd-[\":\"cosmic.back\",\"cmd-]\":\"agent.next\"}}"
  local _ = Herdr.install("/h", files, entry, read, write)
  local given = Json.object_of((Json.object_of((Json.decode(disk["/h/keys.json"]!))) or {})[Herdr.KEYS_SECTION]) or {}
  assert(given["cmd-["] == nil and given["cmd-]"] == "agent.next" and given["alt-["] == "cosmic.back", disk["/h/keys.json"])
end

local function test_markdown_parts_split_prose_from_fenced_code()
  local function at(parts: {Json.Value}, i: integer): {string: Json.Value}
    return Json.object_of(parts[i]) or {}
  end
  local p = Entries.parts("Look:\n```teal\nlocal x: integer = 1\n```\nThen ~~~\n~~~~\nraw ```\n~~~~\nend")
  assert(#p == 5, tostring(#p))
  assert(at(p, 1)["kind"] == "text" and at(p, 1)["text"] == "Look:")
  assert(at(p, 2)["kind"] == "code" and at(p, 2)["lang"] == "lua" and at(p, 2)["text"] == "local x: integer = 1")
  assert(at(p, 3)["text"] == "Then ~~~" and at(p, 4)["lang"] == "" and at(p, 4)["text"] == "raw ```" and at(p, 5)["text"] == "end")
  -- A fence left open runs to the end; prose alone is one part.
  local open = Entries.parts("a\n```sh\nls")
  assert(#open == 2 and at(open, 2)["lang"] == "sh" and at(open, 2)["text"] == "ls" and at(open, 2)["open"] == true)
  assert(at(p, 2)["open"] == nil)
  assert(#Entries.parts("just **words**") == 1)
end

local function test_a_bracketed_paste_is_one_prompt()
  local held: mut {string} = {}
  assert(Paste.joined(held, "plain") == "plain")
  -- A stray Esc before a paste, as an Esc key typed while idle, is dropped with the marks.
  assert(Paste.joined(held, "\27\27\27[200~Write it.\27[201~") == "Write it." and #held == 0)
  assert(Paste.joined(held, "\27[200~a\27b\7\27[201~") == "ab")
  assert(Paste.joined(held, "\27[200~one") == nil and #held == 1)
  assert(Paste.joined(held, "") == nil)
  assert(Paste.joined(held, "three\27[201~") == "one\n\nthree" and #held == 0)
  assert(Paste.joined(held, "\27[200~all\27[201~") == "all")
end

local function test_a_view_past_its_bytes_drops_the_oldest_entries()
  local messages: mut {Json.Value} = {}
  local big = string.rep("x", 100 * 1000)
  for i = 1, 30 do
    messages[i] = { role = "user", content = tostring(i) .. big }
  end
  local text = ChatView.view({ terminal = "t", cwd = "/", state = "idle", messages = messages }, 1)
  assert(#text <= ChatView.MOST_BYTES, tostring(#text))
  local view = Json.object_of((Json.decode(text))) or {}
  local entries = Json.array_of(view["entries"]) or {}
  assert(view["earlier"] == true and #entries > 0 and #entries < 30)
  local last = Json.object_of(entries[#entries]) or {}
  local part = Json.object_of((Json.array_of(last["parts"]) or {})[1]) or {}
  assert((Json.string_of(part["text"]) or ""):sub(1, 2) == "30")
end

local function test_the_kit_points_the_layout_at_the_views_and_the_program()
  local source = Assets.memory({ ["main.js"] = "js", ["reader.js"] = "js", ["ui.js"] = "js", ["sky.js"] = "js", ["shell.js"] = "js", ["bar.js"] = "js", ["line.js"] = "js", ["form.js"] = "js", ["draft.js"] = "js", ["feed.js"] = "js", ["lists.js"] = "js", ["panes.js"] = "js", ["mod.json"] = "{}", ["icon.svg"] = "<svg/>",
    ["toast.js"] = "js", ["toast.json"] = "{}",
    ["pierre-dark-colorblind.json"] = "{}", ["github-dark-colorblind.json"] = "{}",
    ["IBMPlexSans-Regular.ttf"] = "ttf", ["IBMPlexSans-SemiBold.ttf"] = "ttf", ["IBMPlexMono-Regular.ttf"] = "ttf", ["IBMPlex-OFL.txt"] = "OFL",
    ["layout.json"] = "{\"dir\": \"@VIEWS@\", \"argv\": [\"@PROGRAM@\"], \"functions\": \"@FUNCTIONS@\"}" })
  local files = assert(Herdr.kit(source, "/home/a \"b\"/v", "cosmic"))
  local layout: Herdr.File? = nil
  for _, f in ipairs(files) do
    if f.path == "layouts/cosmic.json" then layout = f end
  end
  local text = assert(layout).text
  local decoded = Json.object_of((Json.decode(text))) or {}
  assert(decoded["dir"] == "/home/a \"b\"/v", text)
  local argv = Json.array_of(decoded["argv"]) or {}
  assert(argv[1] == "cosmic")
  -- The line's functions before any chat are the chat's own (/tab new first), then herdr's, /help (a chat of the
  -- help role) last.
  local functions = Json.array_of(decoded["functions"]) or {}
  assert(#functions == #ChatView.FUNCTIONS + #HerdrView.FUNCTIONS + 1)
  assert((Json.object_of(functions[1]) or {})["call"] == "/tab new")
  local help = Json.object_of(functions[#functions]) or {}
  local help_argv = Json.array_of(help["argv"]) or {}
  assert(help["call"] == "/help" and help_argv[#help_argv] == HerdrView.HELP_ROLE and help["first"] == HerdrView.HELP_FIRST)
  local missing, why = Herdr.kit(Assets.memory({}), "/v", "cosmic")
  assert(missing == nil and why:find("main.js", 1, true) ~= nil)
end

local function test_a_prompts_files_are_chips_not_pictures()
  local text = "[attached image /a/shot.png (PNG, 4 KB)]\n[attached text /a/n.md (1 KB)]\n<attached path=\"/a/n.md\">\n# x\n" ..
    "</attached>\nwhat is this?"
  local e = entries_of({ { role = "user", content = { { type = "text", text = text },
    { type = "image", source = { type = "base64", media_type = "image/png", data = "AAAA" } } } } })
  assert(#e == 1)
  local you = assert(Json.object_of(e[1]))
  assert(you["kind"] == "you")
  local files = assert(Json.array_of(you["files"]))
  assert(#files == 2 and assert(Json.object_of(files[1]))["name"] == "shot.png")
  assert(assert(Json.object_of(files[2]))["kind"] == "text")
  local parts = assert(Json.array_of(you["parts"]))
  assert(#parts == 1 and assert(Json.object_of(parts[1]))["text"] == "what is this?")
  assert(Entries.named({ { role = "user", content = text } }) == "what is this?")
end

local function test_a_run_line_says_what_it_does_and_why_it_failed()
  local code = 'for _, f in ipairs(Shell.find(".")!) do print(f) end\nprint(Shell.lines("money.tl")![1])\n' ..
    'print(Fs.read("nope.txt")!)'
  assert(Entries.lua_summary(code) == "find ., lines money.tl, read nope.txt")
  assert(Entries.lua_summary('Host.a("1") Host.b() Host.c("3") Host.d("4") Host.e("5")') == "a 1, b, c 3 and 2 more")
  assert(Entries.lua_summary("print(1)") == nil)
  assert(Entries.failure("catalog.tl\nError: run.tl:5: host: read: nope.txt: No such file or directory") ==
      "read: nope.txt: No such file or directory")
  -- A run's title: the model's description, else what it runs or reads, else the line that says what it does.
  local function titled(input: {string: Json.Value}): string
    return Kinds.COSMIC.call("run", input).summary
  end
  assert(titled({ description = "Run the tests", code = "print(1)" }) == "Run the tests")
  assert(titled({ code = 'local r = Child.run({ argv = { "lua", "x.lua" } })' }) == "run lua")
  assert(titled({ code = 'local Fs = require("cosmic.fs")\nprint(Fs.read("money.tl"))' }) == "read money.tl")
  assert(Entries.code_line("local r = Child.run({\n  argv = {}\n})") == "local r = Child.run(…)")
  assert(Entries.code_line('local Fs = require("cosmic.fs")\n-- list the files\nprint(1)') == "list the files")
  assert(Entries.failure("The checker refused the snippet, so it did not run:\nrun.tl:5:34: x") == "type check failed")
  assert(Entries.failure("") == nil)
end

local function test_an_error_is_one_sentence_with_the_rest_folded()
  local said, detail = Entries.error_sentence('HTTP 400: {"type":"error","error":{"type":"invalid_request_error",' ..
      '"message":"adaptive thinking is not supported on this model"}}')
  assert(said == "The API refused the request (HTTP 400): adaptive thinking is not supported on this model.", said)
  assert(detail ~= nil and detail:find("invalid_request_error", 1, true) ~= nil)
  local plain, none = Entries.error_sentence("stopped by the user")
  assert(plain == "Stopped by the user." and none == nil, plain)
  local first, rest = Entries.error_sentence("no key: set ANTHROPIC_API_KEY\nmore lines")
  assert(first == "No key: set ANTHROPIC_API_KEY." and rest ~= nil, first)
end

local function test_a_runs_reply_shows_once()
  local messages: {Json.Value} = {
    { role = "user", content = "say hi" },
    { role = "assistant", content = Json.array({ { type = "tool_use", id = "u1", name = "run", input = { reply = "hi" } } }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "u1", content = "(no snippet)" } }) },
    { role = "assistant", content = Json.array({ { type = "text", text = "hi" } }) },
  }
  local e = entries_of(messages)
  assert(#e == 2, tostring(#e))
  local said = assert(Json.object_of(e[2]))
  assert(said["kind"] == "said" and said["id"] == "2.1r")
end

local function test_words_beside_a_run_that_replies_are_left_out()
  local messages: {Json.Value} = {
    { role = "user", content = "colors?" },
    { role = "assistant", content = Json.array({ { type = "text", text = "Host.reply is the way to finish here." },
      { type = "tool_use", id = "u1", name = "run", input = { reply = "Blue and green." } } }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "u1", content = "(no snippet)" } }) },
    { role = "assistant", content = Json.array({ { type = "text", text = "Blue and green." } }) },
  }
  local e = entries_of(messages)
  assert(#e == 2, tostring(#e))
  local said = assert(Json.object_of(e[2]))
  assert(said["id"] == "2.2r", tostring(said["id"]))
end

local function test_hint_says_how_to_get_the_kit_or_the_full_view()
  assert(Herdr.hint(nil):find("cosmic agent herdr", 1, true) ~= nil)
  assert(Herdr.hint('{"@version": 1}'):find("out of date", 1, true) ~= nil)
  assert(Herdr.hint('{"@version": ' .. tostring(Herdr.KIT_VERSION) .. '}'):find("Cosmic layout", 1, true) ~= nil)
end

local function test_a_chat_that_renames_itself_takes_rename_as_its_line()
  local function rename_of(functions: Json.Value): {string: Json.Value}
    for _, f in ipairs(Json.array_of(functions) or {}) do
      local one = Json.object_of(f) or {}
      if one["call"] == "/rename" then return one end
    end
    return {}
  end
  assert(rename_of(ChatView.functions("cosmic"))["call"] == nil, "before any chat, /rename is the frontend's")
  assert(rename_of(HerdrView.functions("cosmic"))["act"] == "rename", "the mod names the tab alone")
  local own = rename_of(ChatView.functions("cosmic", Kinds.COSMIC))
  assert(own["act"] == "send" and tostring(own["about"]):find("chat", 1, true) ~= nil)
end

-- Each kind's view says what a new chat like it starts, and an empty chat takes the prompt itself: the mod knows no kind.
local function test_a_new_chat_is_like_the_chat_on_screen()
  local function fn(view: string, call: string): {string: Json.Value}
    for _, f in ipairs(Json.array_of(Json.decode_object(view)!["functions"]) or {}) do
      local one = Json.object_of(f) or {}
      if one["call"] == call then return one end
    end
    return {}
  end
  local function words(v: Json.Value): string
    local out: mut {string} = {}
    for _, w in ipairs(Json.array_of(v) or {}) do
      out[#out + 1] = tostring(w)
    end
    return table.concat(out, " ")
  end
  local bridge = ChatView.view({ terminal = "t4", cwd = "/", state = "idle", messages = {}, program = "/c",
    model = "claude-opus-5-5", effort = "high", kind = Kinds.BRIDGE }, 1)
  assert(Json.decode_object(bridge)!["empty"] == true and Json.decode_object(bridge)!["agent"] == "Claude Code")
  -- /tab new's agent choices, the chat's own kind first.
  local function choices(view: string): {{string: Json.Value}}
    local agent = Json.object_of(Json.array_of(fn(view, "/tab new")["args"])![1])!
    local out: mut {{string: Json.Value}} = {}
    for _, c in ipairs(Json.array_of(agent["choices"])!) do
      out[#out + 1] = Json.object_of(c)!
    end
    return out
  end
  local b = choices(bridge)
  assert(b[1]!["value"] == "claude" and b[2]!["value"] == "cosmic")
  assert(words(b[1]!["argv"]!) == "/c agent new --kind bridge --model claude-opus-5-5 --effort high")
  assert(b[1]!["reuse"] == true and b[2]!["reuse"] == nil)
  assert(words(b[2]!["argv"]!) == "/c agent new --kind cosmic")
  assert(fn(bridge, "/help")["call"] == nil, "/help is herdr's, not the chat's")
  local cosmic = ChatView.view({ terminal = "t5", cwd = "/", state = "working", program = "/c", model = "m",
    messages = { { role = "user", content = "hi" } } }, 1)
  local c = choices(cosmic)
  assert(Json.decode_object(cosmic)!["empty"] == nil and c[1]!["reuse"] == nil)
  assert(c[1]!["value"] == "cosmic" and words(c[1]!["argv"]!) == "/c agent new --kind cosmic --model m")
end

local function test_images_a_reply_names_or_a_result_holds_are_chips()
  local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\32\0\0\0\16" .. string.rep("x", 84)
  local pictures = Attach.pictures("/d/agent/herdr-files", function(path: string, most: integer): string?, string
    if path == "/w/shot.png" then return png:sub(1, most), "" end
    return nil, "gone"
  end, function(_p: string, _d: string): boolean return true end)
  local data = "iVBORw0KGgoAAAANSUhEUgAAACAAAAAQ"
  local e = entries_of({
    { role = "user", content = "look" },
    { role = "assistant", content = { { type = "tool_use", id = "u1", name = "Read", input = { file_path = "/w/shot.png" } } } },
    { role = "user", content = { { type = "tool_result", tool_use_id = "u1",
      content = { { type = "image", source = { type = "base64", media_type = "image/png", data = data } } } } } },
    { role = "assistant", content = { { type = "text", text = "I saved /w/shot.png and /w/gone.png." },
      { type = "image", source = { type = "base64", media_type = "image/png", data = data } } } },
  }, nil, nil, nil, true, pictures)
  local by: mut {string: {string: Json.Value}} = {}
  for _, one in ipairs(e) do
    local entry = assert(Json.object_of(one))
    by[tostring(entry["kind"])] = entry
  end
  local run = by["run"] or assert(Json.object_of(assert(Json.array_of(by["runs"]!["runs"]))[1]))
  local run_files = assert(Json.array_of(run["files"]))
  assert(#run_files == 1, "the picture it read")
  local said_files = assert(Json.array_of(by["said"]!["files"]))
  assert(#said_files == 1 and assert(Json.object_of(said_files[1]))["name"] == "shot.png")
  local file = assert(Json.object_of(by["picture"]!["file"]))
  assert(tostring(file["asset"]):match("^cosmic%-files/seen/") ~= nil and file["width"] == 32)
  -- A run's reply names one too.
  local replied = entries_of({ { role = "assistant", content = { { type = "tool_use", id = "u2", name = "run",
    input = { reply = "Saved /w/shot.png" } } } } }, nil, nil, nil, true, pictures)
  assert(#assert(Json.array_of(assert(Json.object_of(replied[1]))["files"])) == 1)
  -- Without pictures, as before: no chips.
  local plain = entries_of({ { role = "assistant", content = { { type = "text", text = "see /w/shot.png" } } } })
  assert(assert(Json.object_of(plain[1]))["files"] == nil)
end

local function test_an_image_a_prompt_names_is_a_chip_of_the_prompt_not_of_the_run_that_reads_it()
  local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\32\0\0\0\16" .. string.rep("x", 84)
  local shot = "/d/screens/CleanShot 2026-12-06 at 12.13.46.png"
  local pictures = Attach.pictures("/d/agent/herdr-files", function(path: string, most: integer): string?, string
    if path == shot then return png:sub(1, most), "" end
    return nil, "gone"
  end, function(_p: string, _d: string): boolean return true end)
  local data = "iVBORw0KGgoAAAANSUhEUgAAACAAAAAQ"
  local e = entries_of({
    { role = "user", content = "the box here " .. shot .. " is off" },
    { role = "assistant", content = { { type = "tool_use", id = "u1", name = "Read", input = { file_path = shot } } } },
    { role = "user", content = { { type = "tool_result", tool_use_id = "u1",
      content = { { type = "image", source = { type = "base64", media_type = "image/png", data = data } } } } } },
  }, nil, nil, nil, true, pictures)
  local you = assert(Json.object_of(e[1]))
  local files = assert(Json.array_of(you["files"]))
  assert(you["kind"] == "you" and #files == 1, tostring(#files))
  assert(assert(Json.object_of(files[1]))["name"] == "CleanShot 2026-12-06 at 12.13.46.png")
  local after = assert(Json.object_of(e[2]))
  local run = if after["kind"] == "runs" then assert(Json.object_of(assert(Json.array_of(after["runs"]))[1])) else after end
  assert(run["files"] == nil, "no second chip")
end

local function test_a_long_chat_writes_its_older_turns_to_pages_once()
  local files: mut {string: string} = {}
  local writes: mut {string} = {}
  local here = (ChatFiles.open({ name = "t7", dir = "/v",
    front = Herdr.direct({ put = function(_: string) end, pid = 1, program = "c", cwd = "/" }),
    time = function(): integer return TIME end,
    write = function(path: string, data: string): boolean
      files[path] = data
      writes[#writes + 1] = path
      return true
    end }))
  local messages: mut {Json.Value} = {}
  local function turn(i: integer)
    local prompt: Json.Value = { role = "user", content = "turn " .. tostring(i) }
    messages[#messages + 1] = prompt
    local reply: Json.Value = { role = "assistant", content = Json.array({ { type = "text", text = string.rep("words ", 4000) } }) }
    messages[#messages + 1] = reply
  end
  local function shown(session: integer): {string: Json.Value}
    here.show({ terminal = "t7", session = session, cwd = "/", state = "idle", messages = messages })
    return Json.decode_object(files["/v/t7.json"]!)!
  end
  for i = 1, 3 do
    turn(i)
  end
  local view = shown(1)
  assert(view["pages"] == nil and #(Json.array_of(view["entries"]) or {}) == 6, "a short chat has no pages")
  for i = 4, 14 do
    turn(i)
  end
  -- A view past a page's bytes makes the next one page its older turns.
  view = shown(1)
  assert(view["pages"] == nil)
  view = shown(1)
  local pages = Json.array_of(view["pages"]) or {}
  assert(#pages == 2, tostring(#pages))
  assert((Json.object_of(pages[1]) or {})["file"] == "t7.p1.json" and files["/v/t7.p2.json"] ~= nil)
  local first = Json.object_of(Json.array_of(Json.decode_object(files["/v/t7.p1.json"]!)!["entries"])![1]) or {}
  assert(first["id"] == "1", tostring(first["id"]))
  local head = Json.object_of(Json.array_of(view["entries"])![1]) or {}
  assert(head["id"] == "25", "the view's entries keep their ids: " .. tostring(head["id"]))
  -- A page is written once: the next view writes only itself.
  local before = #writes
  view = shown(1)
  assert(#writes == before + 1, tostring(#writes - before))
  -- Another session in the terminal starts its pages again.
  messages = {}
  turn(1)
  view = shown(2)
  assert(view["pages"] == nil and #(Json.array_of(view["entries"]) or {}) == 2)
end

local function test_a_session_label_hc_refused_is_tried_again_at_the_next_report()
  local tries: mut {string} = {}
  local works = false
  local front = Herdr.direct({ put = function(_: string) end, pid = 1, program = "c", cwd = "/",
    label = function(key: string, value: string): (boolean, string)
      tries[#tries + 1] = key .. "=" .. value
      return works, if works then "" else "core down" end
    end })
  front.again({ "c", "agent", "cloud", "--resume", "ses_9" })
  assert(#tries == 1 and tries[1] == "cosmic.session=ses_9", table.concat(tries, " "))
  works = true
  front.status("idle")
  assert(#tries == 2, "a label hc refused is set again at the next report")
  front.status("working")
  assert(#tries == 2, "once it holds, it is not set again")
end
