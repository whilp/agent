--- `cosmic agent cloud`, a bridge backend against the invented cloud sessions API: its wire, its steps, its client
--- against the fake service over HTTP, and the whole chat process against the fake.

local Array = require("cosmic.array")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local CloudClient = require("cmd.cosmic.agent.cloud_client")
local CloudFake = require("cmd.cosmic.agent.cloud_fake")
local ChatState = require("cmd.cosmic.agent.chat_state")
local CloudState = require("cmd.cosmic.agent.cloud_state")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Server = require("cosmic.http.server")
local Test = require("cosmic.test")
-- The tool the chat test starts carries the verbs (agent cloud among them).
local type _ = require("cmd.cosmic.verb_list")

Test.policy{ profiles = { "cosmic" }, loopback = { "127.0.0.1" } }

local type Event = CloudWire.Event

local function events_of(fake: CloudFake.Fake, sid: string): {Event}
  local h = assert(fake.sessions[sid])
  -- Through the wire and back, as a client reads them.
  local out: mut {Event} = {}
  for _, e in ipairs(h.events) do
    out[#out + 1] = assert(CloudWire.read_event(CloudWire.event(e)))
  end
  return out
end

local function feed(s: CloudState.State, events: {Event})
  for _, e in ipairs(events) do
    CloudState.take(s, e)
  end
end

local function texts(s: CloudState.State): string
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

local function test_every_event_kind_crosses_the_wire()
  local session: CloudWire.Session = { id = "ses_1", title = "t", model = "m", state = "awaiting_approval",
    created_at_ms = 1, updated_at_ms = 2, last_seq = 9 }
  local cases: {Event} = {
    { seq = 1, at_ms = 1000, kind = "user_message", message_id = "m", client_message_id = "c",
      content = { { text = "hi" }, { media_type = "image/png", data = "\0\1" } } },
    { seq = 2, at_ms = 1, kind = "tool_call", message_id = "m", call_id = "k", name = "Bash", input_json = "{}" },
    { seq = 3, at_ms = 1, kind = "tool_result", call_id = "k", output = "x", is_error = true },
    { seq = 4, at_ms = 1, kind = "approval_resolved", approval_id = "a", decision = "deny", message = "no", by = "you" },
    { seq = 5, at_ms = 1, kind = "turn_ended", status = "interrupted", input_tokens = 7, cache_read_tokens = 3 },
    { seq = 6, at_ms = 1, kind = "session_updated", session = session },
  }
  for _, e in ipairs(cases) do
    local back = assert(CloudWire.read_event(CloudWire.event(e)))
    assert(back.kind == e.kind and back.seq == e.seq, e.kind)
  end
  local u = assert(CloudWire.read_event(CloudWire.event(cases[1]!)))
  assert(#(u.content or {}) == 2 and (u.content or {})[2]!.data == "\0\1")
  local d = assert(CloudWire.read_event(CloudWire.event(cases[4]!)))
  assert(d.decision == "deny" and d.by == "you")
  local t = assert(CloudWire.read_event(CloudWire.event(cases[5]!)))
  assert(t.status == "interrupted" and t.input_tokens == 7 and t.cache_read_tokens == 3)
  local s = assert(CloudWire.read_event(CloudWire.event(cases[6]!)))
  assert(s.session ~= nil and s.session!.state == "awaiting_approval" and s.session!.last_seq == 9)
  local r = assert(CloudWire.read_request("ResolveApproval", CloudWire.request("ResolveApproval",
    { session_id = "s", approval_id = "a", decision = "allow" })))
  assert(r.decision == "allow" and r.approval_id == "a")
end

local function test_an_event_of_a_kind_this_client_does_not_know_is_passed_over()
  local Protobuf = require("cosmic.protobuf")
  local bytes = assert(Protobuf.writer():int(1, 4):message(99, Protobuf.writer()):encode())
  local e = assert(CloudWire.read_event(bytes))
  assert(e.kind == "unknown" and e.seq == 4)
  local s = CloudState.new("s")
  assert(CloudState.take(s, e) == "" and s.seq == 4)
end

local function test_a_prompt_is_echoed_streamed_and_answered()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  local s = CloudState.new(sid, "n")
  local calls = CloudState.typed(s, "hello there")
  assert(#calls == 1 and calls[1]!.request.client_message_id == "n-1")
  local shown, _ = ChatState.shown(s)
  assert(#shown == 1 and s.state == "working")
  CloudFake.prompt(fake, sid, "hello there", "n-1")
  feed(s, events_of(fake, sid))
  assert(#s.waiting == 0 and s.state == "idle", s.state)
  assert(texts(s) == "user:hello there|assistant:You said: hello there", texts(s))
  assert(s.title == "hello there" and s.context == 4200)
end

local function test_a_keyed_prompt_goes_under_its_key_and_sent_twice_runs_once()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  local s = CloudState.new(sid, "n")
  local calls = CloudState.typed(s, "[key k7]\nhello there")
  assert(#calls == 1 and calls[1]!.request.client_message_id == "k7")
  local shown, _ = ChatState.shown(s)
  assert(#shown == 1 and Json.object_of(shown[1])!["content"] == "hello there")
  assert(s.keys ~= nil and s.keys![1] == "k7")
  -- The same prompt again (a send tried again): nothing more goes, and nothing more waits.
  assert(#CloudState.typed(s, "[key k7]\nhello there") == 0 and #s.waiting == 1)
  -- One the service could not take is taken back, key and all: sent again, it goes.
  ChatState.take_back(s)
  assert(#s.keys! == 0 and #CloudState.typed(s, "[key k7]\nhello there") == 1)
end

local function test_an_approval_answered_again_is_ok_and_adds_nothing()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  CloudFake.prompt(fake, sid, "run ls", "c1")
  local approval = ""
  for _, e in ipairs(events_of(fake, sid)) do
    if e.kind == "approval_request" then approval = e.approval_id or "" end
  end
  assert(approval ~= "" and CloudFake.resolve(fake, sid, approval, "allow"))
  local count = #events_of(fake, sid)
  -- A retry of the same answer: OK, nothing more happens; another answer is refused.
  assert(CloudFake.resolve(fake, sid, approval, "allow") and #events_of(fake, sid) == count)
  assert(not CloudFake.resolve(fake, sid, approval, "deny"))
end

local function test_the_stream_seen_again_changes_nothing()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  CloudFake.prompt(fake, sid, "one", "c1")
  local s = CloudState.new(sid)
  local events = events_of(fake, sid)
  feed(s, events)
  local before = texts(s)
  -- A Watch again from an older seq, as after a lost stream, or from 0, as at a resume.
  feed(s, events)
  assert(texts(s) == before and #s.messages == 2)
end

local function test_an_approval_waits_and_the_person_answers_it()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  local s = CloudState.new(sid)
  CloudFake.prompt(fake, sid, "run make test", "c1")
  feed(s, events_of(fake, sid))
  assert(s.state == "blocked" and #s.asks == 1 and s.asks[1]!.tool == "Bash")
  local calls = CloudState.typed(s, "/allow")
  assert(#calls == 1 and calls[1]!.method == "ResolveApproval" and calls[1]!.request.decision == "allow")
  -- The ask stays until the service says it is answered.
  assert(#s.asks == 1)
  assert(CloudFake.resolve(fake, sid, s.asks[1]!.id, "allow"))
  feed(s, events_of(fake, sid))
  assert(#s.asks == 0 and s.state == "idle")
  local call = s.asks[1]
  assert(call == nil)
  local answer = Json.object_of(s.asked["call_4"]) or {}
  assert(answer["answer"] == "allowed", Json.encode(s.asked)!)
  assert(texts(s):find("ran: make test", 1, true) ~= nil, texts(s))
end

local function test_a_line_typed_while_an_ask_waits_denies_it_and_stop_interrupts()
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  local s = CloudState.new(sid)
  CloudFake.prompt(fake, sid, "run rm -rf /", "c1")
  feed(s, events_of(fake, sid))
  local calls = CloudState.typed(s, "no, list it")
  assert(calls[1]!.method == "ResolveApproval" and calls[1]!.request.decision == "deny" and
      calls[1]!.request.message == "no, list it")
  local stop = CloudState.typed(s, "/stop")
  assert(stop[1]!.method == "Interrupt" and s.note == "Stopping…")
  CloudFake.interrupt(fake, sid)
  feed(s, events_of(fake, sid))
  assert(s.state == "idle" and s.note == "Stopped" or s.note ~= nil, tostring(s.note))
  local answer = Json.object_of(s.asked["call_4"]) or {}
  assert(answer["answer"] == "stopped", Json.encode(s.asked)!)
end

--- Serves `fake` on a loopback port, and runs `client` in a task given its URL; stops when `client` returns.
local function test_a_prompts_attached_image_goes_to_the_service_as_an_image_block()
  local s = CloudState.new("ses-1", "n")
  local png = "\137PNG\r\n\26\n" .. string.rep("x", 10)
  local calls = CloudState.typed(s, "[attach /a/shot.png]\nwhat is it?", 1, function(path: string, _most: integer): string?, string
    if path == "/a/shot.png" then return png, "" end
    return nil, "no such file"
  end)
  assert(#calls == 1 and calls[1]!.method == "SendMessage")
  local content = calls[1]!.request.content or {}
  assert(#content == 2, tostring(#content))
  assert((content[1]!.text or ""):find("[attached image /a/shot.png", 1, true) == 1, content[1]!.text)
  assert(content[2]!.media_type == "image/png" and content[2]!.data ~= nil)
  -- And it crosses the wire whole.
  local back = assert(CloudWire.read_request("SendMessage", CloudWire.request("SendMessage", calls[1]!.request)))
  local blocks = back.content or {}
  assert(#blocks == 2 and blocks[2]!.media_type == "image/png")
end

local function test_a_long_session_lets_its_oldest_messages_go()
  -- The service keeps the whole conversation; the chat keeps what the view draws, twice over at most.
  local fake = CloudFake.new()
  local sid = CloudFake.create(fake)
  local s = CloudState.new(sid)
  for i = 1, 500 do
    CloudFake.prompt(fake, sid, "hello " .. tostring(i), "c" .. tostring(i))
  end
  feed(s, events_of(fake, sid))
  assert(s.dropped > 0 and #s.messages <= 800, tostring(s.dropped) .. " " .. tostring(#s.messages))
  assert(texts(s):find("hello 500", 1, true) ~= nil)
end

local function serving(fake: CloudFake.Fake, client: function(url: string))
  assert(Server.serve{
    listeners = { Net.tcp("127.0.0.1", 0) },
    handle = function(req: Server.Request): Server.Reply return CloudFake.handle(fake, req) end,
    on_ready = function(addresses: {Net.Address}, server: Net.Server)
      Poll.spawn(function()
        local ok, why = pcall(client, "http://127.0.0.1:" .. tostring(Array.at(addresses, 1).port))
        server:stop()
        assert(ok, why)
      end)
    end,
  })
end

local function test_the_client_calls_the_fake_and_watches_through_drops()
  local fake = CloudFake.new({ token = "tok", drop_after = 2, beat_ns = Clock.seconds(1) // 10 })
  local ran = false
  serving(fake, function(url: string)
    local bad = CloudClient.new(url, "wrong")
    local _, refused = CloudClient.call(bad, "ListSessions", CloudWire.request("ListSessions", {}))
    assert(refused.code == 16, refused.message)
    local c = CloudClient.new(url, "tok")
    local reply, status = CloudClient.call(c, "CreateSession", CloudWire.request("CreateSession", { model = "m" }))
    assert(reply ~= nil, status.message)
    local session = assert(CloudWire.read_session(reply))
    local sid = session.id
    local _, sent = CloudClient.call(c, "SendMessage", CloudWire.request("SendMessage",
      { session_id = sid, client_message_id = "c1", content = { { text = "hi you" } } }))
    assert(sent.code == 0, sent.message)
    -- The same client id again sends nothing twice.
    CloudClient.call(c, "SendMessage", CloudWire.request("SendMessage",
      { session_id = sid, client_message_id = "c1", content = { { text = "hi you" } } }))
    local s = CloudState.new(sid)
    local drops = 0
    local function done(): boolean return s.state == "idle" and #s.messages >= 2 end
    while not done() do
      local ended = CloudClient.watch(c, sid, s.seq, function(e: Event): boolean
        CloudState.take(s, e)
        return not done()
      end)
      if ended.code == 14 then drops = drops + 1 else assert(ended.code == 0, ended.message) end
      assert(drops < 20)
    end
    assert(drops >= 3 and texts(s) == "user:hi you|assistant:You said: hi you", texts(s))
    ran = true
  end)
  assert(ran)
end

--- Waits until the chat's view file holds `want`, or 20 seconds: whether it did.
local function view_shows(path: string, want: string): boolean
  for _ = 1, 60 do
    local text = Fs.read(path)
    if text ~= nil and text:find(want, 1, true) ~= nil then return true end
    local _, _ = Clock.sleep(Clock.seconds(1) // 10)
  end
  return false
end

local function test_list_shows_the_services_sessions_newest_first(tmp: string)
  local clock = 1000
  local fake = CloudFake.new({ token = "tok", now_ms = function(): integer return clock end })
  local older = CloudFake.create(fake, nil, "fix the login")
  clock = 2000
  local newer = CloudFake.create(fake, nil, "")
  local out = ""
  serving(fake, function(url: string)
    local env = Test.environment()
    env["AGENTCLOUD_URL"] = url
    env["AGENTCLOUD_TOKEN"] = "tok"
    env["XDG_DATA_HOME"] = tmp .. "/data"
    env["HOME"] = tmp
    local started = Test.cosmic({ "agent", "cloud", "--list" }, { env = env, cwd = tmp, stdout = "capture",
      stderr = "capture", timeout_ns = Clock.seconds(20) })
    local done = assert(Child.run(started.argv, started.options))
    assert(done.ok, done.stderr)
    out = done.stdout or ""
  end)
  local first, second = out:find(newer, 1, true), out:find(older, 1, true)
  assert(first ~= nil and second ~= nil and first < second, out)
  assert(out:find("fix the login", 1, true) ~= nil and out:find("(untitled)", 1, true) ~= nil, out)
end

local function test_a_chat_started_again_by_its_key_finds_its_one_session(tmp: string)
  -- The frontend holds the chat's own key, not the service's session id: each start makes the session by that
  -- key (CreateSession's request_id), and the service makes it once.
  local fake = CloudFake.new({ token = "tok" })
  local view = tmp .. "/chats/k1.json"
  assert(Fs.mkdirs(tmp .. "/chats", 0x1c0))
  local runs = 0
  serving(fake, function(url: string)
    local env = Test.environment()
    env["AGENTCLOUD_URL"] = url
    env["AGENTCLOUD_TOKEN"] = "tok"
    env["COSMIC_CHAT_DIR"] = tmp .. "/chats"
    env["COSMIC_CHAT_NAME"] = "k1"
    env["XDG_DATA_HOME"] = tmp .. "/data"
    env["HOME"] = tmp
    for _, line in ipairs({ "hello once", "hello twice" }) do
      local started = Test.cosmic({ "agent", "cloud", "--key", "chat-key-1" }, { env = env, cwd = tmp,
        stdin = "stream", stdout = "null", stderr = "capture", timeout_ns = Clock.seconds(30) })
      local child = assert(Child.start(started.argv, started.options))
      local stdin = assert(child.stdin_stream)
      assert(stdin:write(line .. "\n"))
      local said = view_shows(view, "You said: " .. line)
      assert(stdin:write("/exit\n"))
      local _, _ = stdin:close()
      local result = child:wait(Clock.seconds(10))
      assert(said, "no answer in the view: " .. (Fs.read(view) or "no view") ..
          (if result ~= nil then result.stderr or "" else "" end))
      runs = runs + 1
    end
  end)
  assert(runs == 2)
  assert(#fake.order == 1, "sessions made: " .. tostring(#fake.order))
  -- The second start watched the session from its start: the first prompt is in the view too.
  assert((assert(Fs.read(view))):find("hello once", 1, true) ~= nil)
end

local function test_the_chat_runs_against_the_fake_service(tmp: string)
  local fake = CloudFake.new({ token = "tok", drop_after = 4, beat_ns = Clock.seconds(1) // 4 })
  local view = tmp .. "/chats/c1.json"
  assert(Fs.mkdirs(tmp .. "/chats", 0x1c0))
  local finished = false
  serving(fake, function(url: string)
    local env = Test.environment()
    env["AGENTCLOUD_URL"] = url
    env["AGENTCLOUD_TOKEN"] = "tok"
    env["COSMIC_CHAT_DIR"] = tmp .. "/chats"
    env["COSMIC_CHAT_NAME"] = "c1"
    env["XDG_DATA_HOME"] = tmp .. "/data"
    env["HOME"] = tmp
    local started = Test.cosmic({ "agent", "cloud", "--model", "fake-2" }, { env = env, cwd = tmp,
      stdin = "stream", stdout = "null", stderr = "capture", timeout_ns = Clock.seconds(60) })
    local child = assert(Child.start(started.argv, started.options))
    local stdin = assert(child.stdin_stream)
    assert(stdin:write("hello cloud\n"))
    local said = view_shows(view, "You said: hello cloud")
    assert(stdin:write("run ls -l\n"))
    local asked = view_shows(view, "\"Allow\"")
    assert(stdin:write("/allow\n"))
    local ran = view_shows(view, "ran: ls -l")
    assert(stdin:write("/exit\n"))
    local _, _ = stdin:close()
    local result = child:wait(Clock.seconds(20))
    local why = (if result ~= nil then result.stderr else nil end) or ""
    assert(said, "no answer in the view: " .. (Fs.read(view) or "no view") .. why)
    assert(asked, "no ask in the view: " .. (Fs.read(view) or "") .. why)
    assert(ran, "no tool result in the view: " .. (Fs.read(view) or "") .. why)
    assert(result ~= nil and result.code == 0, why)
    finished = true
  end)
  assert(finished)
  local text = assert(Fs.read(view))
  assert(text:find("\"state\":\"ended\"", 1, true) ~= nil or text:find("ended", 1, true) ~= nil)
end
