--- A live session's page as it opens and goes on ([`cmd.cosmic.agent.web.stream`]): its events as HTML, what a page that
--- loads late is drawn, what it posts, its pictures, and what the reader read and opened.

local Html = require("cosmic.html")
local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Time = require("cosmic.time")
local Json = require("cosmic.json")
local Test = require("cosmic.test")
local Serve = require("cmd.cosmic.agent.web.serve")
local type Sessions = require("cosmic.agent.sessions")
local Stream = require("cosmic.stream")
local Web = require("cosmic.web")
local Testing = require("cmd.cosmic.agent.web.testing")
local TOKEN = Testing.TOKEN
local ORIGIN = Testing.ORIGIN
local LIBRARY = Testing.LIBRARY
local fixture = Testing.fixture
local headers = Testing.headers
local get = Testing.get
local signed_in = Testing.signed_in
local stop = Testing.stop
local keeping = Testing.keeping
local connecting = Testing.connecting
local ui_post = Testing.ui_post
local ui_wrote = Testing.ui_wrote

Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }

local function test_a_command_goes_to_the_session_as_one_line()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(client:post("/ui/send", { form = { text = "hi\nthere" }, headers = headers({ ["x-agent-ui"] = "1", origin = ORIGIN }) }).status == 204)
    assert(stop(client).status == 204)
    assert(#fx.sent == 2)
    local first = assert(Json.decode_object(fx.sent[1]))
    assert(first["type"] == "prompt" and first["text"] == "hi\nthere", fx.sent[1])
    assert(not fx.sent[1]!:find("\n", 1, true))
    assert(fx.sent[2] == '{"type":"abort"}')
  end)
end

local function test_a_stop_the_session_cannot_take_says_why()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(#fx.sent == 0)
    fx.hang_up()
    local res = stop(client)
    assert(res.headers["hx-retarget"] == "#notice" and res.body:find("the session", 1, true) ~= nil, res.body)
  end)
end

local function test_the_page_loads_htmx_the_binary_carries()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local page = get(client, "/").body
    assert(page:find('<script src="/_web/htmx-', 1, true) ~= nil and page:find("integrity=", 1, true) ~= nil, page)
    assert(page:find("<!--htmx-->", 1, true) == nil and page:find('sse-connect="/ui/events"', 1, true) ~= nil)
  end)
end

local function test_the_page_is_sent_its_events_as_html()
  local fx = fixture()
  fx.built.feed('{"type":"session","id":7,"model":"m"}')
  fx.built.feed('{"type":"message","message":{"role":"user","content":"<i>hi</i>"}}')
  fx.built.feed('{"type":"delta","text":"**o"}')
  fx.built.feed('{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"**ok**"},' ..
      '{"type":"tool_use","id":"t1","name":"run","input":{"code":"ls"}}]}}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/ui/events", { stream = true })
    assert(res.status == 200 and res.headers["content-type"] == "text/event-stream")
    local body = assert(res.stream)
    -- A fresh page: the log emptied, then what was kept, but not the delta.
    local first = ui_wrote(body, 5)
    assert(first:find('event: log\ndata: <div id="log" hx-swap-oob="innerHTML"></div>', 1, true) ~= nil, first)
    -- The parts around the log as they are now: the session's.
    assert(first:find('<span id="session" hx%-swap%-oob="true"[^>]*><span class="sep">/</span><span class="sid">7</span> <span class="sname">meta</span></span>') ~= nil, first)
    -- Each prompt carries the time it came, which the page writes.
    assert(first:find('<div class="msg user" data%-turn="1"><time class="ts" datetime="%d%d%d%d%-%d%d%-%d%dT[%d:]+Z"></time>&lt;i&gt;hi&lt;/i&gt;</div>') ~= nil, first)
    assert(first:find("<strong>ok</strong>", 1, true) ~= nil and first:find('id="t-t1"', 1, true) ~= nil, first)
    assert(first:find("event: delta", 1, true) == nil, first)
    -- A delta shows no half-written words: the first marks that words come, and an ended block shows rendered.
    fx.built.feed('{"type":"delta","text":"<b>"}')
    local delta = ui_wrote(body, 1)
    assert(delta:find("event: delta\n", 1, true) ~= nil and delta:find("&lt;b&gt;", 1, true) == nil and
        delta:find('<span class="typing"></span>', 1, true) ~= nil, delta)
    fx.built.feed('{"type":"delta","text":" **x**\\n\\n"}')
    local block = ui_wrote(body, 1)
    assert(block:find("&lt;b&gt; <strong>x</strong>", 1, true) ~= nil, block)
    fx.built.feed('{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"x"}]}}')
    local result = ui_wrote(body, 1)
    assert(result:find('<div class="tool ok" id="t-t1" hx-swap-oob="outerHTML">', 1, true) ~= nil, result)
    assert(result:find('<pre class="out">x</pre>', 1, true) ~= nil, result)
    assert(body:close())
  end)
end

local function test_send_is_a_prompt_and_during_a_turn_a_steer()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/send", { text = "go" }).status == 204)
    assert(fx.sent[1] == '{"text":"go","type":"prompt"}', fx.sent[1])
    fx.built.feed('{"type":"message","message":{"role":"user","content":"go"}}')
    assert(ui_post(client, "/ui/send", { text = "also" }).status == 204)
    assert(fx.sent[2] == '{"text":"also","type":"steer"}', fx.sent[2])
    assert(ui_post(client, "/ui/send", { text = "   " }).status == 204 and #fx.sent == 2)
    assert(ui_post(client, "/ui/stop", {}).status == 204 and fx.sent[3] == '{"type":"abort"}')
    -- A model is not changed during a turn: the page is told why, in its notice.
    local refused = ui_post(client, "/ui/do", { cmd = "model", arg = "haiku" })
    assert(refused.status == 200 and refused.headers["hx-retarget"] == "#notice", refused.body)
    assert(refused.body:find("wait for the turn", 1, true) ~= nil and #fx.sent == 3)
    fx.built.feed('{"type":"end","ok":true}')
    assert(ui_post(client, "/ui/do", { cmd = "model", arg = "haiku" }).status == 204)
    assert(fx.sent[4] == '{"text":"haiku","type":"model"}', fx.sent[4])
    assert(ui_post(client, "/ui/send", { text = "x" }, { ["x-agent-ui"] = "1", origin = "http://evil.example" }).status == 403)
    assert(ui_post(client, "/ui/send", { text = "x" }, { origin = ORIGIN }).status == 403)
    fx.hang_up()
    local gone = ui_post(client, "/ui/send", { text = "x" })
    assert(gone.headers["hx-retarget"] == "#notice" and gone.body:find("gone", 1, true) ~= nil, gone.body)
  end)
end

--- /clear sends the session a clear between turns; its `cleared` event starts the log over on every page, and a page
--- that loads after it is given only what came after. During a turn it is refused.
local function test_clear_empties_a_sessions_log_on_its_cleared_event()
  local sent: mut {string} = {}
  local fx = Serve.build{ token = TOKEN, port = 8765, library = LIBRARY,
    send = function(line: string): boolean, string
      sent[#sent + 1] = line
      return true, ""
    end }
  fx.feed('{"type":"session","id":7,"model":"m"}')
  fx.feed('{"type":"message","message":{"role":"user","content":"old words"}}')
  fx.feed('{"type":"end","ok":true}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/do", { cmd = "clear" }).status == 204)
    assert(sent[#sent] == '{"type":"clear"}', tostring(sent[#sent]))
    fx.feed('{"type":"cleared","id":7,"into":12}')
    fx.feed('{"type":"message","message":{"role":"user","content":"new words"}}')
    local res = get(client, "/ui/events", { stream = true })
    local body = assert(res.stream)
    local shown = ui_wrote(body, 3)
    assert(shown:find("old words", 1, true) == nil and shown:find("new words", 1, true) ~= nil, shown)
    assert(shown:find('<div id="log" hx-swap-oob="innerHTML"></div>', 1, true) ~= nil, shown)
    assert(shown:find('<div class="note">Context cleared.', 1, true) ~= nil, shown)
    assert(shown:find('href="/s/12"', 1, true) ~= nil or shown:find("#12", 1, true) ~= nil, shown)
    assert(body:close())
    fx.feed('{"type":"message","message":{"role":"user","content":"go"}}')
    local busy = ui_post(client, "/ui/do", { cmd = "clear" }, { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" })
    assert(busy.headers["hx-retarget"] == "#notice", busy.body)
  end)
end

local function test_an_htmx_page_is_counted_as_a_watcher()
  -- `serve --open` opens no tab after a restart while a page reads /ui/events.
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(fx.built.watchers() == 0)
    local res = get(client, "/ui/events", { stream = true })
    local body = assert(res.stream)
    local _ = ui_wrote(body, 1)
    assert(fx.built.watchers() == 1, tostring(fx.built.watchers()))
    assert(body:close())
  end)
end

--- The first bytes of a PNG and a little more: what the server takes as a picture.
local PNG <const> = "\137PNG\r\n\26\n" .. "rest of a picture"

local function test_a_picture_goes_up_comes_back_and_goes_with_a_message()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local page = headers({ ["x-agent-ui"] = "1", origin = ORIGIN })
    assert(client:post("/ui/image", { body = PNG, headers = headers({ origin = ORIGIN }) }).status == 403)
    assert(client:post("/ui/image", { body = "not a picture", headers = page }).status == 415)
    local up = client:post("/ui/image", { body = PNG, headers = page })
    assert(up.status == 200, up.body)
    local sha = assert(up.body:match('name="image" value="(%x+)"'), up.body)
    assert(up.body:find('<img src="/ui/img/' .. sha .. '" alt="a picture">', 1, true) ~= nil, up.body)
    local back = get(client, "/ui/img/" .. sha)
    assert(back.status == 200 and back.body == PNG and back.headers["content-type"] == "image/png", tostring(back.status))
    assert(get(client, "/ui/img/" .. string.rep("0", 64)).status == 404)
    assert(ui_post(client, "/ui/send", { text = "look", image = sha }).status == 204)
    local sent = assert(Json.decode_object(fx.sent[#fx.sent] or ""))
    local images = Json.array_of(sent["images"])!
    assert(sent["type"] == "prompt" and sent["text"] == "look" and #images == 1, fx.sent[#fx.sent])
    assert(Json.object_of(images[1])!["media_type"] == "image/png")
    local gone = ui_post(client, "/ui/send", { text = "x", image = string.rep("f", 64) })
    assert(gone.headers["hx-retarget"] == "#notice" and gone.body:find("gone", 1, true) ~= nil, gone.body)
  end)
end

local function test_a_kept_sessions_picture_is_read_from_the_session_after_a_restart()
  local data = "\255\216\255" .. "a jpeg"
  local library: Serve.Library = {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 4 then return nil, "no such session" end
      return { model = "m", restarts = 0, ended = false, messages = {
        { role = "user", content = { { type = "image", source = { type = "base64", media_type = "image/jpeg",
          data = Codec.base64(data) } } } } } }, ""
    end,
  }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local sha = Hash.hex_sha256(data)
    -- The server holds no picture yet: the page's ?s= names the session to read it from.
    assert(get(client, "/ui/img/" .. sha).status == 404)
    local res = get(client, "/ui/img/" .. sha, { query = { s = "4" } })
    assert(res.status == 200 and res.body == data and res.headers["content-type"] == "image/jpeg", tostring(res.status))
  end)
end

local function test_resume_and_stop_go_to_the_session()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/resume", {}).status == 204 and fx.sent[#fx.sent] == '{"type":"resume"}')
    assert(ui_post(client, "/ui/stop", {}).status == 204 and fx.sent[#fx.sent] == '{"type":"abort"}')
    assert(ui_post(client, "/ui/resume", {}, { origin = ORIGIN }).status == 403)
  end)
end

--- A page that loads afresh is given the session's saved messages, then only the events after them: kept events alone,
--- past their limits, lost the history and the tool boxes that later events update, and the page showed an empty log.
local function test_a_fresh_page_gets_the_saved_messages_then_the_events_after()
  local messages: mut {Json.Value} = {
    { role = "user", content = "hi" },
    { role = "assistant", content = { { type = "text", text = "**earlier**" } } },
  }
  local library: Serve.Library = {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set, models = LIBRARY.models,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 4 then return nil, "no session " .. tostring(id) end
      return { model = "m", restarts = 0, ended = false, messages = messages }, ""
    end,
  }
  local fx = fixture(library)
  -- As the agent does: a message is saved, then told.
  local function said(message: Json.Value)
    messages[#messages + 1] = message
    fx.built.feed(assert(Json.encode({ type = "message", message = message })))
  end
  local function read_until(body: Stream.Reader, mark: string): string
    local text = ""
    while text:find(mark, 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    return text
  end
  local function count(text: string, part: string): integer
    local _, n = text:gsub(part:gsub("%p", "%%%0"), "")
    return n
  end
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    -- The session starts again: its history, then more kept events than the limit holds.
    fx.built.feed('{"type":"session","id":4,"model":"m"}')
    for _ = 1, Serve.KEPT + 5 do
      fx.built.feed('{"type":"request","request":{"input_tokens":10,"output_tokens":1}}')
    end
    local first = assert(get(client, "/ui/events", { stream = true }).stream)
    local before = read_until(first, 'id="meta"')
    assert(count(before, "<strong>earlier</strong>") == 1 and before:find(">hi<", 1, true) ~= nil, before)
    assert(first:close())
    -- A prompt: the history up to it comes from the saved messages, once, and the turn from its events.
    fx.built.feed('{"type":"error","error":"only the log shows this"}')
    said({ role = "user", content = "go" })
    said({ role = "assistant", content = { { type = "text", text = "**now**" } } })
    local second = assert(get(client, "/ui/events", { stream = true }).stream)
    local after = read_until(second, "<strong>now</strong>")
    assert(count(after, "<strong>earlier</strong>") == 1 and count(after, ">go<") == 1, after)
    assert(after:find('<span class="sid">4</span>', 1, true) ~= nil, after)
    -- What only the log shows, before the prompt, stays: the saved messages do not hold it.
    assert(count(after, "only the log shows this") == 1, after)
    assert(after:find("<strong>earlier</strong>", 1, true)! < after:find(">go<", 1, true)!, after)
    assert(second:close())
    -- A log past its limit starts over, and the saved messages give what came before; not while a call waits for its
    -- result, which fills its box in the log.
    said({ role = "assistant", content = { { type = "tool_use", id = "t9", name = "run", input = { code = "1" } } } })
    for _ = 1, Serve.KEPT + 5 do
      fx.built.feed('{"type":"error","error":"a note"}')
    end
    said({ role = "user", content = { { type = "tool_result", tool_use_id = "t9", content = "done" } } })
    local third = assert(get(client, "/ui/events", { stream = true }).stream)
    local waited = read_until(third, 'id="ask"')
    assert(waited:find('class="tool ok" id="t-t9"', 1, true) ~= nil, waited:sub(1, 400))
    assert(third:close())
    fx.built.feed('{"type":"error","error":"after the cut"}')
    local fourth = assert(get(client, "/ui/events", { stream = true }).stream)
    local turn = read_until(fourth, 'id="ask"')
    assert(count(turn, ">go<") == 1 and count(turn, "<strong>now</strong>") == 1 and count(turn, "a note") == 0, turn:sub(1, 400))
    assert(turn:find('class="tool ok" id="t-t9"', 1, true) ~= nil and turn:find("after the cut", 1, true) ~= nil, turn:sub(1, 400))
    assert(fourth:close())
  end)
end

--- A session of 300 prompts and answers, its id 4, each prompt about 200 bytes.
local function long_library(): Serve.Library
  local messages: mut {Json.Value} = {}
  for i = 1, 300 do
    local asked: Json.Value = { role = "user", content = "prompt " .. tostring(i) .. " " .. ("x"):rep(200) }
    local answered: Json.Value = { role = "assistant", content = { { type = "text", text = "answer " .. tostring(i) } } }
    messages[#messages + 1] = asked
    messages[#messages + 1] = answered
  end
  return {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set, models = LIBRARY.models,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 4 then return nil, "no session " .. tostring(id) end
      return { model = "m", restarts = 0, ended = false, messages = messages }, ""
    end,
  }
end

--- The earlier parts of a log, fetched as the page's #older asks for them, from `html` (the page or an event that
--- has an #older) up: each fetch's HTML, newest first.
local function fetch_older(client: Web.TestClient, html: string): {string}
  local got: mut {string} = {}
  local first = html:match('<div id="older"[^>]-hx%-get="([^"]+)"[^>]-hx%-trigger="load"')
  assert(first ~= nil, "the first #older fetches as the page loads: " .. html:sub(1, 300))
  local url: string? = first
  while url ~= nil do
    local path, query = url:gsub("&amp;", "&"):match("^([^?]+)%?(.*)$")
    assert(path ~= nil and query ~= nil, url)
    local painted, before = query:match("painted=([%d.]+)&before=(%d+)")
    assert(painted ~= nil and before ~= nil, url)
    local res = get(client, path, { query = { painted = painted, before = before }, headers = { ["x-agent-ui"] = "1", ["hx-request"] = "true" } })
    assert(res.status == 200, res.body)
    assert(res.body:find('<div id="log" hx-swap-oob="afterbegin">', 1, true) == 1, res.body:sub(1, 80))
    assert(#res.body <= Serve.TAIL + 4096, tostring(#res.body))
    got[#got + 1] = res.body
    url = res.body:match('<div id="older" hx%-swap%-oob="true"[^>]- hx%-get="([^"]+)" hx%-trigger="near"')
    if url == nil then
      assert(res.body:find('<div id="older" hx%-swap%-oob="true"[^>]- data%-before="0"></div>') ~= nil, res.body:sub(-200))
    end
    assert(#got < 100, "the pages end")
  end
  return got
end

--- Each earlier page is older than the one before it, the oldest has the first prompt, and with `shown` (the end the
--- page has) every answer comes once.
local function check_pages(pages: {string}, shown: string)
  local newest = math.tointeger(tonumber(shown:match(">answer (%d+)<"))) or 301
  for _, data in ipairs(pages) do
    local top = assert(math.tointeger(tonumber(data:match(">answer (%d+)<"))))
    assert(top < newest, tostring(top) .. " " .. tostring(newest))
    newest = top
  end
  assert(pages[#pages]!:find(">prompt 1 x", 1, true) ~= nil, pages[#pages]!:sub(1, 200))
  local _, n = (shown .. table.concat(pages)):gsub(">answer %d+<", "")
  assert(n == 300, tostring(n))
end

--- A fresh stream of a long session (a page come back, a switch to it) sends only the log's end (at most
--- [`Serve.TAIL`]) and an #older that fetches what came before, a page at a time: never the whole log.
local function test_a_fresh_stream_sends_the_end_of_the_log_and_the_page_fetches_the_rest()
  local fx = fixture(long_library())
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    fx.built.feed('{"type":"session","id":4,"model":"m"}')
    local body = assert(get(client, "/ui/events", { stream = true }).stream)
    local text = ""
    while text:find('id="meta"', 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    assert(body:close())
    assert(#text <= Serve.TAIL + 16384, tostring(#text))
    assert(text:find(">answer 300<", 1, true) ~= nil and text:find(">prompt 1 x", 1, true) == nil, text:sub(1, 200))
    assert(text:find('hx-swap-oob="afterbegin"', 1, true) == nil, "nothing is put above by the stream")
    check_pages(fetch_older(client, text), text)
  end)
end

--- A long session's page is drawn with only the end of its log (at most [`Serve.TAIL`]): every deferred script waits for
--- the whole document, and a phone did not run the scripts of a 293 KB page. Its stream sends none of the log; its
--- #older fetches the rest, a page at a time, and each message comes once.
local function test_a_long_sessions_page_is_drawn_with_its_end_and_fetches_the_rest_a_page_at_a_time()
  local fx = fixture(long_library())
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    fx.built.feed('{"type":"session","id":4,"model":"m"}')
    local page = get(client, "/s/4").body
    local log = assert(page:match('<div id="log" sse%-swap="log" hx%-swap="beforeend">(.-)</main>'), page:sub(1, 400))
    assert(#log <= Serve.TAIL + 4096, tostring(#log))
    assert(log:find(">answer 300<", 1, true) ~= nil and log:find(">answer 1<", 1, true) == nil, log:sub(1, 200))
    local mark = assert(page:match('sse%-connect="/ui/events%?painted=([^"]+)"'), page:sub(1, 400))
    assert(mark:match("^%d+%.%d+%.%d+$") ~= nil, mark)
    local body = assert(get(client, "/ui/events", { query = { painted = mark }, stream = true }).stream)
    local text = ""
    while text:find('id="meta"', 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    assert(body:close())
    assert(text:find(">answer ", 1, true) == nil, "the stream sends none of the log: " .. text:sub(1, 300))
    check_pages(fetch_older(client, page), log)
    -- A page drawn before the log started over (another cut) is told there is nothing before.
    local stale = get(client, "/ui/older", { query = { painted = "4.9", before = "3" } }).body
    assert(stale == '<div id="older" hx-swap-oob="true"></div>', stale)
  end)
end

--- The bodies of shut code and output boxes are left out of a page as it is drawn (about four fifths of a long
--- session's bytes); each comes from /ui/fold as the reader opens its box. A small one stays.
local function test_shut_boxes_are_drawn_without_their_bodies_and_fetched_as_they_open()
  local big = ("line of output\n"):rep(200)
  local messages: {Json.Value} = {
    { role = "user", content = "go" },
    { role = "assistant", content = {
      { type = "tool_use", id = "a1", name = "run", input = { code = "print(1)" } },
      { type = "tool_use", id = "a2", name = "run", input = { code = "print(2)" } },
    } },
    { role = "user", content = {
      { type = "tool_result", tool_use_id = "a1", content = big },
      { type = "tool_result", tool_use_id = "a2", content = "small" },
    } },
    { role = "assistant", content = { { type = "text", text = "done" } } },
  }
  local library: Serve.Library = {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set, models = LIBRARY.models,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 4 then return nil, "no session " .. tostring(id) end
      return { model = "m", restarts = 0, ended = false, messages = messages }, ""
    end,
  }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    fx.built.feed('{"type":"session","id":4,"model":"m"}')
    local page = get(client, "/s/4").body
    local log = assert(page:match('<div id="log" sse%-swap="log" hx%-swap="beforeend">(.-)</main>'), page:sub(1, 400))
    assert(log:find("line of output", 1, true) == nil, "the big output is left out")
    assert(log:find(">small<", 1, true) ~= nil, "the small output stays: " .. log)
    local url = assert(log:match('<details class="output" data%-key="t%-a1:output" hx%-get="([^"]+)" hx%-trigger="toggle once"'), log)
    local key = assert(url:match("key=(.+)$"))
    local res = get(client, "/ui/fold", { query = { key = key }, headers = { ["x-agent-ui"] = "1", ["hx-request"] = "true" } })
    assert(res.status == 200 and res.body:find('<pre class="out">line of output', 1, true) ~= nil, res.body:sub(1, 300))
    local _, n = res.body:gsub("line of output", "")
    assert(n == 200, tostring(n))
    assert(get(client, "/ui/fold", { query = { key = "t-zz:output" } }).body == "")
  end)
end

--- A page loads with its session's log already in it (the first paint): it shows the log before its stream opens,
--- and the stream, opened with the page's mark, sends the header and what is new, not the log again. A stream whose
--- mark is not the lane's (a page from before the context went past its limits) gets the log afresh.
local function test_a_page_loads_with_its_log_and_its_stream_does_not_send_it_again()
  local messages: mut {Json.Value} = {}
  for i = 1, 3 do
    local asked: Json.Value = { role = "user", content = "prompt " .. tostring(i) }
    local answered: Json.Value = { role = "assistant", content = { { type = "text", text = "answer " .. tostring(i) } } }
    messages[#messages + 1] = asked
    messages[#messages + 1] = answered
  end
  local library: Serve.Library = {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set, models = LIBRARY.models,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 4 then return nil, "no session " .. tostring(id) end
      return { model = "m", restarts = 0, ended = false, messages = messages }, ""
    end,
  }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    fx.built.feed('{"type":"session","id":4,"model":"m"}')
    local page = get(client, "/s/4").body
    local log = assert(page:match('<div id="log" sse%-swap="log" hx%-swap="beforeend">(.-)</main>'), page)
    assert(log:find(">answer 1<", 1, true) ~= nil and log:find(">answer 3<", 1, true) ~= nil, log)
    local mark = assert(page:match('sse%-connect="/ui/events%?painted=([^"]+)"'), page)
    local function opened(painted: string): string
      local body = assert(get(client, "/ui/events", { query = { painted = painted }, stream = true }).stream)
      local text = ""
      while text:find('id="meta"', 1, true) == nil do
        local chunk, why = body:read()
        assert(chunk is string, tostring(why) .. ": " .. text)
        text = text .. chunk
      end
      assert(body:close())
      return text
    end
    local again = opened(mark)
    assert(again:find(">answer ", 1, true) == nil and again:find('<div id="log" hx-swap-oob="innerHTML">', 1, true) == nil, again)
    local stale = opened("4.0")
    assert(stale:find(">answer 3<", 1, true) ~= nil and stale:find('<div id="log" hx-swap-oob="innerHTML">', 1, true) ~= nil, stale)
  end)
end

--- What a function you run prints is kept with the session's events, so a page that loads afresh shows it too; and
--- no secret is in it: a saved one is cut out, and a row's "<secret>" that the page did not fill is refused.
local function test_your_functions_are_kept_for_a_reload_without_a_secret()
  local store: mut {string: string} = {}
  local base = keeping(store)
  local library: Serve.Library = { list = base.list, load = base.load, settings = base.settings, set = base.set,
    value = function(name: string): string? return store[name] end }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    fx.built.feed('{"type":"session","id":7,"model":"m"}')
    assert(connecting(client, "anthropic sk-ant-12345678").status == 200)
    assert(connecting(client, "github <secret>").headers["hx-retarget"] == "#notice")
    -- A secret that turns up in a function's output, whatever put it there, is cut out.
    store["OPENROUTER_API_KEY"] = "OpenRouter"
    local shown = connecting(client, "").body
    assert(shown:find("OpenRouter", 1, true) == nil and shown:find("(a secret)", 1, true) ~= nil, shown)
    local res = get(client, "/ui/events", { stream = true })
    local body = assert(res.stream)
    local text = ""
    while text:find("(a secret)", 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    assert(text:find("New sessions use it.", 1, true) ~= nil, text)
    assert(text:find("sk-ant-12345678", 1, true) == nil and text:find("OpenRouter", 1, true) == nil, text)
    assert(body:close())
  end)
end

--- What the page read is kept: a session with messages after it says "new" in the list until a read covers them;
--- each event stream names its own page first.
local function test_reads_and_opened_boxes_are_kept_and_each_page_has_an_id()
  local held: mut {string: string} = {}
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return { { id = 4, started = "2026-11-28 18:00:00", model = "m", messages = 3, first = "hi", cost = 0, context = 9, last = 1795990740 } }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
    held = function(name: string): string? return held[name] end,
    hold = function(name: string, value?: string): boolean, string
      if value == nil then held[name] = nil else held[name] = value end
      return true, ""
    end,
  }
  Web.with_client(fixture(library).built.app, function(client: Web.TestClient)
    signed_in(client)
    local before = get(client, "/ui/sessions").body
    assert(before:find("asleep · new ·", 1, true) ~= nil, before)
    assert(ui_post(client, "/ui/read", { session = "4", at = "1795990740" }).status == 204)
    assert(get(client, "/ui/sessions").body:find("new ·", 1, true) == nil, "a read session does not")
    assert((held["ui_read"] or ""):find('"4":1795990740', 1, true) ~= nil, tostring(held["ui_read"]))
    assert(ui_post(client, "/ui/read", { session = "x", at = "1" }).status == 400)
    assert(ui_post(client, "/ui/open", { key = "t-t1:code", open = "0" }).status == 204)
    assert(ui_post(client, "/ui/open", { key = "<b>", open = "1" }).status == 400)
    assert((held["ui_open"] or ""):find('"t-t1:code":false', 1, true) ~= nil, tostring(held["ui_open"]))
    local res = get(client, "/ui/events", { stream = true })
    local first = ui_wrote(assert(res.stream), 2)
    assert(first:find('<span id="page" hidden data%-page="[%w]+" hx%-swap%-oob="true"></span>') ~= nil, first)
  end)
  -- A server built afresh draws the box as the reader left it.
  local View = require("cmd.cosmic.agent.web.view")
  View.opened = {}
  Web.with_client(fixture(library).built.app, function(_client: Web.TestClient)
    assert(View.opened["t-t1:code"] == false)
  end)
  View.opened = {}
end

--- A prompt from a page that named its zone ends with the reader's local time, which the log does not show.
local function test_a_prompt_carries_the_readers_local_time()
  local la = assert(Time.zone("America/Los_Angeles"))
  assert(Serve.sent_line(1795997820 * 1000000000, la, "America/Los_Angeles") == "[sent Sun 2026-11-29 16:17 PST, America/Los_Angeles]",
    Serve.sent_line(1795997820 * 1000000000, la, "America/Los_Angeles"))
  assert(Serve.sent_line(1795997820 * 1000000000) == "")
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/send", { text = "hi" }, { ["x-agent-ui"] = "1", origin = ORIGIN, cookie = "agent_tz=America/Los_Angeles" }).status == 204)
    local sent = fx.sent[#fx.sent] or ""
    assert(sent:find("hi\\n\\n[sent ", 1, true) ~= nil and sent:find("America/Los_Angeles]", 1, true) ~= nil, sent)
  end)
  local View = require("cmd.cosmic.agent.web.view")
  assert(Html.raw(View.user("hi\n\n[sent Sun 2026-11-29 16:17 PST, America/Los_Angeles]")) == '<div class="msg user">hi</div>')
end
