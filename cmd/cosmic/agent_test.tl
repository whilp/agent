--- `cosmic agent` (cmd/cosmic/agent/init.tl), run in this process against a
--- stand-in Messages API ([`build.agent_fixture`]), its standard streams,
--- environment and data directory stood in for. A run that names no
--- --sandbox runs its tools with none: a sandbox nested in the worker
--- needs the whole system in the test's key, and
--- cosmic/agent/policy_test.tl holds the tools to one already.

local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Settings = require("cosmic.agent.settings")
local Clock = require("cosmic.clock")
local Json = require("cosmic.json")
local Test = require("cosmic.test")
local agent = require("cmd.cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Worker = require("cosmic.agent.worker")
--- What the `cosmic agent worker` run's calls start loads, which the store of this module's run must hold.
local type _ = require("cmd.cosmic.verb_list")
local sys = require("cosmic.sys")

-- No test here starts a host program: run's worker is cosmic itself.
Test.policy{ profiles = { "cosmic" }, env = { "PATH", "TMPDIR" } }

local type Api = agent_fixture.Api

--- A call `id` of run with `code`.
local function run_call(id: string, code: string): Json.Value
  return { type = "tool_use", id = id, name = "run", input = { code = code } }
end
local said = agent_fixture.said
local scratch = agent_fixture.scratch
local sent = agent_fixture.sent
local text_reply = agent_fixture.text_reply

--- What a run printed, and its exit status.
local record Ran
  code: integer
  out: string
  err: string
end

-- The directory that stands in for HOME, and holds the data and cache
-- directories under it: each test's own, made as it starts.
local home = ""

local KEYED <const>: {string: string} = { ANTHROPIC_API_KEY = "k", ANTHROPIC_BASE_URL = "https://api.test" }

--- How a run waits for each line typed: `wait` returns the next of `answers` at each call
--- (true where a line came), and moves `now` on by what it waited.
local record Waited
  answers: {boolean}
  mut now: integer
  mut asked: integer
end

--- The count of rows `query` finds in the sessions.db of `home`.
local function kept_count(query: string): integer
  local db = assert(Sessions.open(home .. "/.local/share/cosmic/agent/sessions.db"))
  local rows = assert(db:rows(query))
  local n = assert(rows[1]):integer(1)
  local _, _ = db:close()
  return n
end

--- Runs `cosmic agent` with `argv`, `env` (and HOME), the API's
--- `replies`, the lines `typed` at each prompt, and the lines
--- `meanwhile` typed while the model works (standard input a terminal
--- where it is given).
local function cli(argv: {string}, env: {string: string}, replies: {Json.Value}, typed?: {string},
                   meanwhile?: {string}, waited?: Waited): Ran, Api
  if home == "" then home = scratch() end
  local a = agent_fixture.api(replies)
  local early: mut {string} = {}
  for _, line in ipairs(meanwhile or {}) do
    early[#early + 1] = line
  end
  local out: mut {string} = {}
  local err: mut {string} = {}
  local at = 0
  local full: mut {string} = { "agent" }
  local named = false
  for _, word in ipairs(argv) do
    full[#full + 1] = word
    if word == "--sandbox" then named = true end
  end
  local runs = { ask = true, chat = true, resume = true, rpc = true }
  if not named and runs[argv[1] or ""] == true then full[#full + 1] = "--sandbox=off" end
  local code = agent.run(full, {
    out = function(line: string) out[#out + 1] = line end,
    err = function(line: string) err[#err + 1] = line end,
    read_line = function(_: string): string?
      at = at + 1
      return (typed or {})[at]
    end,
    read_all = function(): string?, string return "from stdin", "" end,
    typed = function(): string? return table.remove(early, 1) end,
    hold = function(): agent.Hold
      return { caught = function(): integer return 0 end, release = function() end }
    end,
    tty = function(): boolean return meanwhile ~= nil end,
    wait = if waited == nil then nil else function(ns: integer): boolean
      waited.asked = waited.asked + 1
      local came = waited.answers[waited.asked]
      if came ~= true then waited.now = waited.now + ns end
      return came == true
    end end,
    now = if waited == nil then nil else function(): integer return waited.now end end,
    env = function(name: string): string?
      if name == "HOME" then return home end
      return env[name]
    end,
    send = a.send,
    -- `cosmic agent worker` of this program, as a test starts it: the core run on, its artifact handed it.
    worker = function(): Worker.Set
      local started = Test.cosmic({ "agent", "worker" }, { env = Test.environment(), timeout_ns = -1 })
      return Worker.new(started.argv, started.options)
    end,
  })
  return { code = code, out = table.concat(out, "\n"), err = table.concat(err, "\n") }, a
end

--- While chat waits for a line, a warm request goes out every 4.5
--- minutes, asking for nothing, and none after an hour idle.
local function test_chat_keeps_the_cache_warm_while_it_waits()
  local warm: Json.Value = { id = "msg_w", model = "m", content = Json.array(), stop_reason = "max_tokens",
    usage = { input_tokens = 0, output_tokens = 0, cache_read_input_tokens = 10 } }
  -- The first wait after a turn sees two warm requests, then a line; the
  -- second sees no line, and warm requests stop at the hour: 13 of them.
  local replies: mut {Json.Value} = { text_reply("one"), warm, warm, text_reply("two") }
  for _ = 1, 13 do
    replies[#replies + 1] = warm
  end
  local answers: mut {boolean} = { false, false, true }
  for _ = 1, 20 do
    answers[#answers + 1] = false
  end
  local waited: Waited = { answers = answers, now = Clock.now_ns(), asked = 0 }
  local r, a = cli({ "chat" }, KEYED, replies, { "first", "second" }, nil, waited)
  assert(r.code == 0 and r.out == "one\ntwo" and r.err == "", r.out .. r.err)
  -- Before the first prompt nothing was sent, so nothing waited.
  assert(#a.sent == 17 and waited.asked == 3 + 14, tostring(#a.sent) .. " " .. tostring(waited.asked))
  for _, i in ipairs({ 2, 3, 5, 17 }) do
    local w = sent(a, i)
    local messages = assert(Json.to_array(w["messages"]))
    assert(w["max_tokens"] == 0 and w["stream"] == false, said(a, i))
    -- To the user's last word: the model's reply is left out.
    assert(#messages == (if i < 4 then 1 else 3 end), said(a, i))
  end
  -- --keep-warm 0 sends none; a value not whole minutes is refused.
  r, a = cli({ "chat", "--keep-warm", "0" }, KEYED, { text_reply("one") }, { "first" }, nil,
    { answers = { false }, now = Clock.now_ns(), asked = 0 })
  assert(r.code == 0 and #a.sent == 1, r.err)
  assert(cli({ "chat", "--keep-warm", "1.5" }, KEYED, {}).code == Flags.REFUSED)
  -- rpc tells each warm request as a request event.
  r, a = cli({ "rpc" }, KEYED, { text_reply("one"), warm }, { '{"type":"prompt","text":"first"}' }, nil,
    { answers = { false, true }, now = Clock.now_ns(), asked = 0 })
  assert(r.code == 0 and #a.sent == 2 and r.out:find('"warm":true', 1, true) ~= nil, r.out .. r.err)
  -- A warm request the API refuses is said, and no more are sent.
  r, a = cli({ "chat" }, KEYED, { text_reply("one"), "400 bad" }, { "first" }, nil,
    { answers = { false, false }, now = Clock.now_ns(), asked = 0 })
  assert(r.code == 0 and #a.sent == 2 and r.err:find("chat: keeping the cache warm: HTTP 400: 400 bad", 1, true) ~= nil,
    r.err)
end

--- --budget caps each turn; a limit it cannot read is refused before any request.
local function test_budget_ends_a_turn()
  local r, a = cli({ "ask", "--budget", "turns=1,cost=2.5,time=10m,tokens=1000000", "go" }, KEYED, {
    { content = { run_call("t1", "local _ = 1") }, stop_reason = "tool_use" }, text_reply("never") })
  assert(r.code ~= 0 and #a.sent == 1 and r.err:find("the turn's budget is spent: 1 request, of 1", 1, true) ~= nil,
    r.err)
  assert(r.err:find("go on with `cosmic agent ask %-%-session %d+ 'go on'` and a larger %-%-budget") ~= nil, r.err)
  -- A prompt with a budget is kept as blocks, and the sessions list still shows its words.
  local listed = cli({ "sessions" }, KEYED, {})
  assert(listed.out:find("%$0%.000%s+go\n?$") ~= nil, listed.out)
  for _, bad in ipairs({ "", "turns=0", "turns=1.5", "cost=-1", "cost=x", "time=10d", "time=0", "speed=1",
      "turns=1,turns=2", "turns" }) do
    r, a = cli({ "ask", "--budget", bad, "go" }, KEYED, {})
    assert(r.code ~= 0 and #a.sent == 0 and r.err:find("--budget", 1, true) ~= nil, bad .. ": " .. r.err)
  end
end

local function test_ask_and_chat()
  home = scratch()
  local r = cli({ "ask", "hello" }, {}, {})
  assert(r.code == Flags.REFUSED and r.err:find("ANTHROPIC_API_KEY") ~= nil, r.err)
  local a: Api
  r, a = cli({ "ask", "--effort", "low", "hello", "there" }, KEYED, {
    { content = { run_call("t", "print(1)") }, stop_reason = "tool_use" },
    text_reply("hi back"),
  })
  assert(r.code == 0 and r.out == "hi back", r.out .. r.err)
  assert(r.err:find("```teal\nprint(1)\n```\n", 1, true) ~= nil, r.err)
  -- Run's code shows as `cosmic fix` lays it out, and as written where it does not parse.
  r = cli({ "ask", "--new", "x" }, KEYED, {
    { content = { { type = "tool_use", id = "a", name = "run", input = { code = "for i = 1, 2 do if i > 1 then print(i) end end" } },
      { type = "tool_use", id = "b", name = "run", input = { code = "print((" } } }, stop_reason = "tool_use" },
    text_reply("done"),
  })
  assert(r.err:find("```teal\nfor i = 1, 2 do\n  if i > 1 then print(i) end\nend\n```\n", 1, true) ~= nil, r.err)
  assert(r.err:find("```teal\nprint((\n```\n", 1, true) ~= nil, r.err)
  assert(said(a, 1):find('"hello there"', 1, true) ~= nil, said(a, 1))
  r, a = cli({ "ask" }, KEYED, { text_reply("ok") })
  assert(r.code == 0 and said(a, 1):find("from stdin", 1, true) ~= nil)
  -- A word `-` is standard input, in its place among the words.
  r, a = cli({ "ask", "read this:", "-" }, KEYED, { text_reply("ok") })
  assert(r.code == 0 and said(a, 1):find('"read this: from stdin"', 1, true) ~= nil, said(a, 1))
  -- Each `-` is the same input, read once.
  r, a = cli({ "ask", "-", "and", "-" }, KEYED, { text_reply("ok") })
  assert(r.code == 0 and said(a, 1):find('"from stdin and from stdin"', 1, true) ~= nil, said(a, 1))
  r = cli({ "ask", "--effort", "lots", "x" }, KEYED, {})
  assert(r.code == Flags.REFUSED and r.err:find("--effort") ~= nil, r.err)
  r = cli({ "ask", "x" }, KEYED, { text_reply("no", "refusal") })
  assert(r.code == Flags.FAILED and r.err:find("refused") ~= nil, r.err)
  r = cli({ "ask", "x" }, KEYED, { { content = { run_call("t", "print(Fs.read(\"/no/such/file\")!)") },
    stop_reason = "tool_use" }, text_reply("gone") })
  assert(r.code == 0 and r.err:find("```error\n", 1, true) ~= nil, r.err)
  -- run is the one tool, and it names Host.bash only with --commands.
  r, a = cli({ "ask", "--new", "x" }, KEYED, { text_reply("ok") })
  local body = assert(a.bodies[1])
  assert(r.code == 0 and body:find('"name":"run"', 1, true) ~= nil and body:find("Host.bash", 1, true) == nil, body)
  r, a = cli({ "ask", "--new", "--commands", "x" }, KEYED, { text_reply("ok") })
  body = assert(a.bodies[1])
  assert(r.code == 0 and body:find("Host.bash", 1, true) ~= nil, body)
  r, a = cli({ "ask", "--tools", "run", "x" }, KEYED, {})
  assert(r.code ~= 0 and #a.sent == 0, r.err)
  r, a = cli({ "chat" }, KEYED, { text_reply("one"), "down", text_reply("three") },
    { "first", "", "second", "third", "/exit", "never" })
  assert(r.code == 0 and r.out == "one\nthree" and r.err:find("HTTP 500") ~= nil, r.out .. r.err)
  assert(#a.sent == 3)
  -- Words are the first prompt, as herdr starts an agent with its task.
  r, a = cli({ "chat", "fix", "the", "build" }, KEYED, { text_reply("done") }, { "/exit" })
  assert(r.code == 0 and r.out == "done" and #a.sent == 1 and assert(a.bodies[1]):find("fix the build", 1, true) ~= nil,
    r.out .. r.err)
  assert(cli({ "chat" }, {}, {}).code == Flags.REFUSED)
end

local function test_saved_defaults_stand_below_the_flags()
  home = scratch()
  local dir = home .. "/.local/share/cosmic/agent"
  assert(Fs.mkdirs(dir, 0x1c0))
  local db = assert(Settings.open(dir .. "/settings.db"))
  assert(Settings.set(db, "AGENT_MODEL", "haiku"))
  assert(Settings.set(db, "AGENT_EFFORT", "high"))
  local _, _ = db:close()
  -- A saved default is what a run with no flag takes.
  local r, a = cli({ "ask", "--new", "hello" }, KEYED, { text_reply("ok") })
  assert(r.code == 0, r.err)
  assert(agent_fixture.said_whole(a, 1):find("claude-haiku", 1, true) ~= nil and agent_fixture.said_whole(a, 1):find('"effort":"high"', 1, true) ~= nil, agent_fixture.said_whole(a, 1))
  -- A flag wins over it.
  r, a = cli({ "ask", "--new", "--model", "opus", "--effort", "low", "hello" }, KEYED, { text_reply("ok") })
  assert(r.code == 0, r.err)
  assert(agent_fixture.said_whole(a, 1):find("claude-opus", 1, true) ~= nil and agent_fixture.said_whole(a, 1):find('"effort":"low"', 1, true) ~= nil, agent_fixture.said_whole(a, 1))
  -- A saved default that is no effort is ignored, and the model's own stands.
  db = assert(Settings.open(dir .. "/settings.db"))
  assert(Settings.set(db, "AGENT_EFFORT", "loud"))
  assert(Settings.set(db, "AGENT_MODEL", nil))
  local _, _ = db:close()
  r, a = cli({ "ask", "--new", "hello" }, KEYED, { text_reply("ok") })
  assert(r.code == 0, r.err)
  assert(agent_fixture.said_whole(a, 1):find('"effort":"loud"', 1, true) == nil, agent_fixture.said_whole(a, 1))
end

--- The setting `name` that login kept in the test home's settings.db.
local function kept_setting(name: string): string?
  local db = assert(Settings.open(home .. "/.local/share/cosmic/agent/settings.db"))
  local value, _ = Settings.get(db, name)
  local _, _ = db:close()
  return value
end

local function test_login_keeps_a_key_read_from_standard_input_and_never_shows_it()
  home = scratch()
  -- Standard input is not a terminal: all of it is the key ("from stdin").
  local r = cli({ "login", "anthropic" }, {}, {})
  assert(r.code == 0 and r.out == "kept the Anthropic key" and r.err == "", r.out .. r.err)
  assert(kept_setting("ANTHROPIC_API_KEY") == "from stdin")
  r = cli({ "login" }, {}, {})
  assert(r.code == 0 and r.out:find("anthropic: kept", 1, true) ~= nil and r.out:find("openrouter: none", 1, true) ~= nil,
    r.out)
  assert(r.out:find("from stdin", 1, true) == nil, r.out)
  -- The environment's variable still wins, and login says so.
  r = cli({ "login" }, { ANTHROPIC_API_KEY = "k" }, {})
  assert(r.out:find("anthropic: from the environment", 1, true) ~= nil, r.out)
  -- A key on the command line, or a service it does not know, is refused.
  r = cli({ "login", "anthropic", "sk-ant-secret" }, {}, {})
  assert(r.code == Flags.REFUSED and r.err:find("sk-ant-secret", 1, true) == nil, r.err)
  assert(cli({ "login", "acme" }, {}, {}).code == Flags.REFUSED)
  r = cli({ "login", "--remove", "anthropic" }, {}, {})
  assert(r.code == 0 and r.out == "let the Anthropic key go" and kept_setting("ANTHROPIC_API_KEY") == nil, r.out .. r.err)
end

local function test_login_keeps_the_secrets_a_kind_of_chat_declares()
  -- The cloud kind reads AGENTCLOUD_TOKEN: login offers it by the kind's name for it, and keeps it as a setting.
  home = scratch()
  local r = cli({ "login", "agentcloud" }, {}, {})
  assert(r.code == 0 and r.out == "kept the Cloud agent service token", r.out .. r.err)
  assert(kept_setting("AGENTCLOUD_TOKEN") == "from stdin")
  r = cli({ "login" }, {}, {})
  assert(r.out:find("agentcloud: kept", 1, true) ~= nil, r.out)
end

local function test_a_chat_login_line_keeps_the_key_and_never_reaches_the_model()
  home = scratch()
  local r, a = cli({ "chat" }, KEYED, { text_reply("hi") }, { "/login openrouter sk-or-secret", "hello", "/exit" })
  assert(r.code == 0 and r.out == "hi", r.out .. r.err)
  assert(kept_setting("OPENROUTER_API_KEY") == "sk-or-secret")
  assert(r.err:find("kept the OpenRouter key", 1, true) ~= nil and r.err:find("sk-or-secret", 1, true) == nil, r.err)
  assert(#a.sent == 1 and agent_fixture.said_whole(a, 1):find("sk-or-secret", 1, true) == nil)
  -- Typed while the model works, it is kept at once and does not steer.
  r, a = cli({ "chat" }, KEYED, { text_reply("one"), text_reply("two") }, { "first", "second", "/exit" },
    { "/login github ghp-secret" })
  assert(r.code == 0 and kept_setting("GITHUB_TOKEN") == "ghp-secret", r.out .. r.err)
  for i = 1, #a.sent do
    assert(agent_fixture.said_whole(a, i):find("ghp-secret", 1, true) == nil, agent_fixture.said_whole(a, i))
  end
end

--- /rename names the chat's session, as bridge mode's chat names itself; the line never reaches the model, typed
--- between turns or while the model works.
local function test_a_chat_rename_line_names_the_session_and_never_reaches_the_model()
  home = scratch()
  local r, a = cli({ "chat" }, KEYED, { text_reply("hi") }, { "/rename fix login", "hello", "/exit" })
  assert(r.code == 0 and r.out == "hi" and r.err:find("Named fix login", 1, true) ~= nil, r.out .. r.err)
  assert(#a.sent == 1 and agent_fixture.said_whole(a, 1):find("/rename", 1, true) == nil)
  assert(cli({ "sessions" }, KEYED, {}).out:find("[fix login]", 1, true) ~= nil)
  r = cli({ "chat", "--new" }, KEYED, {}, { "/rename", "/exit" })
  assert(r.err:find("Name it: /rename and the name", 1, true) ~= nil, r.err)
  r, a = cli({ "chat", "--new" }, KEYED, { text_reply("one"), text_reply("two") }, { "first", "second", "/exit" },
    { "/rename while it works" })
  assert(r.code == 0 and r.err:find("Named while it works", 1, true) ~= nil, r.out .. r.err)
  for i = 1, #a.sent do
    assert(agent_fixture.said_whole(a, i):find("/rename", 1, true) == nil, agent_fixture.said_whole(a, i))
  end
end

local function test_json_rpc_and_resume_on_the_command_line()
  home = scratch()
  local r = cli({ "ask", "--json", "hi" }, KEYED, { { content = { run_call("t", "print(1)") }, stop_reason = "tool_use" },
    text_reply("there") })
  local lines: mut {string} = {}
  for line in (r.out .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  assert(r.code == 0 and assert(lines[1]):find('^{"id":%d+,"type":"session"}$') ~= nil, r.out)
  assert(r.out:find('{"input":{"code":"print(1)"},"name":"run","type":"tool"}', 1, true) ~= nil, r.out)
  assert(r.out:find('{"is_error":false,"name":"run","type":"result"}', 1, true) ~= nil, r.out)
  assert(lines[#lines] == '{"ok":true,"type":"end"}', r.out)
  assert(r.out:find('"error":""', 1, true) == nil, r.out)
  assert(r.err == "" and r.out:find('"type":"request"', 1, true) ~= nil, r.err)
  -- A run that fails leaves its turn to resume.
  r = cli({ "ask", "fails" }, KEYED, { "down" })
  assert(r.code == Flags.FAILED)
  local a: Api
  r, a = cli({ "resume" }, KEYED, { text_reply("resumed") })
  assert(r.code == 0 and r.out == "resumed" and said(a, 1):find('"fails"', 1, true) ~= nil, r.out .. r.err)
  r = cli({ "resume" }, KEYED, {})
  assert(r.code == 0 and r.err:find("no unfinished turn") ~= nil, r.err)
  assert(cli({ "resume", "x" }, KEYED, {}).code == Flags.REFUSED)
  -- ask --continue finishes the unfinished turn first.
  assert(cli({ "ask", "fails again" }, KEYED, { "down" }).code == Flags.FAILED)
  r, a = cli({ "ask", "--continue", "next" }, KEYED, { text_reply("one"), text_reply("two") })
  assert(r.code == 0 and r.out == "one\ntwo" and #a.sent == 2, r.out .. r.err)
  -- rpc: commands on stdin, events on stdout.
  r, a = cli({ "rpc" }, KEYED, { { content = { run_call("t1", "print(\"a\")"), run_call("t2", "print(\"b\")") },
    stop_reason = "tool_use" }, text_reply("steered"), text_reply("followed") },
    { '{"type":"prompt","text":"go"}', "", "nonsense", '{"type":"nothing"}' },
    { '{"type":"steer","text":"stop that"}', '{"type":"follow_up","text":"then this"}' })
  assert(r.code == 0 and #a.sent == 3, r.out .. r.err)
  assert(said(a, 2):find('"stop that"', 1, true) ~= nil and said(a, 3):find('"then this"', 1, true) ~= nil)
  assert(r.out:find('"unfinished":false', 1, true) ~= nil and r.out:find("not a JSON object", 1, true) ~= nil)
  assert(r.out:find("not a command", 1, true) ~= nil, r.out)
  r, a = cli({ "rpc" }, KEYED, {}, { '{"type":"prompt","text":" "}' })
  assert(#a.sent == 0 and r.out:find("not a command", 1, true) ~= nil, r.out)
  r, a = cli({ "rpc" }, KEYED, { { content = { run_call("t1", "print(\"a\")"), run_call("t2", "print(\"b\")") },
    stop_reason = "tool_use" } }, { '{"type":"prompt","text":"go"}' }, { '{"type":"abort"}' })
  assert(r.code == 0 and #a.sent == 0 and r.out:find('"error":"stopped by the user","ok":false', 1, true) ~= nil,
    r.out)
  r = cli({ "rpc", "--continue" }, KEYED, { text_reply("x") }, { '{"type":"resume"}' })
  assert(r.out:find('"error":"no unfinished turn"', 1, true) ~= nil, r.out)
  assert(cli({ "rpc", "x" }, KEYED, {}).code == Flags.REFUSED)
  -- chat at a terminal: a line typed meanwhile steers; /later waits for the turn.
  r, a = cli({ "chat" }, KEYED, { { content = { run_call("t1", "local _ = 1") }, stop_reason = "tool_use" },
    text_reply("one"), text_reply("two") }, { "first" }, { "steer it", "/later after", "/exit" })
  assert(r.code == 0 and #a.sent == 3, r.out .. r.err)
  assert(said(a, 2):find('"steer it"', 1, true) ~= nil and said(a, 3):find('"after"', 1, true) ~= nil, said(a, 3))
end

local function test_sessions_are_kept_and_go_on()
  home = scratch()
  local r, a = cli({ "ask", "--model", "sonnet", "first" }, KEYED, { text_reply("one") })
  assert(r.code == 0, r.err)
  assert(sent(a, 1)["model"] == "claude-sonnet-5-5" and sent(a, 1)["output_config"] ~= nil)
  r, a = cli({ "ask", "--continue", "second" }, KEYED, { text_reply("two") })
  assert(r.code == 0, r.err)
  local again, _ = Json.to_array(sent(a, 1)["messages"])
  assert(again ~= nil and #again == 3 and said(a, 1):find('"first"', 1, true) ~= nil, said(a, 1))
  local list = cli({ "sessions" }, KEYED, {})
  assert(list.code == 0 and list.out:find("claude%-sonnet%-5%-5%s+4%s+0%s+%$0%.000%s+first") ~= nil, list.out)
  assert(list.out:find("^%s*id%s+started%s+model%s+msgs%s+context%s+cost%s+first prompt\n") ~= nil, list.out)
  local id = list.out:match("\n%s*(%d+)")
  assert(id ~= nil)
  r, a = cli({ "ask", "--session", id, "third" }, KEYED, { text_reply("three") })
  local third, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and third ~= nil and #third == 5)
  assert(cli({ "ask", "--session", "999", "x" }, KEYED, {}).err:find("no session 999") ~= nil)
  assert(cli({ "ask", "--session", "x", "x" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "ask", "--model", "mythos", "x" }, KEYED, {}).err:find("opus, sonnet or haiku") ~= nil)
  assert(cli({ "sessions", "x" }, KEYED, {}).code == Flags.REFUSED)
  -- show prints a kept session as Markdown: by --session, or the newest here.
  local shown = cli({ "show", "--session", id }, KEYED, {})
  assert(shown.code == 0 and shown.out:find("# Session " .. id .. "\n", 1, true) == 1, shown.out)
  assert(shown.out:find("## user\n\nfirst\n", 1, true) ~= nil and shown.out:find("## assistant", 1, true) ~= nil, shown.out)
  assert(cli({ "show" }, KEYED, {}).code == 0)
  assert(cli({ "show", "--session", "999" }, KEYED, {}).err:find("no session 999", 1, true) ~= nil)
  assert(cli({ "show", "--session", "x" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "show", "x" }, KEYED, {}).code == Flags.REFUSED)
  -- ask goes on with the newest session by default and says so; --new starts one; --fork copies one.
  r, a = cli({ "ask", "fourth" }, KEYED, { text_reply("four") })
  assert(r.code == 0, r.err)
  local went_on, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and went_on ~= nil and #went_on == 7, r.err)
  assert(r.err:find("going on with session " .. id .. " (6 messages, claude-sonnet-5-5); --new starts a fresh one", 1, true) ~= nil, r.err)
  r, a = cli({ "ask", "--new", "fifth" }, KEYED, { text_reply("five") })
  assert(r.code == 0, r.err)
  local fresh, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and fresh ~= nil and #fresh == 1 and r.err == "", r.err)
  r, a = cli({ "ask", "--fork", "--session", id, "sixth" }, KEYED, { text_reply("six") })
  assert(r.code == 0, r.err)
  local forked, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and forked ~= nil and #forked == 9 and r.err:find("forked from session " .. id, 1, true) ~= nil,
    r.err)
  r, a = cli({ "ask", "--session", id, "seventh" }, KEYED, { text_reply("seven") })
  assert(r.code == 0, r.err)
  local kept_apart, _ = Json.to_array(sent(a, 1)["messages"])
  assert(kept_apart ~= nil and #kept_apart == 9, "the fork's turn stays out of the session it copied")
  assert(cli({ "ask", "--new", "--continue", "x" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "resume", "--new" }, KEYED, {}).code == Flags.REFUSED)
  -- chat goes on with the newest session too.
  r, a = cli({ "chat" }, KEYED, { text_reply("eight") }, { "eighth" })
  assert(r.code == 0, r.err)
  local chatted, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and chatted ~= nil and #chatted > 1 and r.err:find("going on with session", 1, true) ~= nil,
    r.err)
  -- A session another run holds is passed by the default, and refused when asked for.
  local newest = assert(cli({ "sessions" }, KEYED, {}).out:match("\n%s*(%d+)"))
  local lock = assert(sys.open(home .. "/.local/share/cosmic/agent/held-" .. newest .. ".lock",
    sys.O_RDWR | sys.O_CREAT, 0x180))
  assert(sys.flock(lock, "exclusive", 0))
  r, a = cli({ "ask", "ninth" }, KEYED, { text_reply("nine") })
  assert(r.code == 0, r.err)
  local apart, _ = Json.to_array(sent(a, 1)["messages"])
  assert(r.code == 0 and apart ~= nil and #apart == 1, r.err)
  assert(r.err:find("session " .. newest .. " is in use by another run; started session", 1, true) ~= nil, r.err)
  local busy = cli({ "ask", "--session", newest, "tenth" }, KEYED, {})
  assert(busy.code == Flags.REFUSED and busy.err:find("is in use by another run", 1, true) ~= nil, busy.err)
  local busy_fork = cli({ "ask", "--fork", "--session", newest, "tenth" }, KEYED, {})
  assert(busy_fork.code == Flags.REFUSED and busy_fork.err:find("is in use by another run", 1, true) ~= nil,
    busy_fork.err)
  assert(sys.close(lock))
  -- Every tool's output is kept, and a later session finds it.
  r = cli({ "ask", "run it" }, KEYED, { { content = { run_call("t", "print(\"kept-output-marker\")") },
    stop_reason = "tool_use" }, text_reply("ran") })
  assert(r.code == 0, r.err)
  local found = kept_count("SELECT count(*) FROM outputs_fts WHERE outputs_fts MATCH '\"kept-output-marker\"'")
  assert(found == 1, tostring(found))
end

local function test_the_sandbox_on_the_command_line()
  home = scratch()
  local outside = scratch()
  assert(cli({ "ask", "--grant", "/tmp:rwu", "x" }, KEYED, {}).err:find("letters", 1, true) ~= nil)
  assert(cli({ "ask", "--sandbox", "off", "--network", "x" }, KEYED, {}).err:find("--sandbox off", 1, true) ~= nil)
  local seen = cli({ "policy", "--network", "--grant", outside .. ":rw" }, KEYED, {})
  assert(seen.code == 0 and seen.out:find("network: *:*", 1, true) ~= nil, seen.out .. seen.err)
  assert(seen.out:find("rw    " .. assert(Fs.absolute(outside)), 1, true) ~= nil, seen.out)
  local local_one = cli({ "policy", "--connect", "127.0.0.1:8123", "--connect", "[::1]:*" }, KEYED, {})
  assert(local_one.out:find("network: 127.0.0.1:8123 [::1]:*", 1, true) ~= nil, local_one.out .. local_one.err)
  local bad = cli({ "policy", "--connect", "*.example.com:443" }, KEYED, {})
  assert(bad.code ~= 0 and bad.err:find("--connect *.example.com:443: ", 1, true) ~= nil, bad.err)
  assert(cli({ "ask", "--sandbox", "off", "--connect", "127.0.0.1:1", "x" }, KEYED, {}).err:find("--sandbox off", 1,
    true) ~= nil)
  assert(seen.out:find("home: ", 1, true) ~= nil, seen.out)
  assert(cli({ "policy", "--sandbox", "off" }, KEYED, {}).out:find("no sandbox", 1, true) ~= nil)
  assert(cli({ "policy", "what" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "policy", "--json" }, KEYED, {}).code == Flags.REFUSED)
  local cleared = cli({ "policy", "clear-home" }, KEYED, {})
  assert(cleared.code == 0 and cleared.out:find("removed ", 1, true) ~= nil, cleared.out .. cleared.err)
  assert(not assert(Fs.status(home .. "/.cache/cosmic/agent/home")).exists)
  assert(cli({ "ask", "--sandbox", "loose", "x" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "ask", "--grant", "/no/such/path", "x" }, KEYED, {}).err:find("--grant", 1, true) ~= nil)
  -- A working directory that holds the sessions is refused a sandbox, and
  -- starts no session.
  local held = cli({ "policy" }, { XDG_DATA_HOME = assert(Fs.absolute(".")) .. "/data" }, {})
  assert(held.code == Flags.REFUSED and held.err:find("keeps its sessions", 1, true) ~= nil, held.err)
  assert(not assert(Fs.status(assert(Fs.absolute(".")) .. "/data/cosmic")).exists, "a refused run makes no data directory")
  local before = cli({ "sessions" }, KEYED, {})
  local refused = cli({ "ask", "--grant", "/no/such/path", "x" }, KEYED, {})
  assert(refused.code == Flags.REFUSED and cli({ "sessions" }, KEYED, {}).out == before.out, refused.err)
  -- policy says what runs.
  local shown = cli({ "policy" }, KEYED, {})
  local no_bash = if Sandbox.on_macos() then "^programs: none run by Host.bash without %-%-commands, but on macOS" else
    "^programs: none run without %-%-commands" end
  assert(shown.out:find(no_bash) ~= nil, shown.out)
  local with_bash = cli({ "policy", "--commands" }, KEYED, {})
  assert(with_bash.out:find("^programs: Host.bash runs") ~= nil, with_bash.out)
end

local function test_the_provider_is_chosen_and_its_refusals_say_what_to_do()
  home = scratch()
  local keyed: {string: string} = { OPENROUTER_API_KEY = "k" }
  local bare = cli({ "ask", "--new", "--provider", "openrouter", "x" }, keyed, {})
  assert(bare.code == Flags.REFUSED and bare.err:find("needs --model vendor/name", 1, true) ~= nil, bare.err)
  local alias = cli({ "ask", "--new", "--provider", "openrouter", "--model", "haiku", "x" }, keyed, {})
  assert(alias.code == Flags.REFUSED and alias.err:find("is not an OpenRouter model", 1, true) ~= nil, alias.err)
  local keyless = cli({ "ask", "--new", "--model", "anthropic/claude-haiku-4.5", "x" }, {}, {})
  assert(keyless.code ~= 0 and keyless.err:find("OPENROUTER_API_KEY", 1, true) ~= nil, keyless.err)
  local unknown = cli({ "ask", "--new", "--provider", "mythos", "x" }, keyed, {})
  assert(unknown.code == Flags.REFUSED, unknown.err)
  local env: {string: string} = { COSMIC_AGENT_PROVIDER = "openrouter", OPENROUTER_API_KEY = "k" }
  local named = cli({ "ask", "--new", "x" }, env, {})
  assert(named.err:find("needs --model vendor/name", 1, true) ~= nil, named.err)
end

local function test_ask_sends_its_images_and_refuses_a_bad_one()
  home = scratch()
  local dir = scratch()
  local png = dir .. "/shot.png"
  assert(Fs.write(png, "\137PNG\r\n\26\nrest"))
  local text = dir .. "/notes.txt"
  assert(Fs.write(text, "words"))
  local r, a = cli({ "ask", "--new", "--image", png, "--image", png, "what is this?" }, KEYED, { text_reply("a shot") })
  assert(r.code == 0 and r.out == "a shot", r.out .. r.err)
  local body = assert(Json.encode(sent(a, 1)))
  local _, count = body:gsub('"type":"image"', "")
  assert(count == 2 and body:find('"media_type":"image/png"', 1, true) ~= nil, body)
  local bad = cli({ "ask", "--new", "--image", text, "x" }, KEYED, {})
  assert(bad.code == Flags.REFUSED and bad.err:find("not an image", 1, true) ~= nil and
      bad.err:find(text, 1, true) ~= nil, bad.err)
  local gone = cli({ "ask", "--new", "--image", dir .. "/none.png", "x" }, KEYED, {})
  assert(gone.code == Flags.REFUSED and gone.err:find("none.png", 1, true) ~= nil, gone.err)
  -- Standard input holds one image at most, and not where it is the prompt.
  local twice = cli({ "ask", "--new", "--image", "-", "--image", "-", "x" }, KEYED, {})
  assert(twice.code == Flags.REFUSED, twice.err)
  local stdin = cli({ "ask", "--new", "--image", "-", "x" }, KEYED, {})
  assert(stdin.code == Flags.REFUSED and stdin.err:find("standard input: not an image", 1, true) ~= nil, stdin.err)
  -- Only ask takes it.
  assert(cli({ "chat", "--image", png }, KEYED, {}).code == Flags.REFUSED)
end

local function test_ask_refuses_audio_on_the_messages_api_and_a_bad_clip()
  home = scratch()
  local dir = scratch()
  local wav = dir .. "/memo.wav"
  assert(Fs.write(wav, "RIFF\0\0\0\0WAVEfmt "))
  local text = dir .. "/notes.txt"
  assert(Fs.write(text, "words"))
  local refused, a = cli({ "ask", "--new", "--audio", wav, "what is said?" }, KEYED, { text_reply("never") })
  assert(refused.code ~= 0 and refused.err:find("takes no audio", 1, true) ~= nil, refused.err)
  assert(#a.sent == 0)
  local bad = cli({ "ask", "--new", "--audio", text, "x" }, KEYED, {})
  assert(bad.code == Flags.REFUSED and bad.err:find("not audio", 1, true) ~= nil and
      bad.err:find(text, 1, true) ~= nil, bad.err)
  -- Standard input is shared with the images: one reader only.
  local both = cli({ "ask", "--new", "--image", "-", "--audio", "-", "x" }, KEYED, {})
  assert(both.code == Flags.REFUSED, both.err)
  assert(cli({ "chat", "--audio", wav }, KEYED, {}).code == Flags.REFUSED)
end

local function test_the_command_line_is_refused_where_it_should_be()
  home = scratch()
  local none = cli({}, KEYED, {})
  assert(none.code == Flags.REFUSED and none.err:find("name ask, bridge, chat", 1, true) ~= nil, none.err)
  assert(cli({ "nope" }, KEYED, {}).err:find("no such command: nope", 1, true) ~= nil)
  assert(cli({ "sessions", "--json" }, KEYED, {}).err:find("sessions: no such option: --json", 1, true) ~= nil)
  assert(cli({ "chat", "--json" }, KEYED, {}).code == Flags.REFUSED)
  assert(cli({ "ask", "--chek", "x" }, KEYED, {}).code == Flags.REFUSED)
  local effort = cli({ "ask", "--effort", "huge", "x" }, KEYED, {})
  assert(effort.err:find("ask: --effort takes low, medium, high, xhigh or max, not huge", 1, true) ~= nil, effort.err)
  local model = cli({ "chat", "--model", "mythos" }, KEYED, {})
  assert(model.err:find("chat: --model takes opus, sonnet or haiku, not mythos", 1, true) ~= nil, model.err)
  local haiku, ha = cli({ "ask", "--new", "--model", "haiku", "x" }, KEYED, { text_reply("h") })
  assert(haiku.code == 0, haiku.err)
  assert(sent(ha, 1)["model"] == "claude-haiku-5-5", haiku.err)
  local p = cli({ "prompt" }, {}, {})
  assert(p.code == 0 and p.out:find("<cwd>", 1, true) ~= nil and p.out:find("cosmic agent", 1, true) ~= nil, p.out)
  -- By default the model is told no program runs; --commands names Host.bash.
  assert(p.out:find("- run: ", 1, true) ~= nil and p.out:find("Host.bash", 1, true) == nil, p.out)
  local every = cli({ "prompt", "--commands" }, {}, {})
  assert(every.code == 0 and every.out:find("Host.bash", 1, true) ~= nil, every.out)
  local extra = cli({ "prompt", "x" }, {}, {})
  assert(extra.code == Flags.REFUSED and extra.err:find("prompt: takes no words; usage: cosmic agent prompt", 1, true) ~=
      nil, extra.err)
  local chat = cli({ "chat", "--json" }, KEYED, {})
  assert(chat.err:find("; usage: cosmic agent chat [options]", 1, true) ~= nil, chat.err)
  -- The sessions database is the data directory's, its owner's alone.
  assert(cli({ "sessions" }, KEYED, {}).code == 0)
  assert(assert(Fs.stat(home .. "/.local/share/cosmic/agent/sessions.db")).mode & 0x1ff == 0x180)
end

--- rpc --children (the meta session): a snippet starts a session, made here as a sibling (the child of none) and
--- told to the program that reads the events, and sends it a prompt; the prompt says how. Without it, or to a
--- session not in this directory, the call fails.
local function test_rpc_children_start_and_tell_child_sessions()
  home = scratch()
  local code = 'local id = Host.session_start("count the files")\nHost.session_send(id, "and the lines")\n' ..
    'local ok, why = pcall(Host.session_send, 1, "x")\nlocal far, far_why = pcall(Host.session_send, 99, "x")\n' ..
    'print(id, ok, why, far, far_why)'
  local r, a = cli({ "rpc", "--children" }, KEYED, { { content = { run_call("t1", code) }, stop_reason = "tool_use" },
    text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  local spawned = r.out:match('{"id":(%d+),"task":"count the files","type":"spawn"}')
  assert(spawned ~= nil, r.out)
  assert(r.out:find('{"from":1,"from_ref":"home/1","id":' .. spawned .. ',"text":"and the lines","type":"tell"}', 1, true) ~= nil, r.out)
  -- session_start gives the new session's ref, its one name.
  assert(said(a, 2):find("home/" .. spawned .. "\\t", 1, true) ~= nil, said(a, 2))
  assert(said(a, 2):find("that is this session", 1, true) ~= nil, said(a, 2))
  assert(said(a, 2):find("no session 99 in this project", 1, true) ~= nil, said(a, 2))
  assert(agent_fixture.said_whole(a, 1):find("are all siblings, this one too", 1, true) ~= nil)
  local plain: Api
  r, plain = cli({ "rpc" }, KEYED, { { content = { run_call("t1", 'local ok, why = pcall(Host.session_start, "x")\nprint(ok, why)') },
    stop_reason = "tool_use" }, text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.out:find('"type":"spawn"', 1, true) == nil, r.out)
  assert(said(plain, 2):find("is of no tree of sessions", 1, true) ~= nil, said(plain, 2))
  assert(agent_fixture.said_whole(plain, 1):find("all siblings", 1, true) == nil)
end

--- A meta session started in a project with --project starts its sessions there, and tells no session of another.
local function test_rpc_project_holds_the_sessions_its_meta_session_starts()
  home = scratch()
  local db = assert(Sessions.open(home .. "/.local/share/cosmic/agent/sessions.db"))
  local other = assert(Sessions.start(db, home, "m", 0))
  assert(Sessions.new_project(db, "web", 0) == 2)
  assert(db:close())
  local code = 'local id = Host.session_start("count the files")\n' ..
    'local far, far_why = pcall(Host.session_send, ' .. tostring(other) .. ', "x")\n' ..
    'print(id, far, far_why, #Host.sessions().items, #Host.sessions({ everywhere = true }).items)'
  local r, a = cli({ "rpc", "--children", "--new", "--project", "web" }, KEYED,
    { { content = { run_call("t1", code) }, stop_reason = "tool_use" }, text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(kept_count("SELECT count(*) FROM sessions WHERE project = 2") == 2, r.out)
  assert(said(a, 2):find("no session home/1 in this project", 1, true) ~= nil, said(a, 2))
  assert(said(a, 2):find("web/2\\t", 1, true) ~= nil, said(a, 2))
  -- The history reads are of the project: 2 sessions in it, 3 in every project (the JSON escapes the tabs).
  assert(said(a, 2):find("\\t2\\t3\\n", 1, true) ~= nil, said(a, 2))
  local refused = cli({ "rpc", "--new", "--project", "nope" }, KEYED, {}, {})
  assert(refused.code ~= 0 and refused.err:find("no project nope", 1, true) ~= nil, refused.err)
end

--- A meta session asks the person for a project, and tells another project's meta session; a sibling does neither.
local function test_rpc_meta_session_proposes_a_project_and_tells_another()
  home = scratch()
  local db = assert(Sessions.open(home .. "/.local/share/cosmic/agent/sessions.db"))
  assert(Sessions.new_project(db, "web", 0) == 2)
  -- In the directory the rpc runs in, as a project's meta session is found by its directory.
  local web_meta = assert(Sessions.start(db, assert(Fs.absolute(".")), "m", 0, nil, 2))
  assert(Sessions.set_config(db, web_meta, { role = Sessions.META }))
  assert(Sessions.new_project(db, "empty", 0) == 3)
  assert(db:close())
  local code = 'local p = Host.project_propose("docs", "the docs need a home")\n' ..
    'Host.project_send(2, "how is the login form?")\n' ..
    'local same, same_why = pcall(Host.project_propose, "WEB", "x")\n' ..
    'local none, none_why = pcall(Host.project_send, 3, "x")\n' ..
    'local here, here_why = pcall(Host.project_send, 1, "x")\n' ..
    'print(p, same_why, none_why, here_why)'
  local r, a = cli({ "rpc", "--children" }, KEYED, { { content = { run_call("t1", code) }, stop_reason = "tool_use" },
    text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('"kind":"project"', 1, true) ~= nil and r.out:find('"task":"docs"', 1, true) ~= nil, r.out)
  assert(r.out:find('"id":' .. tostring(web_meta) .. ',"text":"how is the login form?","type":"tell"', 1, true) ~= nil, r.out)
  assert(kept_count("SELECT count(*) FROM proposals WHERE kind = 'project' AND task = 'docs'") == 1)
  local told = said(a, 2)
  assert(told:find("there is a project WEB already (2)", 1, true) ~= nil, told)
  assert(told:find("project 3 has no meta session", 1, true) ~= nil, told)
  assert(told:find("that is this project", 1, true) ~= nil, told)
  local sibling: Api
  r, sibling = cli({ "rpc", "--root", tostring(web_meta) }, KEYED, { { content = { run_call("t1",
    'local ok, why = pcall(Host.project_propose, "x", "y")\nprint(ok, why)') }, stop_reason = "tool_use" }, text_reply("done") },
    { '{"type":"prompt","text":"go"}' })
  assert(said(sibling, 2):find("only a meta session", 1, true) ~= nil, said(sibling, 2))
end

--- The root asks the person to change a child's config or to start one with a config: each is kept as a proposal and
--- announced by a `propose` event that says what it changes. A child of the tree, and a config that is not well
--- formed, are refused.
local function test_rpc_children_propose_configs_and_only_the_root_asks()
  home = scratch()
  local code = 'local id = Host.session_start("count the files")\n' ..
    'local change = Host.session_configure(id, { network = true, effort = "high" }, "it must fetch")\n' ..
    'local new = Host.session_propose("fix the lexer", { sandbox = "read" }, "")\n' ..
    'local bad, bad_why = pcall(Host.session_configure, id, { effort = "loud" }, "x")\n' ..
    'local far, far_why = pcall(Host.session_configure, 99, { network = true }, "x")\n' ..
    'print(id, change, new, bad, bad_why, far, far_why)'
  local r, a = cli({ "rpc", "--children" }, KEYED, { { content = { run_call("t1", code) }, stop_reason = "tool_use" },
    text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('"id":1,"kind":"change"', 1, true) ~= nil or r.out:find('"kind":"change"', 1, true) ~= nil, r.out)
  assert(r.out:find('"lines":["effort: default → high","network: off → on"]', 1, true) ~= nil, r.out)
  assert(r.out:find('"wider":["network: off → on"]', 1, true) ~= nil, r.out)
  assert(r.out:find('"kind":"new"', 1, true) ~= nil and r.out:find('"task":"fix the lexer"', 1, true) ~= nil, r.out)
  assert(said(a, 2):find("effort is low", 1, true) ~= nil, said(a, 2))
  assert(said(a, 2):find("no session 99", 1, true) ~= nil, said(a, 2))
  -- A sibling of the meta session does not ask.
  local child = cli({ "rpc", "--new", "--root", "1" }, KEYED, { { content = { run_call("t1",
    'local ok, why = pcall(Host.session_configure, 1, { network = true }, "x")\nprint(ok, why)') }, stop_reason = "tool_use" },
    text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(child.out:find('"type":"propose"', 1, true) == nil, child.out)
end

--- rpc --root: a sibling of the meta session names itself, starts a session (a sibling too), and tells the meta
--- session and that session something; its prompt names the meta session.
local function test_rpc_root_names_itself_and_tells_the_tree()
  home = scratch()
  -- Session 1 is the meta session; this one (2) is a sibling.
  local first = cli({ "ask", "--new", "x" }, KEYED, { text_reply("r") })
  assert(first.code == 0, first.err)
  local code = 'Host.session_rename("  counting   files ")\nlocal id = Host.session_start("count the lines")\n' ..
    'Host.session_send("home/1", "half done")\nHost.session_send(id, "and the words")\nprint(id)'
  local r, a = cli({ "rpc", "--new", "--root", "1" }, KEYED,
    { { content = { run_call("t1", code) }, stop_reason = "tool_use" }, text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('{"id":2,"name":"counting files","type":"name"}', 1, true) ~= nil, r.out)
  local spawned = r.out:match('{"id":(%d+),"task":"count the lines","type":"spawn"}')
  assert(spawned == "3", r.out)
  assert(r.out:find('{"from":2,"from_ref":"home/2","id":1,"text":"half done","type":"tell"}', 1, true) ~= nil, r.out)
  assert(r.out:find('{"from":2,"from_ref":"home/2","id":3,"text":"and the words","type":"tell"}', 1, true) ~= nil, r.out)
  assert(agent_fixture.said_whole(a, 1):find("home/1 is the meta session", 1, true) ~= nil)
  local listed = cli({ "sessions" }, KEYED, {})
  assert(listed.out:find("counting files", 1, true) ~= nil, listed.out)
end

--- A meta session renames, pins and archives the sessions of its project, and renames and archives a project; a
--- sibling does what is of its own project but not a project's, and nobody pins or archives the meta session.
local function test_rpc_sessions_and_projects_are_renamed_pinned_and_archived()
  home = scratch()
  local db = assert(Sessions.open(home .. "/.local/share/cosmic/agent/sessions.db"))
  assert(Sessions.new_project(db, "web", 0) == 2)
  local far = assert(Sessions.start(db, assert(Fs.absolute(".")), "m", 0, nil, 2))
  assert(db:close())
  local code = 'local id = Host.session_start("count the files")\n' ..
    'Host.session_rename("counter", id)\n' ..
    'Host.session_pin(id)\nHost.session_pin(id, false)\nHost.session_archive(id)\n' ..
    'local meta, meta_why = pcall(Host.session_pin, "home/1")\n' ..
    'local other, other_why = pcall(Host.session_archive, ' .. tostring(far) .. ')\n' ..
    'Host.project_rename("web", "site")\nHost.project_archive("site")\n' ..
    'local first, first_why = pcall(Host.project_archive, 1)\n' ..
    'print(meta_why, other_why, first_why)'
  local r, a = cli({ "rpc", "--role", "meta", "--children" }, KEYED,
    { { content = { run_call("t1", code) }, stop_reason = "tool_use" }, text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('{"id":3,"name":"counter","type":"name"}', 1, true) ~= nil, r.out)
  assert(r.out:find('{"id":3,"on":true,"type":"pin"}', 1, true) ~= nil and r.out:find('{"id":3,"on":false,"type":"pin"}', 1, true) ~= nil, r.out)
  assert(r.out:find('{"id":3,"on":true,"type":"archive"}', 1, true) ~= nil, r.out)
  assert(r.out:find('{"id":2,"name":"site","type":"project"}', 1, true) ~= nil and r.out:find('{"id":2,"on":true,"type":"project"}', 1, true) ~= nil, r.out)
  assert(kept_count("SELECT count(*) FROM sessions WHERE id = 3 AND archived = 1 AND name = 'counter'") == 1)
  assert(kept_count("SELECT count(*) FROM projects WHERE id = 2 AND archived = 1 AND name = 'site'") == 1)
  local told = said(a, 2)
  assert(told:find("is the project's meta session", 1, true) ~= nil, told)
  assert(told:find("is in another project", 1, true) ~= nil, told)
  assert(told:find("the first project stays", 1, true) ~= nil, told)
  local sibling = cli({ "rpc", "--root", "1" }, KEYED, { { content = { run_call("t1",
    'local ok, why = pcall(Host.project_rename, 1, "x")\nprint(ok, why)') }, stop_reason = "tool_use" }, text_reply("done") },
    { '{"type":"prompt","text":"go"}' })
  assert(sibling.out:find('"type":"project"', 1, true) == nil, sibling.out)
end

--- rpc --role meta: the session's config marks it as the directory's meta session, and its prompt says its job. A
--- clear between turns empties its context: the next request holds the next prompt alone, and the earlier messages
--- are kept in a new archived session.
local function test_rpc_role_meta_marks_the_session_and_clear_empties_its_context()
  home = scratch()
  local r, a = cli({ "rpc", "--role", "meta", "--children" }, KEYED,
    { text_reply("one"), text_reply("\"Meta work\""), text_reply("two") },
    { '{"type":"prompt","text":"first"}', '{"type":"clear"}', '{"type":"prompt","text":"second"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('{"id":1,"into":2,"type":"cleared"}', 1, true) ~= nil, r.out)
  assert(agent_fixture.said_whole(a, 1):find("Your role: the meta session", 1, true) ~= nil)
  local again = assert(Json.array_of(sent(a, 3)["messages"]))
  assert(#again == 1, tostring(#again))
  local listed = cli({ "sessions" }, KEYED, {})
  assert(listed.out:find("cleared from #1", 1, true) ~= nil, listed.out)
  local wrong = cli({ "rpc", "--role", "boss" }, KEYED, {}, {})
  assert(wrong.code ~= 0 and wrong.err:find("the roles: tutorial, meta", 1, true) ~= nil, wrong.err)
end

--- A session of a tree with no name is named after its first turn that ends well, by a request to Haiku that is
--- no part of its conversation; a session with a name, or of no tree, is not.
local function test_rpc_names_a_tree_session_after_its_first_turn()
  home = scratch()
  local r, a = cli({ "rpc", "--children" }, KEYED, { text_reply("done"), text_reply("\"Count the files.\"\nmore") },
    { '{"type":"prompt","text":"count the files"}', '{"type":"prompt","text":"again"}' })
  assert(r.code == 0, r.out .. r.err)
  assert(r.out:find('{"id":1,"name":"Count the files","type":"name"}', 1, true) ~= nil, r.out)
  assert(sent(a, 2)["model"] == "claude-haiku-5-5" and sent(a, 2)["tools"] == nil, r.out)
  local _, count = r.out:gsub('"type":"name"', "")
  assert(count == 1, r.out)
  local listed = cli({ "sessions" }, KEYED, {})
  assert(listed.out:find("[Count the files]", 1, true) ~= nil, listed.out)
  local plain = cli({ "rpc" }, KEYED, { text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(plain.out:find('"type":"name"', 1, true) == nil, plain.out)
end

--- A snippet reads what the requests used (Host.usage, from sessions.db) and asks a provider's budget
--- (Host.budget): with a plain API key Anthropic reads no cost and says so, with no HTTP; a raw read of a path that
--- is no usage path is refused.
local function test_a_snippet_reads_usage_and_budget()
  home = scratch()
  local code = 'local b = Host.budget("anthropic")\n' ..
    'local u = Host.usage({ by = { "provider" } })\n' ..
    'local ok, why = pcall(Host.provider_get, "anthropic", "/v1/messages")\n' ..
    'print(b.connection, b.cost == nil, b.note:find("ANTHROPIC_ADMIN_KEY", 1, true) ~= nil, #u, u[1]!.provider, ok, why)'
  local r, a = cli({ "rpc" }, KEYED, { { content = { run_call("t1", code) }, stop_reason = "tool_use" },
    text_reply("done") }, { '{"type":"prompt","text":"go"}' })
  assert(r.code == 0, r.out .. r.err)
  local out = said(a, 2)
  assert(out:find("api key\\ttrue\\ttrue\\t1\\tanthropic\\tfalse", 1, true) ~= nil, out)
  assert(out:find("anthropic reads /v1/organizations/", 1, true) ~= nil, out)
end

--- The chat a frontend reads (COSMIC_CHAT_DIR): the view `name` wrote there, decoded.
local function front_view(dir: string, name: string): {string: Json.Value}
  return Json.decode_object(assert(Fs.read(dir .. "/" .. name .. ".json")))!
end

--- The kinds and first words of a view's entries, one "kind: words" a line.
local function entry_lines(view: {string: Json.Value}): string
  local lines: mut {string} = {}
  for _, e in ipairs(Json.array_of(view["entries"]) or {}) do
    local entry = Json.object_of(e) or {}
    local words = ""
    for _, p in ipairs(Json.array_of(entry["parts"]) or {}) do
      local part = Json.object_of(p) or {}
      local text = part["text"]
      if text is string and words == "" then words = text end
    end
    lines[#lines + 1] = tostring(entry["kind"]) .. ": " .. words
  end
  return table.concat(lines, "\n")
end

--- A chat a frontend draws writes its view: the prompt and the reply, the name the namer gave after the first turn,
--- the line that sums up what it does, and "ended" once the person ends it.
local function test_a_chat_for_a_frontend_writes_its_turns_name_and_end()
  home = scratch()
  local dir = scratch()
  local env: {string: string} = { ANTHROPIC_API_KEY = "k", ANTHROPIC_BASE_URL = "https://api.test",
    COSMIC_CHAT_DIR = dir, COSMIC_CHAT_NAME = "c1" }
  local r, a = cli({ "chat", "--new" }, env, { text_reply("one"), text_reply("Fix the build"),
    text_reply("fixing the build"), text_reply("two") }, { "first", "second", "/exit" })
  assert(r.code == 0, r.out .. r.err)
  local view = front_view(dir, "c1")
  local lines = entry_lines(view)
  assert(lines == "you: first\nsaid: one\nyou: second\nsaid: two", lines)
  assert(view["title"] == "Fix the build", tostring(view["title"]))
  assert(view["state"] == "ended", tostring(view["state"]))
  assert(#a.sent >= 4, tostring(#a.sent))
end

--- In a chat a frontend draws, a line typed while the model works steers the turn, /stop stops it and drops what
--- waits, /rename names the chat without the model, and a failed turn leaves its error in the view.
local function test_a_chat_for_a_frontend_steers_stops_renames_and_fails()
  home = scratch()
  local dir = scratch()
  local env: {string: string} = { ANTHROPIC_API_KEY = "k", ANTHROPIC_BASE_URL = "https://api.test",
    COSMIC_CHAT_DIR = dir, COSMIC_CHAT_NAME = "c2" }
  local call = { content = { run_call("t1", "local _ = 1") }, stop_reason = "tool_use" }
  local r, a = cli({ "chat", "--new" }, env, { call, text_reply("one") }, { "/rename my chat", "first", "/exit" },
    { "steer it" })
  assert(r.code == 0, r.out .. r.err)
  assert(said(a, 2):find('"steer it"', 1, true) ~= nil, said(a, 2))
  local view = front_view(dir, "c2")
  assert(view["title"] == "My chat", tostring(view["title"]))
  -- /rename never reached the model.
  assert(said(a, 1):find("/rename", 1, true) == nil, said(a, 1))
  -- /later waits for the turn to end, as its own prompt; it never steers.
  r, a = cli({ "chat", "--new" }, env, { call, text_reply("one"), text_reply("two"), text_reply("x"),
    text_reply("y"), text_reply("z") }, { "first", "/exit" }, { "/later after" })
  assert(r.code == 0, r.out .. r.err)
  local later_sent = false
  for i = 1, #a.sent do
    assert(said(a, i):find("/later", 1, true) == nil, said(a, i))
    if said(a, i):find('"after"', 1, true) ~= nil then later_sent = true end
  end
  assert(later_sent)
  -- /stop: the turn ends at its next look; what waits is not sent.
  r, a = cli({ "chat", "--new" }, env, { call, text_reply("never") }, { "first", "/exit" }, { "/stop", "dropped" })
  assert(r.code == 0, r.out .. r.err)
  for i = 1, #a.sent do
    assert(said(a, i):find("dropped", 1, true) == nil, said(a, i))
  end
  view = front_view(dir, "c2")
  assert(entry_lines(view):find("dropped", 1, true) == nil, entry_lines(view))
  -- A failed turn: the view keeps why.
  r = cli({ "chat", "--new" }, env, { "down" }, { "first" })
  view = front_view(dir, "c2")
  local failed = view["error"]
  assert(failed is string and failed:find("500", 1, true) ~= nil, tostring(failed) .. r.err)
end
