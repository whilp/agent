--- The page of `cosmic agent serve` ([`build.agent_serve`]): who may open it,
--- what a command must come with, and what a page that loads late is given.

local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Time = require("cosmic.time")
local Json = require("cosmic.json")
local Test = require("cosmic.test")
local Serve = require("build.agent_serve")
local Usage = require("build.agent_usage")
local Events = require("build.agent_events")
local type Sessions = require("cosmic.agent.sessions")
local type Config = require("cosmic.agent.config")
local Stream = require("cosmic.stream")
local Web = require("cosmic.web")
local Net = require("cosmic.net")
local Assets = require("cosmic.web.assets")
local Fs = require("cosmic.fs")
local type Failure = require("cosmic.failure")
local type Tailscale = require("cosmic.tailscale")

-- The page is the files of the tool's directory, which the default fixture reads.
Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }

local TOKEN <const> = "secret-token"
local ORIGIN <const> = "http://127.0.0.1:8765"

--- A page over a fake session: the lines sent to it are kept in `sent`.
local record Fixture
  built: Serve.Built
  sent: mut {string}
  --- Makes the session refuse every later line.
  hang_up: function()
end

--- Two kept sessions: 4 holds a call and its result, and every other id is missing.
local LIBRARY <const>: Serve.Library = {
  list = function(): {Sessions.Summary}?, string
    return { { id = 4, started = "2026-11-28 18:00:00", model = "m", messages = 3, first = "hi", cost = 0.5, context = 9 },
      { id = 2, started = "2026-11-27 10:00:00", model = "m", messages = 1, first = "<b>x</b>", cost = 0, context = 1 } }, ""
  end,
  load = function(id: integer): Sessions.Loaded?, string
    if id ~= 4 then return nil, "no session " .. tostring(id) end
    return { model = "m", restarts = 0, ended = false, messages = {
      { role = "user", content = "hi" },
      { role = "assistant", content = { { type = "text", text = "**ok** <b>" },
        { type = "tool_use", id = "t1", name = "run", input = { code = "1" } } } },
      { role = "user", content = { { type = "tool_result", tool_use_id = "t1", content = "1" } } },
    } }, ""
  end,
  settings = function(): {string: boolean}?, string return {}, "" end,
  set = function(_name: string, _value?: string): boolean, string return true, "" end,
  models = function(): {Json.Value}?, string
    return { { id = "openai/gpt-5", name = "GPT-5" } }, ""
  end,
}

--- The socket a test's tailnet server is reached at.
local SOCKET <const> = "/run/user/1000/cosmic.sock"

--- This node itself, as whois names it: any process here, the serve proxy too, connects from its address.
local OWN <const>: Tailscale.WhoIs = {
  node = { id = 1, stable_id = "nSELF", name = "box.tail1234.ts.net", host_name = "box", os = "linux",
    user_id = 42, addresses = { "100.64.0.1" }, tags = {} },
  user = { id = 42, login_name = "me@example.com", display_name = "Me" },
  tagged = false,
  caps = {},
  own = true,
}

local function fixture(library?: Serve.Library, origin?: string, changed?: function(), login?: string, sid?: string, assets?: Assets.Source,
                       events?: Events.Store, restart?: function(tool?: string): string?, string): Fixture
  local sent: mut {string} = {}
  local open = true
  local built = Serve.build{
    token = TOKEN,
    port = 8765,
    library = library or LIBRARY,
    origin = origin,
    changed = changed,
    login = login,
    sid = sid,
    assets = assets,
    events = events,
    restart = restart,
    socket = if login ~= nil then SOCKET else nil end,
    whois = function(address: string): (Tailscale.WhoIs | false) | (nil, Failure)
      if address == "100.64.0.1" then return OWN end
      return false
    end,
    send = function(line: string): boolean, string
      if not open then return false, "gone" end
      sent[#sent + 1] = line
      return true, ""
    end,
  }
  return { built = built, sent = sent, hang_up = function() open = false end }
end

--- Headers as a browser at the page sends them.
local function headers(more?: {string: string}): {string: string}
  local all: mut {string: string} = { host = "127.0.0.1:8765" }
  for name, value in pairs(more or {}) do
    all[name] = value
  end
  return all
end

local function get(client: Web.TestClient, path: string, opts?: Web.TestOptions): Web.TestResponse
  local given = opts or {}
  return client:get(path, { query = given.query, stream = given.stream, headers = headers(given.headers) })
end

local function signed_in(client: Web.TestClient)
  local res = get(client, "/login", { query = { token = TOKEN } })
  assert(res.status == 303 and res.headers["location"] == "/", tostring(res.status))
end

local function command(client: Web.TestClient, body: Json.Value, given?: {string: string}): Web.TestResponse
  return client:post("/command", { json = body, headers = headers(given or { ["x-agent-ui"] = "1", origin = ORIGIN }) })
end

local function test_nothing_opens_without_the_token()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    for _, path in ipairs({ "/", "/app.js", "/app.css", "/events" }) do
      assert(get(client, path).status == 401, path)
    end
    assert(get(client, "/login").status == 403)
    assert(get(client, "/login", { query = { token = "guess" } }).status == 403)
    assert(command(client, { type = "abort" }).status == 401)
    assert(#fx.sent == 0)
  end)
end

local function test_the_token_gives_a_strict_cookie_and_the_page()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    local login = get(client, "/login", { query = { token = TOKEN } })
    local cookie = login.headers["set-cookie"] or ""
    assert(cookie:find("HttpOnly", 1, true) ~= nil and cookie:find("SameSite=Strict", 1, true) ~= nil, cookie)
    local page = get(client, "/")
    assert(page.status == 200 and page.body:find("/app.js", 1, true) ~= nil)
    local policy = page.headers["content-security-policy"] or ""
    assert(policy:find("script-src 'self'", 1, true) ~= nil and policy:find("unsafe", 1, true) == nil, policy)
    assert(get(client, "/app.js").status == 200 and get(client, "/app.css").status == 200)
  end)
end

local function test_a_foreign_host_is_refused()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/", { headers = { host = "evil.example" } }).status ~= 200)
  end)
end

local function test_a_command_must_come_from_the_page()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(command(client, { type = "abort" }, {}).status == 403)
    assert(command(client, { type = "abort" }, { ["x-agent-ui"] = "1" }).status == 403)
    assert(command(client, { type = "abort" }, { ["x-agent-ui"] = "1", origin = "http://evil.example" }).status == 403)
    assert(#fx.sent == 0)
  end)
end

local function test_a_command_goes_to_the_session_as_one_line()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(command(client, { type = "prompt", text = "hi\nthere", extra = 1 }).status == 204)
    assert(command(client, { type = "abort" }).status == 204)
    assert(#fx.sent == 2)
    local first = assert(Json.decode_object(fx.sent[1]))
    assert(first["type"] == "prompt" and first["text"] == "hi\nthere" and first["extra"] == nil)
    assert(not fx.sent[1]!:find("\n", 1, true))
    assert(fx.sent[2] == '{"type":"abort"}')
  end)
end

local function test_a_command_that_is_not_one_is_refused()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(command(client, { type = "exec", text = "x" }).status == 400)
    assert(command(client, { type = "prompt" }).status == 400)
    assert(command(client, { type = "prompt", text = "  " }).status == 400)
    assert(command(client, { text = "x" }).status == 400)
    assert(client:post("/command", { body = "[1]", content_type = "application/json",
      headers = headers({ ["x-agent-ui"] = "1", origin = ORIGIN }) }).status == 400)
    assert(#fx.sent == 0)
    fx.hang_up()
    assert(command(client, { type = "abort" }).status == 503)
  end)
end

--- What a stream writes until it has written `count` events, its `retry` line
--- and its comments not counted.
local function wrote(body: Stream.Reader, count: integer): string
  local text = ""
  local function seen(): integer
    local n = 0
    for _ in text:gmatch("event: agent\n") do
      n = n + 1
    end
    return n
  end
  while seen() < count do
    local chunk, why = body:read()
    assert(chunk is string, tostring(why))
    text = text .. chunk
  end
  return text
end

--- Opens `/events` as the page does.
local function events(client: Web.TestClient, more?: {string: string}): Stream.Reader
  local res = get(client, "/events", { stream = true, headers = more })
  assert(res.status == 200 and res.headers["content-type"] == "text/event-stream", tostring(res.status))
  return assert(res.stream)
end

local function test_a_page_that_loads_late_is_given_what_was_kept()
  local fx = fixture()
  fx.built.feed('{"type":"session","id":7}')
  fx.built.feed("   ")
  fx.built.feed('{"type":"end","ok":true}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    local first = wrote(body, 2)
    assert(first:find('event: agent\nid: 1\ndata: {"type":"session","id":7}\n\nevent: agent\nid: 2\n' ..
        'data: {"type":"end","ok":true}\n\n', 1, true) ~= nil, first)
    fx.built.feed('{"type":"error","error":"x"}')
    assert(wrote(body, 1) == 'event: agent\nid: 3\ndata: {"type":"error","error":"x"}\n\n')
    assert(body:close())
  end)
end

local function test_a_kept_sid_signs_in_a_page_from_before_the_restart_and_it_is_counted()
  local fx = fixture(nil, nil, nil, nil, "kept-sid")
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    assert(get(client, "/", { headers = { cookie = "agent_serve_8765=other" } }).status == 401)
    assert(fx.built.watchers() == 0)
    local body = events(client, { cookie = "agent_serve_8765=kept-sid" })
    assert(fx.built.watchers() == 1)
    assert(body:close())
  end)
end

local function test_a_page_that_comes_back_is_given_only_what_it_missed()
  local fx = fixture()
  fx.built.feed('{"type":"session","id":7}')
  fx.built.feed('{"type":"end","ok":true}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client, { ["Last-Event-ID"] = "1" })
    local got = wrote(body, 1)
    assert(got:find('id: 2\ndata: {"type":"end","ok":true}', 1, true) ~= nil, got)
    assert(got:find('"session"', 1, true) == nil, got)
    assert(body:close())
  end)
end

local function test_a_line_too_long_for_the_page_is_told_as_a_small_one()
  local fx = fixture()
  fx.built.feed('{"type":"message","pad":"' .. ("x"):rep(Serve.MAX_EVENT) .. '"}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    local first = wrote(body, 1)
    assert(first:find('"type":"large"', 1, true) ~= nil and first:find('"of":"message"', 1, true) ~= nil, first)
    assert(#first < 200)
    assert(body:close())
  end)
end

local function test_the_end_of_the_session_reaches_the_page_once()
  local fx = fixture()
  fx.built.finish("code 1")
  fx.built.finish("again")
  assert(fx.built.kept() == 1)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    assert(wrote(body, 1):find('"type":"exit"', 1, true) ~= nil)
    assert(body:close())
  end)
end

local function test_the_cookie_is_named_by_the_port()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    local login = get(client, "/login", { query = { token = TOKEN } })
    local cookie = login.headers["set-cookie"] or ""
    assert(cookie:find("^agent_serve_8765=") ~= nil, cookie)
  end)
end

local function test_a_command_from_the_localhost_page_is_taken()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(command(client, { type = "abort" }, { ["x-agent-ui"] = "1", origin = "http://localhost:8765" }).status == 204)
    assert(command(client, { type = "abort" }, { ["x-agent-ui"] = "1", origin = "http://localhost:9999" }).status == 403)
    assert(#fx.sent == 1)
  end)
end

local function test_the_oldest_events_go_past_the_most_kept()
  local fx = fixture()
  for i = 1, Serve.KEPT + 5 do
    fx.built.feed('{"type":"n","i":' .. tostring(i) .. '}')
  end
  assert(fx.built.kept() == Serve.KEPT)
end

local function test_the_script_writes_no_markup_but_the_servers()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local script = get(client, "/app.js").body
    for _, word in ipairs({ "innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(",
        "createContextualFragment" }) do
      assert(script:find(word, 1, true) == nil, word)
    end
    -- The script parses no markup: htmx swaps in the fragments the server made.
    assert(script:find("parseFromString", 1, true) == nil)
  end)
end

--- The type rules of the page (doc: IBM Plex Sans and Mono served from here; sizes 16/14/12 and weights
--- 400/600 only; rounded corners): every size, weight, family and corner in app.css is one of these.
local function test_the_stylesheet_keeps_to_the_type_scale()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local css = get(client, "/app.css").body:gsub("/%*.-%*/", "")
    local faces = 0
    for face in css:gmatch("@font%-face%s*(%b{})") do
      faces = faces + 1
      assert(face:find('font%-family: "IBM Plex %a+";') ~= nil, face)
      assert(face:find('src: url%("/plex%-[%w%-]+%.woff2"%)') ~= nil, face)
    end
    assert(faces >= 4, tostring(faces))
    local rest = css:gsub("@font%-face%s*%b{}", "")
    local sizes: {string: boolean} = { ["var(--t-body)"] = true, ["var(--t-ui)"] = true, ["var(--t-small)"] = true, ["inherit"] = true }
    for name, px in rest:gmatch("%-%-t%-(%a+):%s*([^;]+);") do
      assert(({ body = "16px", ui = "14px", small = "12px" })[name] == px, name .. " " .. px)
    end
    for prop, raw in rest:gmatch("([%a%-]+)%s*:%s*([^;{}]+)") do
      local value = raw:gsub("%s*!important", ""):match("^%s*(.-)%s*$")!
      if prop == "font-size" then
        assert(sizes[value] == true, "font-size: " .. value)
      elseif prop == "font-weight" then
        assert(value == "400" or value == "600", "font-weight: " .. value)
      elseif prop == "font-family" then
        assert(value == "var(--sans)" or value == "var(--mono)" or value == "inherit", "font-family: " .. value)
      elseif prop == "font-style" then
        error("font-style: " .. value .. " (no italic Plex Mono is served; the faces set the style)")
      elseif prop == "font" and value ~= "inherit" then
        local weight, size, family = value:match("^([46]?0?0?)%s*(var%(%-%-t%-%a+%))[/%d.]*%s+(var%(%-%-%a+%))$")
        assert(size ~= nil and sizes[size] == true and (weight == "" or weight == "400" or weight == "600") and
            (family == "var(--sans)" or family == "var(--mono)"), "font: " .. value)
      elseif prop:sub(1, 2) ~= "--" and prop:find("radius$") ~= nil then
        assert(value:find("^var%(%-%-radius[%a%-]*%)$") ~= nil or value == "0" or value == "999px" or value == "50%" or
            value == "inherit", prop .. ": " .. value)
      end
    end
  end)
end

local function test_a_messages_words_are_its_text_blocks()
  assert(Serve.words("plain") == "plain")
  assert(Serve.words(Json.array({ { type = "text", text = "a" }, { type = "tool_use", id = "t" },
    { type = "text", text = "" }, { type = "text", text = "b" } })) == "a\n\nb")
  assert(Serve.words(Json.array({})) == "")
  assert(Serve.words(42) == "")
end

local function test_an_assistants_words_reach_the_page_as_safe_html()
  local line = Json.encode({ type = "message", message = { role = "assistant", content = Json.array({
    { type = "text", text = "# Hi\n\n- *one*\n- `two`\n\n```lua\nx = 1 < 2\n```\n\n[a](https://x.example) " ..
        "[b](javascript:alert) <script>alert(1)</script>" } }) } })!
  local shown = Serve.with_html(line)
  local object = Json.decode_object(shown)!
  assert(Json.object_of(object["message"]) ~= nil, shown)
  local html = Json.string_of(object["html"])!
  for _, part in ipairs({ "<h1>Hi</h1>", "<li><em>one</em></li>", "<code>two</code>",
      '<pre><code class="language-lua">x = 1 &lt; 2\n</code></pre>', 'href="https://x.example"', 'href="about:invalid"',
      "&lt;script&gt;" }) do
    assert(html:find(part, 1, true) ~= nil, part .. " in " .. html)
  end
  assert(html:find("<script", 1, true) == nil and html:find("javascript:", 1, true) == nil, html)
  -- What is not an assistant's words is left as it is.
  for _, other in ipairs({ '{"type":"message","message":{"role":"user","content":"# hi"}}',
      '{"type":"message","message":{"role":"assistant","content":[{"type":"tool_use","id":"t"}]}}',
      '{"type":"end","ok":true}', "not json" }) do
    assert(Serve.with_html(other) == other, other)
  end
end

local function test_the_page_is_sent_the_html_and_a_late_page_too()
  local fx = fixture()
  fx.built.feed('{"type":"message","message":{"role":"assistant","content":"**b**"}}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    local first = wrote(body, 1)
    assert(first:find('"html":"<p><strong>b</strong></p>\\n"}', 1, true) ~= nil, first)
    assert(body:close())
  end)
end

local function test_deltas_are_sent_but_not_kept()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    fx.built.feed('{"type":"delta","text":"he","index":0}')
    fx.built.feed('{"type":"message","message":{"role":"assistant","content":"hello"}}')
    local got = wrote(body, 2)
    assert(got:find('data: {"type":"delta","text":"he","index":0}', 1, true) ~= nil, got)
    assert(got:find('"html":"<p>hello</p>', 1, true) ~= nil, got)
    assert(fx.built.kept() == 1)
    assert(body:close())
  end)
end

local function test_a_message_whose_html_is_too_long_is_sent_without_it()
  local fx = fixture()
  local words = ("*a* "):rep(Serve.MAX_EVENT // 6)
  fx.built.feed('{"type":"message","message":{"role":"assistant","content":"' .. words .. '"}}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local body = events(client)
    local first = wrote(body, 1)
    assert(first:find('"html"', 1, true) == nil and first:find('"role":"assistant"', 1, true) ~= nil, #first)
    assert(body:close())
  end)
end

local function test_the_manifest_and_icon_open_without_the_cookie()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    local manifest = get(client, "/manifest.webmanifest")
    assert(manifest.status == 200 and manifest.headers["content-type"] == "application/manifest+json")
    local parsed = assert(Json.decode_object(manifest.body))
    assert(parsed["start_url"] == "/" and parsed["display"] == "standalone")
    local icon = get(client, "/icon.svg")
    assert(icon.status == 200 and icon.headers["content-type"] == "image/svg+xml" and icon.body:find("<svg", 1, true) ~= nil)
    for _, path in ipairs({ "/sw.js", "/version", "/list", "/s/4", "/ui/palette" }) do
      assert(get(client, path).status == 401, path)
    end
  end)
end

local function test_the_worker_keeps_only_the_shell()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local worker = get(client, "/sw.js")
    assert(worker.status == 200 and worker.headers["content-type"] == "text/javascript; charset=utf-8")
    assert(worker.body:find('"/events"', 1, true) == nil and worker.body:find('"/command"', 1, true) == nil, worker.body)
    assert(worker.body:find('method !== "GET"', 1, true) ~= nil)
    assert(get(client, "/").body:find('rel="manifest"', 1, true) ~= nil)
  end)
end

local function test_the_page_names_its_scripts_by_their_content()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local page = get(client, "/").body
    local v = page:match('src="/app%.js%?v=(%x+)"')
    assert(v ~= nil and #v == 16, page)
    assert(page:match('href="/app%.css%?v=%x+"') ~= nil and page:match('src="/times%.js%?v=%x+"') ~= nil, page)
    -- That version is kept for good; the bare URL, or another version, for no time.
    local named = get(client, "/app.js", { query = { v = v } })
    assert(named.status == 200 and named.headers["cache-control"] == "public, max-age=31536000, immutable", named.headers["cache-control"])
    assert(get(client, "/app.js").headers["cache-control"] == "no-store")
    assert(get(client, "/app.js", { query = { v = "0123456789abcdef" } }).headers["cache-control"] == "no-store")
  end)
end

local function test_the_page_lists_the_kept_sessions()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/ui/sessions")
    assert(res.status == 200 and res.headers["cache-control"] == "no-store", tostring(res.status))
    assert(res.body:find("<b>#4</b> hi", 1, true) ~= nil and res.body:find("&lt;b&gt;x&lt;/b&gt;", 1, true) ~= nil, res.body)
    local page = get(client, "/list")
    assert(page.status == 200 and page.body:find("<!doctype html>", 1, true) ~= nil and page.body:find("<b>#4</b>", 1, true) ~= nil)
  end)
end

local function test_the_page_shows_one_kept_session()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/ui/past/4")
    assert(res.status == 200, tostring(res.status))
    assert(res.body:find("<p><strong>ok</strong> &lt;b&gt;</p>", 1, true) ~= nil, res.body)
    for _, bad in ipairs({ "9", "x", "1e3" }) do
      assert(get(client, "/s/" .. bad).status == 404, bad)
    end
  end)
end

local function test_sessions_that_cannot_be_read_say_why()
  local fx = fixture({
    list = function(): {Sessions.Summary}?, string return nil, "no data directory" end,
    load = function(_id: integer): Sessions.Loaded?, string return nil, "no data directory" end,
    settings = LIBRARY.settings,
    set = LIBRARY.set,
  })
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/s/4")
    assert(res.status == 404 and res.body:find("no data directory", 1, true) ~= nil, res.body)
    assert(get(client, "/ui/sessions").body:find("no sessions yet", 1, true) ~= nil)
  end)
end

local function test_an_origin_is_a_scheme_a_host_and_a_port()
  assert(Serve.origin("https://Pi.Example.ts.net") == "https://pi.example.ts.net")
  assert(Serve.origin("https://pi.example.ts.net/") == "https://pi.example.ts.net")
  assert(Serve.origin("https://pi:443") == "https://pi")
  assert(Serve.origin("http://pi:8080") == "http://pi:8080")
  for _, bad in ipairs({ "pi", "ftp://pi", "https://pi/x", "https://pi?a=1", "https://pi#x", "https://u@pi" }) do
    local got, why = Serve.origin(bad)
    assert(got == nil and why ~= "", bad)
  end
end

local function test_the_proxied_origin_is_taken_with_a_secure_cookie()
  local public = "https://pi.example.ts.net"
  local fx = fixture(nil, public)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    -- The browser is on the proxy's https page, so it sends the Secure cookie.
    client.scheme = "https"
    local login = client:get("/login", { query = { token = TOKEN }, headers = { host = "pi.example.ts.net" } })
    assert(login.status == 303, tostring(login.status))
    assert((login.headers["set-cookie"] or ""):find("Secure", 1, true) ~= nil)
    local at: {string: string} = { ["host"] = "pi.example.ts.net", ["x-agent-ui"] = "1", ["origin"] = public }
    assert(client:get("/", { headers = { host = "pi.example.ts.net" } }).status == 200)
    assert(client:post("/command", { json = { type = "abort" }, headers = at }).status == 204)
    -- The loopback page still works, and another site still does not.
    assert(command(client, { type = "abort" }).status == 204)
    assert(command(client, { type = "abort" }, { ["x-agent-ui"] = "1", origin = "https://evil.example" }).status == 403)
    assert(get(client, "/", { headers = { host = "evil.example" } }).status ~= 200)
    assert(#fx.sent == 2)
  end)
end

local function test_a_loopback_cookie_is_not_secure()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    local login = get(client, "/login", { query = { token = TOKEN } })
    assert((login.headers["set-cookie"] or ""):find("Secure", 1, true) == nil)
  end)
end

--- A library whose settings are kept in a table, as the file keeps them.
local function keeping(store: mut {string: string}): Serve.Library
  return {
    list = LIBRARY.list,
    load = LIBRARY.load,
    value = function(name: string): string? return store[name] end,
    settings = function(): {string: boolean}?, string
      local set: mut {string: boolean} = {}
      for name in pairs(store) do
        set[name] = true
      end
      return set, ""
    end,
    set = function(name: string, value?: string): boolean, string
      if value == "" then return false, "a setting is not empty" end
      if value == nil then store[name] = nil else store[name] = value end
      return true, ""
    end,
  }
end

--- Runs /connect with `arg`, as the line does from the page.
local function connecting(client: Web.TestClient, what: string, given?: {string: string}): Web.TestResponse
  return client:post("/ui/do", { form = { cmd = "connect", arg = what }, headers = headers(given or { ["x-agent-ui"] = "1", origin = ORIGIN }) })
end

local function test_connect_says_what_is_connected_but_never_a_value()
  local store: mut {string: string} = { ANTHROPIC_API_KEY = "sk-secret" }
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    assert(connecting(client, "", { ["x-agent-ui"] = "1", origin = ORIGIN }).status == 401)
    signed_in(client)
    local res = connecting(client, "")
    assert(res.status == 200 and res.headers["hx-retarget"] == "#log" and res.headers["hx-reswap"] == "beforeend", tostring(res.status))
    assert(res.body:find("sk-secret", 1, true) == nil, res.body)
    assert(res.body:find('<p class="on"><strong>Anthropic</strong>: connected (a key is saved). <code>/connect anthropic off</code> forgets it.', 1, true) ~= nil, res.body)
    assert(res.body:find('<p class="off"><strong>OpenRouter</strong>: not connected. <a href="/ui/openrouter/start">', 1, true) ~= nil and res.body:find('href="/ui/openrouter/start"', 1, true) ~= nil, res.body)
  end)
end

local function test_the_old_page_takes_a_model_command()
  local fx = fixture()
  local sent = fx.sent
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(command(client, { type = "model", text = "openai/gpt-5" }).status == 204)
    assert(command(client, { type = "model" }).status == 400)
    assert(#sent == 1 and sent[1]:find('"model"', 1, true) ~= nil, tostring(#sent))
  end)
end

local function test_models_keeps_those_that_take_tools_with_prices_a_million_tokens()
  local body = assert(Json.encode({ data = {
    { id = "openai/gpt-5", name = "GPT-5", context_length = 400000, supported_parameters = { "tools", "seed" },
      pricing = { prompt = "0.000001", completion = "0.00001" } },
    { id = "x/no-tools", name = "No", supported_parameters = { "seed" } },
    { id = "bare", name = "not maker/model" },
  } }))
  local list = assert(Serve.models(body))
  assert(#list == 1)
  local one = assert(Json.object_of(list[1]))
  assert(one["id"] == "openai/gpt-5" and one["context"] == 400000 and one["prompt"] == 1 and one["completion"] == 10)
  assert(Serve.models("[]") == nil)
end

local function test_a_connect_that_is_not_from_the_page_or_not_known_is_refused()
  local store: mut {string: string} = {}
  local calls = 0
  local fx = fixture(keeping(store), nil, function() calls = calls + 1 end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(connecting(client, "anthropic sk-1", { ["x-agent-ui"] = "1", origin = "https://evil.example" }).status == 403)
    assert(connecting(client, "anthropic sk-1", { origin = ORIGIN }).status == 403)
    assert(connecting(client, "path /bin").headers["hx-retarget"] == "#notice")
    local long = connecting(client, "anthropic " .. string.rep("k", 70000))
    assert(long.headers["hx-retarget"] == "#notice" and long.body:find("one word", 1, true) ~= nil, long.body)
    assert(next(store) == nil and calls == 0)
  end)
end

local function test_the_tailnet_login_is_signed_in_with_no_token()
  local public = "https://cosmic.example.ts.net"
  local fx = fixture(nil, public, nil, "me@example.com")
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    client.scheme = "https"
    local at, side = Net.unix(SOCKET), Net.unix("")
    local function from(who?: string, more?: {string: string}): {string: string}
      local all: mut {string: string} = { ["host"] = "cosmic.example.ts.net" }
      if who ~= nil then all["tailscale-user-login"] = who end
      for name, value in pairs(more or {}) do
        all[name] = value
      end
      return all
    end
    local function sessions(who?: string, listener?: Net.Address, more?: {string: string}): integer
      return client:get("/version", { peer = side, listener = listener or at, headers = from(who, more) }).status
    end
    assert(sessions("me@example.com") == 200)
    assert(sessions("someone@example.com") == 401)
    assert(sessions() == 401)
    -- Only at the socket: the same header over the loopback, or at another socket, is anyone's.
    assert(client:get("/version", { headers = from("me@example.com") }).status == 401)
    assert(sessions("me@example.com", Net.unix("/run/other.sock")) == 401)
    -- Through Funnel, or from this node's own address, the header names nobody.
    assert(sessions("me@example.com", nil, { ["tailscale-funnel-request"] = "?1" }) == 401)
    assert(sessions("me@example.com", nil, { ["x-forwarded-for"] = "100.64.0.1" }) == 401)
    local sent = from("me@example.com", { ["x-agent-ui"] = "1", ["origin"] = public })
    local res = client:post("/command", { peer = side, listener = at, json = { type = "prompt", text = "hi" }, headers = sent })
    assert(res.status == 204, res.body)
    local foreign = from("me@example.com", { ["x-agent-ui"] = "1", ["origin"] = "https://evil.example" })
    assert(client:post("/command", { peer = side, listener = at, json = { type = "prompt", text = "hi" }, headers = foreign }).status == 403)
  end)
end

local function test_a_server_with_no_login_takes_no_header()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    local res = get(client, "/version", { headers = { ["tailscale-user-login"] = "me@example.com" } })
    assert(res.status == 401, tostring(res.status))
  end)
end

--- A drain ends once the turn does, and gives up once its time runs out.
local function test_a_page_read_from_a_directory_shows_an_edit_and_says_so(tmp: string)
  for _, name in ipairs({ "index.html", "app.js", "app.css", "sw.js", "manifest.webmanifest", "icon.svg" }) do
    assert(Fs.write(tmp .. "/" .. name, "one " .. name))
  end
  local fx = fixture(nil, nil, nil, nil, nil, Assets.directory(tmp))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/app.js").body == "one app.js")
    local before = get(client, "/version").body
    assert(#before == 64 and get(client, "/version").body == before)
    assert(Fs.write(tmp .. "/app.js", "two"))
    assert(get(client, "/app.js").body == "two")
    assert(get(client, "/version").body ~= before)
  end)
end

local function test_a_page_of_no_directory_has_no_version()
  local files: mut {string: string} = {}
  for _, name in ipairs({ "index.html", "app.js", "app.css", "sw.js", "manifest.webmanifest", "icon.svg" }) do
    files[name] = name
  end
  local fx = fixture(nil, nil, nil, nil, nil, Assets.memory(files))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/version").body == "")
    assert(get(client, "/").body == "index.html")
  end)
end

local function test_a_drain_waits_for_the_turn_and_no_longer_than_its_limit()
  assert(Serve.drain(function(): boolean return false end, 0) == true)
  local left = 2
  local function still(): boolean
    left = left - 1
    return left >= 0
  end
  assert(Serve.drain(still, Serve.DRAIN_NS) == true)
  assert(left < 0, tostring(left))
  assert(Serve.drain(function(): boolean return true end, 0) == false)
end

--- What htmx posts from the page: a form, with the page's header and Origin.
local function ui_post(client: Web.TestClient, path: string, form: {string: string}, given?: {string: string}): Web.TestResponse
  return client:post(path, { form = form, headers = headers(given or { ["x-agent-ui"] = "1", origin = ORIGIN }) })
end

--- Reads `/ui/events` until `count` events of the page's own have come.
local function ui_wrote(body: Stream.Reader, count: integer): string
  local text = ""
  local function seen(): integer
    local n = 0
    for _ in text:gmatch("\n\n") do
      n = n + 1
    end
    return n
  end
  while seen() < count do
    local chunk, why = body:read()
    assert(chunk is string, tostring(why))
    text = text .. chunk
  end
  return text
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
    assert(first:find('<span id="session" hx-swap-oob="true"><span class="sid">7</span></span>', 1, true) ~= nil, first)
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

local function test_the_palette_searches_on_the_server()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local all = get(client, "/ui/palette").body
    assert(all:find(">Sonnet<", 1, true) ~= nil and all:find("Settings", 1, true) ~= nil, all)
    assert(all:find("Stop the turn", 1, true) == nil and all:find("openai/gpt-5", 1, true) == nil, all)
    -- A session's first words are text; each opens at its own URL.
    assert(all:find("#2 &lt;b&gt;x&lt;/b&gt;", 1, true) ~= nil and all:find('hx-push-url="/s/4"', 1, true) ~= nil, all)
    -- "model " is the model picker: the short list, with a row for a key it lacks marked; a word
    -- searches OpenRouter's whole list.
    local picker = get(client, "/ui/palette", { query = { q = "model " } }).body
    assert(picker:find(">Opus<", 1, true) ~= nil and picker:find("openai/gpt-6-sol", 1, true) == nil, picker)
    assert(picker:find("add an OpenRouter key", 1, true) ~= nil and picker:find("openai/gpt-5", 1, true) == nil, picker)
    assert(picker:find('class="col"', 1, true) ~= nil and picker:find("Settings", 1, true) == nil, picker)
    local some = get(client, "/ui/palette", { query = { q = "model gpt" } }).body
    assert(some:find("openai/gpt-5", 1, true) ~= nil and some:find(">Sonnet<", 1, true) == nil, some)
    -- The letters a search found are bold: read the rows' text without that.
    local made = get(client, "/ui/palette", { query = { q = "model x/y" } }).body:gsub("</?b>", "")
    assert(made:find("Use model x/y", 1, true) ~= nil, made)
    assert(get(client, "/ui/palette", { query = { q = "zzzz" } }).body:find("nothing matches", 1, true) ~= nil)
  end)
end

local function test_the_line_lists_functions_then_their_values()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local fns = get(client, "/ui/line").body
    assert(fns:find('data-fill="/go "', 1, true) ~= nil and fns:find("/sessions", 1, true) ~= nil, fns)
    local go = get(client, "/ui/line", { query = { text = "go " } }).body
    assert(go:find('hx-push-url="/s/4"', 1, true) ~= nil and go:find("Effort", 1, true) == nil, go)
    local model = get(client, "/ui/line", { query = { text = "model " } }).body
    assert(model:find(">Opus<", 1, true) ~= nil and model:find("Settings", 1, true) == nil, model)
    -- /sessions and /connect print into the log: a row of yours, then their rows.
    local listed = get(client, "/ui/fn/sessions").body
    assert(listed:find('class="msg fn runs by-user"', 1, true) ~= nil and listed:find('href="/s/4"', 1, true) ~= nil, listed)
    local set = ui_post(client, "/ui/do", { cmd = "connect", arg = "" }).body
    assert(set:find('class="connections"', 1, true) ~= nil and set:find('class="msg fn runs by-user"', 1, true) ~= nil, set)
    -- Functions in a row: the one before folds into a shut "Ran 1 action" row in its place; the newest shows open.
    assert(set:find('id="fg-2" hx-swap-oob="outerHTML:#fn-1"', 1, true) ~= nil and set:find(">Ran 1 action<", 1, true) ~= nil, set)
    assert(set:find('id="fn-2" open', 1, true) ~= nil, set)
    -- The calls ran since the last prompt open the next one.
    assert(ui_post(client, "/ui/do", { cmd = "effort", arg = "high" }).status == 204)
    assert(ui_post(client, "/ui/send", { text = "hi" }).status == 204)
    local said = fx.sent[#fx.sent]!
    assert(said:find("[you ran /sessions]\\n[you ran /connect]\\n[you ran /effort high]\\nhi", 1, true) ~= nil, said)
    -- A line that names no function has no rows: the page sends it as a prompt.
    assert(get(client, "/ui/line", { query = { text = "etc/hosts is gone" } }).body == "")
  end)
end

local function test_the_server_paints_the_theme_of_its_cookie_and_the_picker_runs_a_model()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/").body:find('data-theme="github-dark-colorblind"', 1, true) ~= nil)
    local light = get(client, "/", { headers = { cookie = "agent_theme=github-light-colorblind" } }).body
    assert(light:find('data-theme="github-light-colorblind"', 1, true) ~= nil, light)
    local picked = get(client, "/ui/palette", { query = { q = "haiku" } }).body
    local row = picked:find(">Haiku<", 1, true)
    assert(row ~= nil and picked:find("&quot;arg&quot;:&quot;haiku&quot;", 1, true) ~= nil, picked)
  end)
end

--- The page is painted with the reader's choices: language, times, clock and less motion (which sends replies whole).
local function test_the_server_paints_the_readers_prefs()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local plain = get(client, "/").body
    assert(plain:find('<html lang="en" ', 1, true) ~= nil and plain:find('data-reveal="words" data-times="off" data-clock="" data-motion=""', 1, true) ~= nil, plain)
    local mine = get(client, "/", { headers = { cookie = "agent_times=on; agent_clock=24; agent_motion=reduce; agent_tz=America/Los_Angeles",
      ["accept-language"] = "en-GB,en;q=0.8" } }).body
    assert(mine:find('<html lang="en-GB" ', 1, true) ~= nil, mine)
    assert(mine:find('data-reveal="off" data-times="on" data-clock="24" data-motion="reduce"', 1, true) ~= nil, mine)
    local odd = get(client, "/", { headers = { cookie = "agent_clock=13", ["accept-language"] = '"><script>' } }).body
    assert(odd:find('<html lang="en" ', 1, true) ~= nil and odd:find('data-clock=""', 1, true) ~= nil, odd)
    local res = ui_post(client, "/ui/do", { cmd = "clock", arg = "12" })
    assert((res.headers["set-cookie"] or ""):find("agent_clock=12", 1, true) ~= nil, tostring(res.headers["set-cookie"]))
    assert((res.headers["hx-trigger"] or ""):find('"clock":"12"', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "clock", arg = "13" }).headers["hx-retarget"] == "#notice")
  end)
end

local function test_a_missing_session_still_gets_the_whole_page_and_a_way_back()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/s/5")
    -- A 404, but the page's chrome: the line, the keys' script and the root's events.
    assert(res.status == 404, tostring(res.status))
    assert((res.headers["content-type"] or ""):find("text/html", 1, true) ~= nil)
    for _, want in ipairs({ "<!doctype html>", 'id="text"', "app.js", 'sse-connect="/ui/events"', "No session", "is not here",
        'hx-get="/ui/past/0"', 'hx-push-url="/"', "Ctrl+1", 'href="/s/4"' }) do
      assert(res.body:find(want, 1, true) ~= nil, want .. "\n" .. res.body)
    end
    assert(res.body:find("<!--past-->", 1, true) == nil, res.body)
    -- htmx asks for the part alone.
    local part = get(client, "/s/x", { headers = { ["hx-request"] = "true" } })
    assert(part.body:find("<!doctype", 1, true) == nil and part.body:find("is not here", 1, true) ~= nil, part.body)
  end)
end

--- /restart is the person's own ask, so it runs at once: serve's supervisor starts it again once the turns end.
local function test_restart_asks_the_supervisor_and_says_so_where_none_would()
  local asked = 0
  local onto = ""
  local fx = fixture(nil, nil, nil, nil, nil, nil, nil, function(tool?: string): string?, string
    asked = asked + 1
    onto = tool or ""
    return "the server restarts once the turns end", ""
  end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local done = ui_post(client, "/ui/do", { cmd = "restart" })
    assert(asked == 1 and onto == "" and done.body:find("restarts once the turns end", 1, true) ~= nil, done.body)
    assert(ui_post(client, "/ui/do", { cmd = "restart", arg = "/work/new/cosmic" }).status == 200 and onto == "/work/new/cosmic")
    local relative = ui_post(client, "/ui/do", { cmd = "restart", arg = "o/bin/cosmic" })
    assert(relative.headers["hx-retarget"] == "#notice" and asked == 2, relative.body)
  end)
  local none = fixture()
  Web.with_client(none.built.app, function(client: Web.TestClient)
    signed_in(client)
    local refused = ui_post(client, "/ui/do", { cmd = "restart" })
    assert(refused.headers["hx-retarget"] == "#notice" and refused.body:find("--restart-file", 1, true) ~= nil, refused.body)
  end)
end

local function test_a_kept_session_has_its_own_url()
  local fx = fixture()
  fx.built.feed('{"type":"session","id":9}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local whole = get(client, "/s/4")
    assert(whole.status == 200 and whole.body:find("<!doctype html>", 1, true) ~= nil, whole.body)
    assert(whole.body:find('id="pastbar"', 1, true) ~= nil and whole.body:find("<!--past-->", 1, true) == nil)
    -- Its tool's result is in the call's box.
    assert(whole.body:find('<div class="tool ok" id="t-t1">', 1, true) ~= nil, whole.body)
    local part = get(client, "/s/4", { headers = { ["hx-request"] = "true" } })
    assert(part.body:find("<!doctype", 1, true) == nil and part.body:find('id="pastbar"', 1, true) ~= nil, part.body)
    assert(get(client, "/s/5").status == 404 and get(client, "/s/x").status == 404)
    -- The live session's URL is the page itself.
    local live = get(client, "/s/9")
    assert(live.status == 303 or live.status == 302, tostring(live.status))
    assert(get(client, "/ui/past/0").body == "")
  end)
end

local function test_connect_saves_a_key_and_tells_no_one_it()
  local store: mut {string: string} = {}
  local calls = 0
  local fx = fixture(keeping(store), nil, function() calls = calls + 1 end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local saved = connecting(client, "anthropic sk-ant-1")
    assert(saved.body:find("connected (a key is saved). New sessions use it.", 1, true) ~= nil and saved.body:find("The Anthropic key", 1, true) == nil, saved.body)
    assert(store["ANTHROPIC_API_KEY"] == "sk-ant-1" and calls == 1)
    assert(saved.body:find("sk-ant-1", 1, true) == nil, saved.body)
    local token = connecting(client, "GitHub ghp_abc")
    assert(store["GITHUB_TOKEN"] == "ghp_abc" and token.body:find("ghp_abc", 1, true) == nil, token.body)
    -- The next prompt says a key was saved, and never which.
    assert(ui_post(client, "/ui/send", { text = "hi" }).status == 204)
    local said = fx.sent[#fx.sent]!
    assert(said:find("/connect anthropic (a key was saved)", 1, true) ~= nil and said:find("sk-ant-1", 1, true) == nil, said)
    assert(said:find("ghp_abc", 1, true) == nil, said)
    local forgot = connecting(client, "anthropic off")
    assert(forgot.body:find("not connected", 1, true) ~= nil and store["ANTHROPIC_API_KEY"] == nil and calls == 3)
    -- /context shows and sets the target.
    local target = ui_post(client, "/ui/do", { cmd = "context", arg = "300,000" })
    assert(target.body:find("now 300000 tokens", 1, true) ~= nil and store["CONTEXT_TARGET"] == "300000", target.body)
    assert(ui_post(client, "/ui/do", { cmd = "context", arg = "lots" }).headers["hx-retarget"] == "#notice")
    -- /model --default and /effort --default keep the defaults of new sessions, checked as a config is.
    local model = ui_post(client, "/ui/do", { cmd = "model", arg = "--default haiku" })
    assert(model.body:find("start with model haiku", 1, true) ~= nil and store["AGENT_MODEL"] == "haiku", model.body)
    local effort = ui_post(client, "/ui/do", { cmd = "effort", arg = "--default high" })
    assert(effort.body:find("start with effort high", 1, true) ~= nil and store["AGENT_EFFORT"] == "high", effort.body)
    assert(ui_post(client, "/ui/do", { cmd = "effort", arg = "--default loud" }).headers["hx-retarget"] == "#notice")
    assert(ui_post(client, "/ui/do", { cmd = "model", arg = "--default a b<" }).headers["hx-retarget"] == "#notice")
    assert(store["AGENT_EFFORT"] == "high")
    local shown = ui_post(client, "/ui/do", { cmd = "effort", arg = "--default" })
    assert(shown.body:find("default effort is high", 1, true) ~= nil, shown.body)
    assert(ui_post(client, "/ui/do", { cmd = "model", arg = "--default reset" }).status == 200 and store["AGENT_MODEL"] == nil)
    local prefix = ui_post(client, "/ui/do", { cmd = "branch-prefix", arg = "cosmic-agent/" })
    assert(prefix.body:find("cosmic-agent/", 1, true) ~= nil and
        store["COSMIC_AGENT_BRANCH_PREFIX"] == "cosmic-agent/", prefix.body)
    assert(ui_post(client, "/ui/do", { cmd = "branch-prefix", arg = "agent//" }).headers["hx-retarget"] == "#notice")
  end)
end

--- A child session the page starts has a lane of its own: its page, its events and its commands name it, and the
--- palette lists the live tree.
local function test_a_child_session_has_its_own_live_page_events_and_commands()
  local child_sent: mut {string} = {}
  local closed = 0
  local asked: mut {string} = {}
  local built: Serve.Built? = nil
  local feed: Serve.Feed? = nil
  local root_sent: mut {string} = {}
  built = Serve.build{
    token = TOKEN,
    port = 8765,
    library = LIBRARY,
    send = function(line: string): boolean, string
      root_sent[#root_sent + 1] = line
      return true, ""
    end,
    spawn = function(task: string, parent: integer, with?: Config.Settings): integer?, string
      local said = task .. "@" .. tostring(parent) .. (if with ~= nil and with.role ~= nil then " as " .. with.role! else "" end)
      asked[#asked + 1] = said
      local lane = assert(built).lane(function(line: string): boolean, string
        child_sent[#child_sent + 1] = line
        return true, ""
      end, parent, task, function() closed = closed + 1 end)
      lane.feed('{"type":"session","id":8,"model":"m"}')
      feed = lane
      return lane.session(), ""
    end,
  }
  local fx = assert(built)
  fx.feed('{"type":"session","id":7,"model":"m"}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local offered = get(client, "/ui/palette", { query = { q = "fix the bug" } }).body:gsub("</?b>", "")
    assert(offered:find("New session: fix the bug", 1, true) ~= nil, offered)
    local made = ui_post(client, "/ui/do", { cmd = "child", arg = " fix the bug " }, { ["x-agent-ui"] = "1", origin = ORIGIN,
      ["hx-request"] = "true" })
    assert(made.headers["hx-redirect"] == "/s/8", made.body)
    assert(asked[1] == "fix the bug@7", tostring(asked[1]))
    local lane = assert(feed)
    lane.feed('{"type":"message","message":{"role":"user","content":"child words"}}')
    -- Its page names it in its events and its commands.
    local page = get(client, "/s/8").body
    assert(page:find('sse-connect="/ui/events?s=8"', 1, true) ~= nil, page)
    assert(page:find('"x-agent-session": "8"', 1, true) ~= nil, page)
    local res = get(client, "/ui/events", { query = { s = "8" }, stream = true })
    local body = assert(res.stream)
    local first = ui_wrote(body, 3)
    assert(first:find("child words", 1, true) ~= nil and first:find('<span class="sid">8</span>', 1, true) ~= nil, first)
    assert(first:find('under ', 1, true) == nil, first)
    assert(body:close())
    assert(get(client, "/ui/events", { query = { s = "99" } }).status == 404)
    assert(ui_post(client, "/ui/send", { text = "go on" }, { ["x-agent-ui"] = "1", origin = ORIGIN,
      ["x-agent-session"] = "8" }).status == 204)
    assert(child_sent[1] == '{"text":"go on","type":"steer"}' and #root_sent == 0, tostring(child_sent[1]))
    assert(ui_post(client, "/ui/send", { text = "root" }).status == 204 and #root_sent == 1)
    -- The palette shows the meta session and its siblings, and the meta session's own URL is the page itself.
    local tree = get(client, "/ui/palette").body
    assert(tree:find("Meta #7", 1, true) ~= nil and tree:find("#8 fix the bug", 1, true) ~= nil, tree)
    assert(tree:find('hx-get="/ui/go/8"', 1, true) ~= nil, tree)
    local go = get(client, "/ui/go/7", { headers = { ["hx-request"] = "true" } })
    assert(go.headers["hx-redirect"] == "/", tostring(go.status))
    -- A session at work can be stopped from any page; an idle one is put to sleep from its own.
    local stops = get(client, "/ui/palette").body
    assert(stops:find("Stop every other session", 1, true) ~= nil, stops)
    assert(ui_post(client, "/ui/do", { cmd = "stop-children" }).status == 204)
    assert(child_sent[#child_sent] == '{"type":"abort"}', tostring(child_sent[#child_sent]))
    lane.feed('{"type":"end","ok":false,"error":"stopped"}')
    local mine: {string: string} = { ["x-agent-ui"] = "1", origin = ORIGIN, ["x-agent-session"] = "8", ["hx-request"] = "true" }
    assert(get(client, "/ui/palette", { headers = mine }).body:find("Put this session to sleep", 1, true) ~= nil)
    assert(get(client, "/ui/palette").body:find("Put this session to sleep", 1, true) == nil)
    local slept = ui_post(client, "/ui/do", { cmd = "sleep" }, mine)
    assert(slept.headers["hx-redirect"] == "/" and closed == 1, slept.body)
    lane.finish("done")
    assert(get(client, "/ui/events", { query = { s = "8" } }).status == 404)
    -- /tutorial starts a session of role tutorial, begun by "[begin]", and goes to it.
    local tut = ui_post(client, "/ui/do", { cmd = "tutorial" }, { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" })
    assert(tut.headers["hx-redirect"] == "/s/8", tut.body)
    assert(asked[#asked] == "[begin]@7 as tutorial", asked[#asked])
  end)
end

--- A session that is kept, not archived and not live is asleep, whatever its parent: the palette shows it, and its
--- page starts it again.
local function test_an_asleep_session_shows_and_its_page_wakes_it()
  local woken: mut {string} = {}
  local built: Serve.Built? = nil
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return { { id = 12, started = "2026-11-28 18:00:00", model = "m", messages = 3, first = "old task", cost = 0, context = 0 } }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
  }
  built = Serve.build{
    token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end,
    wake = function(id: integer, parent: integer): boolean, string
      local said = tostring(id) .. "@" .. tostring(parent)
      woken[#woken + 1] = said
      local lane = assert(built).lane(function(_line: string): boolean, string return true, "" end, parent, "")
      lane.feed('{"type":"session","id":12}')
      return true, ""
    end,
  }
  local fx = assert(built)
  fx.feed('{"type":"session","id":7}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local palette = get(client, "/ui/palette").body
    assert(palette:find("#12 old task", 1, true) ~= nil and palette:find("asleep", 1, true) ~= nil, palette)
    -- A page left open over a restart goes on: its command wakes its session first.
    local done = ui_post(client, "/ui/do", { cmd = "model", arg = "haiku" }, { ["x-agent-ui"] = "1", origin = ORIGIN,
      ["x-agent-session"] = "12" })
    assert(done.status == 204 and woken[1] == "12@7", done.body)
    local page = get(client, "/s/12").body
    assert(#woken == 1 and page:find('sse-connect="/ui/events?s=12"', 1, true) ~= nil, page)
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
    assert(shown:find('<div id="log" hx-swap-oob="innerHTML"><div class="note">Context cleared.', 1, true) ~= nil, shown)
    assert(shown:find('href="/s/12"', 1, true) ~= nil or shown:find("#12", 1, true) ~= nil, shown)
    assert(body:close())
    fx.feed('{"type":"message","message":{"role":"user","content":"go"}}')
    local busy = ui_post(client, "/ui/do", { cmd = "clear" }, { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" })
    assert(busy.headers["hx-retarget"] == "#notice", busy.body)
  end)
end

--- Ctrl+1 goes to the meta session; Ctrl+2 on to the other sessions not archived, lowest number first, live or asleep; a slot
--- with no session is a 204, so the page stays.
local function test_a_slot_goes_to_the_meta_session_then_the_lowest_numbered()
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 15, started = "s", model = "m", messages = 1, first = "late", cost = 0, context = 0 },
        { id = 9, started = "s", model = "m", messages = 1, first = "hidden", cost = 0, context = 0, archived = true },
        { id = 7, started = "s", model = "m", messages = 1, first = "meta", cost = 0, context = 0 },
        { id = 3, started = "s", model = "m", messages = 1, first = "early", cost = 0, context = 0 },
      }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
  }
  local fx = Serve.build{ token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end }
  fx.feed('{"type":"session","id":7}')
  local lane = fx.lane(function(_line: string): boolean, string return true, "" end, 0, "")
  lane.feed('{"type":"session","id":11}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local function slot(n: integer): string
      local res = get(client, "/slot/" .. tostring(n))
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(slot(1) == "/" and slot(2) == "/s/3" and slot(3) == "/s/11" and slot(4) == "/s/15", slot(2) .. slot(3))
    assert(slot(5) == "stay" and slot(0) == "stay")
    -- The slot of the page the keys were pressed on stays.
    local function from(n: integer, at: string): string
      local res = get(client, "/slot/" .. tostring(n) .. "?at=" .. at)
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(from(1, "/") == "stay" and from(1, "/s/7") == "stay" and from(2, "/s/3") == "stay", from(1, "/"))
    assert(from(1, "/s/3") == "/" and from(2, "/") == "/s/3" and from(3, "/s/3") == "/s/11")
  end)
end

--- A project scopes the page: Ctrl+1 is its meta session and Ctrl+2 on its other sessions, /sessions and the picker
--- list its sessions alone, /p/<id> and /project go to a project's meta session, and /project makes one where none
--- is named so.
local function test_a_project_scopes_the_slots_the_lists_and_the_picker()
  local made: mut {string} = {}
  local founded: mut {integer} = {}
  local spawned: mut {string} = {}
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 25, started = "s", model = "m", messages = 1, first = "old web", cost = 0, context = 0, project = 2, archived = true },
        { id = 23, started = "s", model = "m", messages = 1, first = "web late", cost = 0, context = 0, project = 2 },
        { id = 21, started = "s", model = "m", messages = 1, first = "web early", cost = 0, context = 0, project = 2 },
        { id = 20, started = "s", model = "m", messages = 1, first = "web meta", cost = 0, context = 0, project = 2, meta = true },
        { id = 7, started = "s", model = "m", messages = 1, first = "meta", cost = 0, context = 0, project = 1, meta = true },
        { id = 3, started = "s", model = "m", messages = 1, first = "home early", cost = 0, context = 0, project = 1 },
      }, ""
    end,
    projects = function(): {Sessions.Project}?, string
      return { { id = 1, name = "home", key = "home", started = 0, archived = false, sessions = 2 },
        { id = 2, name = "web", key = "web", started = 0, archived = false, sessions = 3 } }, ""
    end,
    new_project = function(name: string): integer?, string
      made[#made + 1] = name
      return 3, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
  }
  local fx = Serve.build{ token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end,
    spawn = function(task: string, parent: integer, _with?: Config.Settings): integer?, string
      local said = task .. "@" .. tostring(parent)
      spawned[#spawned + 1] = said
      return 40, ""
    end,
    found = function(project: integer): integer?, string
      founded[#founded + 1] = project
      return 30, ""
    end }
  fx.feed('{"type":"session","id":7}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local function from(n: integer, at: string): string
      local res = get(client, "/slot/" .. tostring(n) .. "?at=" .. at)
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(from(1, "/s/21") == "/s/20" and from(2, "/s/23") == "/s/21" and from(3, "/s/21") == "/s/23", from(1, "/s/21"))
    assert(from(4, "/s/21") == "stay" and from(1, "/s/20") == "stay" and from(2, "/s/21") == "stay")
    assert(from(2, "/") == "/s/3" and from(3, "/") == "stay" and from(1, "/s/3") == "/")
    -- The keys that step through the project's sessions go in Ctrl+1..9's order, wrapping round.
    local function step(way: string, at: string): string
      local res = get(client, "/step/" .. way .. "?at=" .. at)
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(step("after", "/s/20") == "/s/21" and step("after", "/s/21") == "/s/23" and step("after", "/s/23") == "/s/20")
    assert(step("before", "/s/20") == "/s/23" and step("before", "/s/21") == "/s/20" and step("after", "/") == "/s/3")
    assert(step("before", "/s/3") == "/" and step("sideways", "/") == "404")
    -- A project's page is its meta session's.
    assert(get(client, "/p/2").headers["location"] == "/s/20")
    assert(get(client, "/p/web").headers["location"] == "/s/20")
    assert(get(client, "/p/1").headers["location"] == "/")
    assert(get(client, "/p/nope").status == 404 and #made == 0)
    local page: {string: string} = { ["x-agent-ui"] = "1", ["origin"] = ORIGIN, ["hx-request"] = "true",
      ["hx-current-url"] = "http://127.0.0.1:8765/s/21" }
    local went = ui_post(client, "/ui/do", { cmd = "project", arg = "WEB" }, page)
    assert(went.headers["hx-redirect"] == "/s/20" and #made == 0, went.body)
    local fresh = ui_post(client, "/ui/do", { cmd = "project", arg = " docs " }, page)
    assert(fresh.headers["hx-redirect"] == "/s/30" and made[1] == "docs" and founded[1] == 3, fresh.body)
    -- A new session of the page's project is a sibling of its meta session.
    local child = ui_post(client, "/ui/do", { cmd = "child", arg = "fix it" }, page)
    assert(child.headers["hx-redirect"] == "/s/40" and spawned[1] == "fix it@20", tostring(spawned[1]))
    -- The lists and the picker are of the page's project.
    local on21 = { headers = { ["hx-request"] = "true", ["hx-current-url"] = "http://127.0.0.1:8765/s/21" } }
    local listed = get(client, "/ui/fn/sessions", on21).body
    assert(listed:find('href="/s/23"', 1, true) ~= nil and listed:find('href="/s/3"', 1, true) == nil, listed)
    assert(listed:find("/projects for the others", 1, true) ~= nil, listed)
    -- The page's own project's: the earlier list is folded in ahead of it.
    local whole = get(client, "/ui/fn/sessions").body
    local home = whole:sub(whole:find('id="fn-2"', 1, true) or 1)
    assert(home:find('href="/s/3"', 1, true) ~= nil and home:find('href="/s/23"', 1, true) == nil, home)
    local projects = get(client, "/ui/fn/projects", on21).body
    assert(projects:find('href="/p/2"', 1, true) ~= nil and projects:find("here", 1, true) ~= nil, projects)
    local picked = get(client, "/ui/palette", on21).body:gsub("</?b>", "")
    assert(picked:find("web late", 1, true) ~= nil and picked:find("home early", 1, true) == nil, picked)
    assert(picked:find("/p/1", 1, true) ~= nil and picked:find("/p/2", 1, true) == nil, picked)
    local line = get(client, "/ui/line", { query = { text = "project do" }, headers = on21.headers }).body
    assert(line:find("New project: do", 1, true) ~= nil, line)
  end)
end

--- A `#123` that names a session links to its page; one in code, a tag, an entity or a word, or naming no
--- session, stays text.
local function test_a_session_reference_links_to_its_page()
  local function known(id: integer): boolean return id == 7 or id == 9 end
  local html = '<p>see #9, root #7 and #8; a#9 &#9; <code>#9</code></p><a href="/x">#9</a><div id="#9">x</div>'
  local got = Serve.link_sessions(html, known, 7)
  assert(got == '<p>see <a class="sref" href="/s/9" title="session #9">#9</a>, root <a class="sref" href="/" title="session #7">#7</a> ' ..
      'and #8; a#9 &#9; <code>#9</code></p><a href="/x">#9</a><div id="#9">x</div>', got)
  assert(Serve.link_sessions("no refs", known, 7) == "no refs")
  assert(Serve.link_sessions("[child #9 · x] done", known, 7) == '[child <a class="sref" href="/s/9" title="session #9">#9</a> · x] done')
  -- A session's one name is its ref ("web/2"): the chip shows it, for a ref, an older message's id, or a link to an id.
  local refs: Serve.Refs = {
    ref = function(id: integer): string?
      return if id == 9 then "web/2" elseif id == 7 then "home/1" else nil end
    end,
    find = function(given: string): integer?
      return if given == "web/2" then 9 elseif given == "home/1" then 7 else nil end
    end,
    project = function(id: integer): string? return if id == 3 then "web <ui>" else nil end end,
  }
  local chip = '<a class="sref" href="/s/9" title="session web/2">web/2</a>'
  local named = Serve.link_sessions('<p>web/2, home/1. #9 and <a href="9">#2</a>; web/5 src/web/2 web/2/x <code>web/2</code></p>', known, 7, refs)
  assert(named == '<p>' .. chip .. ', <a class="sref" href="/" title="session home/1">home/1</a>. ' .. chip ..
      ' and <a class="sref" href="/s/9" title="session web/2">#2</a>; web/5 src/web/2 web/2/x <code>web/2</code></p>', named)
  -- A proposal and a project are chips of their own kinds; a proposal's number is never a session's.
  local chips = Serve.link_sessions("[proposal #9] approved: made project 3, its meta session web/2; project 4", known, 7, refs)
  assert(chips == '[<a class="pref" href="#proposal-9">proposal #9</a>] approved: made <a class="pjref" href="/p/3" ' ..
      'title="project 3">web &lt;ui&gt;</a>, its meta session ' .. chip .. '; project 4', chips)
end

--- A kept session can be continued (it starts live, at its own page) and archived (search shows it only when
--- asked); an archived one is continued too, and comes back.
local function test_a_kept_session_is_continued_and_archived()
  local archived: mut {integer: boolean} = { [12] = true }
  local woken: mut {string} = {}
  local built: Serve.Built? = nil
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 7, started = "2026-11-28 18:00:00", model = "m", messages = 1, first = "root", cost = 0, context = 0 },
        { id = 4, started = "2026-11-27 18:00:00", model = "m", messages = 3, first = "old work", cost = 0, context = 0,
          archived = archived[4] == true },
        { id = 12, started = "2026-11-26 18:00:00", model = "m", messages = 3, first = "put away", cost = 0, context = 0,
          archived = archived[12] == true },
      }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
    archive = function(id: integer, on: boolean): boolean, string
      archived[id] = on
      return true, ""
    end,
  }
  built = Serve.build{
    token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end,
    wake = function(id: integer, parent: integer): boolean, string
      local said = tostring(id) .. "@" .. tostring(parent)
      woken[#woken + 1] = said
      local lane = assert(built).lane(function(_line: string): boolean, string return true, "" end, parent, "")
      lane.feed('{"type":"session","id":' .. tostring(id) .. '}')
      return true, ""
    end,
  }
  local fx = assert(built)
  fx.feed('{"type":"session","id":7}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local on4 = get(client, "/ui/palette", { headers = { ["hx-current-url"] = "http://127.0.0.1:8765/s/4" } }).body
    assert(on4:find("Continue session #4", 1, true) ~= nil and on4:find("Archive session #4", 1, true) ~= nil, on4)
    local all = get(client, "/ui/palette").body
    assert(all:find("put away", 1, true) == nil and all:find("old work", 1, true) ~= nil, all)
    assert(all:find("Continue session", 1, true) == nil, all)
    local asked = get(client, "/ui/palette", { query = { q = "archived" } }).body
    assert(asked:find("#12 put away (", 1, true) ~= nil, asked)
    local page: {string: string} = { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" }
    local went = ui_post(client, "/ui/do", { cmd = "continue", arg = "4" }, page)
    assert(went.headers["hx-redirect"] == "/s/4" and woken[1] == "4@0", went.body)
    local put = ui_post(client, "/ui/do", { cmd = "archive", arg = "4" }, page)
    assert(put.headers["hx-redirect"] == "/" and archived[4] == true, put.body)
    local back = ui_post(client, "/ui/do", { cmd = "continue", arg = "12" }, page)
    assert(back.headers["hx-redirect"] == "/s/12" and archived[12] == false and woken[2] == "12@0", back.body)
    assert(ui_post(client, "/ui/do", { cmd = "archive", arg = "7" }, page).headers["hx-retarget"] == "#notice")
  end)
end

--- A fork from a prompt holds what came before it: a prompt of this run is counted back from the last the run
--- showed (a tool's result is no prompt), one of a kept session's view is its place there; the fork is a child of
--- the root, named for what it came from, and the page goes to it.
local function test_a_fork_from_a_prompt_holds_what_came_before_it()
  local forked: mut {string} = {}
  local woken: mut {string} = {}
  local names: mut {integer: string} = {}
  local result: Json.Value = { role = "user", content = { { type = "tool_result", tool_use_id = "t", content = "out" } } }
  local library: Serve.Library = {
    list = LIBRARY.list, settings = LIBRARY.settings, set = LIBRARY.set,
    load = function(id: integer): Sessions.Loaded?, string
      if id ~= 7 then return nil, "no session " .. tostring(id) end
      -- An earlier run's prompt, then this run's two: the second with a tool call between.
      return { model = "kept", restarts = 0, ended = true, messages = {
        { role = "user", content = "old" }, { role = "assistant", content = "a" },
        { role = "user", content = "one" }, { role = "assistant", content = "b" }, result, { role = "assistant", content = "c" },
        { role = "user", content = "two" }, { role = "assistant", content = "d" } } }, ""
    end,
    fork = function(id: integer, keep: integer, model: string, parent: integer): integer?, string
      local said = tostring(id) .. ":" .. tostring(keep) .. ":" .. model .. "@" .. tostring(parent)
      forked[#forked + 1] = said
      return 20 + #forked, ""
    end,
    rename = function(id: integer, name: string): boolean, string
      names[id] = name
      return true, ""
    end,
  }
  local built: Serve.Built? = nil
  built = Serve.build{
    token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end,
    wake = function(id: integer, parent: integer): boolean, string
      local said = tostring(id) .. "@" .. tostring(parent)
      woken[#woken + 1] = said
      local lane = assert(built).lane(function(_line: string): boolean, string return true, "" end, parent, "")
      lane.feed('{"type":"session","id":' .. tostring(id) .. '}')
      return true, ""
    end,
  }
  local fx = assert(built)
  fx.feed('{"type":"session","id":7,"model":"m"}')
  fx.feed('{"type":"message","message":{"role":"user","content":"one"}}')
  fx.feed('{"type":"message","message":{"role":"user","content":"two"}}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local page: {string: string} = { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" }
    local went = ui_post(client, "/ui/do", { cmd = "fork", arg = "turn 2" }, page)
    assert(went.headers["hx-redirect"] == "/s/21" and forked[1] == "7:6:m@0" and woken[1] == "21@0", went.body)
    assert(names[21] == "fork of #7")
    local first = ui_post(client, "/ui/do", { cmd = "fork", arg = "turn 1" }, page)
    assert(first.headers["hx-redirect"] == "/s/22" and forked[2] == "7:2:m@0", forked[2])
    local kept = ui_post(client, "/ui/do", { cmd = "fork", arg = "7 seq 1" }, page)
    assert(kept.headers["hx-redirect"] == "/s/23" and forked[3] == "7:0:m@0", forked[3])
    for _, bad in ipairs({ "turn 3", "7 seq 9", "8 seq 1", "nonsense" }) do
      assert(ui_post(client, "/ui/do", { cmd = "fork", arg = bad }, page).headers["hx-retarget"] == "#notice", bad)
    end
    assert(#forked == 3)
  end)
end

--- A session's name shows in its header and the palette: one it had (a child that starts again), one it gives
--- itself (a `name` event), and one the page gives it (cmd-k "rename ...").
local function test_a_session_is_named_by_itself_and_by_the_page()
  local names: mut {integer: string} = { [8] = "counter" }
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 7, started = "2026-11-28 18:00:00", model = "m", messages = 1, first = "root", cost = 0, context = 0,
          name = names[7] },
        { id = 8, started = "2026-11-28 18:00:00", model = "m", messages = 1, first = "count", cost = 0, context = 0,
          parent = 7, name = names[8] },
      }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
    rename = function(id: integer, name: string): boolean, string
      names[id] = name
      return true, ""
    end,
  }
  local fx = Serve.build{ token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end }
  fx.feed('{"type":"session","id":7}')
  local lane = fx.lane(function(_line: string): boolean, string return true, "" end, 7, "count")
  lane.feed('{"type":"session","id":8}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/ui/events", { query = { s = "8" }, stream = true })
    local body = assert(res.stream)
    local had = ui_wrote(body, 2)
    assert(had:find('<span class="sid">8</span> counter</span>', 1, true) ~= nil, had)
    assert(body:close())
    lane.feed('{"type":"name","id":8,"name":"lines <b>"}')
    local tree = get(client, "/ui/palette").body:gsub("</?b>", "")
    assert(tree:find("#8 lines &lt;", 1, true) ~= nil, tree)
    local offered = get(client, "/ui/palette", { query = { q = "rename tidy up" } }).body:gsub("</?b>", "")
    assert(offered:find("Rename session #7 to tidy up", 1, true) ~= nil, offered)
    assert(ui_post(client, "/ui/do", { cmd = "rename", arg = "7 tidy up" }).status == 204 and names[7] == "tidy up")
    local root = get(client, "/ui/palette").body:gsub("</?b>", "")
    assert(root:find("Meta #7 tidy up", 1, true) ~= nil, root)
    local again = get(client, "/ui/events", { stream = true })
    local root_body = assert(again.stream)
    local shown = ui_wrote(root_body, 2)
    assert(shown:find('<span class="sid">7</span> tidy up', 1, true) ~= nil, shown)
    assert(root_body:close())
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

local function test_a_new_child_does_not_take_the_topic_of_a_live_one()
  local fx = Serve.build{ token = TOKEN, port = 8765, library = LIBRARY,
    send = function(_line: string): boolean, string return true, "" end }
  fx.feed('{"type":"session","id":7}')
  local function child(id: integer): Serve.Feed
    local lane = fx.lane(function(_line: string): boolean, string return true, "" end, 7, "")
    lane.feed('{"type":"session","id":' .. tostring(id) .. '}')
    return lane
  end
  local first, second = child(8), child(9)
  -- The first child ends and leaves the live ones; the next one must not share the second's events.
  first.finish("done")
  local third = child(10)
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/ui/events", { query = { s = "10" }, stream = true })
    local body = assert(res.stream)
    local _ = ui_wrote(body, 2)
    -- The second child's words go to its page alone: the next event of the third's page is its own.
    second.feed('{"type":"error","error":"from nine"}')
    third.feed('{"type":"error","error":"from ten"}')
    local next_one = ui_wrote(body, 1)
    assert(next_one:find("from ten", 1, true) ~= nil and next_one:find("from nine", 1, true) == nil, next_one)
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
    local sha = up.body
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

local function test_a_sessions_detail_is_a_fragment_or_a_whole_page()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local part = get(client, "/ui/info/4")
    assert(part.status == 200 and part.body:find("<h2>#4 hi</h2>", 1, true) ~= nil, part.body)
    assert(part.body:find("<!doctype html>", 1, true) == nil)
    local whole = get(client, "/info/4")
    assert(whole.body:find("<!doctype html>", 1, true) ~= nil and whole.body:find("<h2>#4 hi</h2>", 1, true) ~= nil)
    assert(get(client, "/info/99").status == 404)
    assert(get(client, "/ui/info/99").headers["hx-retarget"] == "#notice")
  end)
end

local function test_the_theme_command_sets_a_cookie_that_paints_the_next_page()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "theme", arg = "github-light-colorblind" })
    assert(res.status == 200 and (res.headers["set-cookie"] or ""):find("agent_theme=github-light-colorblind", 1, true) ~= nil,
      tostring(res.headers["set-cookie"]))
    assert((res.headers["hx-trigger"] or ""):find("theme", 1, true) ~= nil)
    assert(ui_post(client, "/ui/do", { cmd = "theme", arg = "neon" }).headers["hx-retarget"] == "#notice")
  end)
end

--- /reveal keeps its choice in a cookie the page reads (not HttpOnly), and tells the open page at once.
local function test_the_reveal_command_sets_a_cookie_the_page_reads()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "reveal", arg = "off" })
    local cookie = res.headers["set-cookie"] or ""
    assert(res.status == 200 and cookie:find("agent_reveal=off", 1, true) ~= nil and cookie:find("HttpOnly", 1, true) == nil, cookie)
    assert((res.headers["hx-trigger"] or ""):find('"mode":"off"', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "reveal", arg = "maybe" }).headers["hx-retarget"] == "#notice")
    assert(get(client, "/reveal.js").status == 200)
  end)
end

--- /times keeps its choice in a cookie the page reads, and tells the open page at once.
local function test_the_times_command_sets_a_cookie_the_page_reads()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "times", arg = "on" })
    local cookie = res.headers["set-cookie"] or ""
    assert(res.status == 200 and cookie:find("agent_times=on", 1, true) ~= nil and cookie:find("HttpOnly", 1, true) == nil, cookie)
    assert((res.headers["hx-trigger"] or ""):find('"on":true', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "times", arg = "maybe" }).headers["hx-retarget"] == "#notice")
    assert(get(client, "/times.js").status == 200)
  end)
end

local function test_a_child_page_from_an_index_that_lost_its_marks_is_an_error(tmp: string)
  assert(Fs.write(tmp .. "/index.html", "<body><main></main></body>"))
  local fx = fixture(nil, nil, nil, nil, nil, Assets.directory(tmp))
  fx.built.feed('{"type":"session","id":7}')
  local lane = fx.built.lane(function(_line: string): boolean, string return true, "" end, 7, "")
  lane.feed('{"type":"session","id":8}')
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    -- The root's page needs neither; a child's page would steer the root without them.
    assert(get(client, "/").status == 200)
    local res = get(client, "/s/8")
    assert(res.status == 500 and res.body:find("sse-connect", 1, true) ~= nil, tostring(res.status))
  end)
end

local function test_the_page_sends_its_events_and_the_server_times_its_requests_and_turns()
  local store = assert(Events.open(nil))
  local fx = fixture(nil, nil, nil, nil, nil, nil, store)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local batch = '{"page":"p1","events":[{"k":"click","n":"button#send"}]}'
    -- A beacon carries the cookie and the Origin, no header of the page's: that is enough, and a foreign Origin is not.
    assert(client:post("/events/batch", { body = batch, content_type = "text/plain", headers = headers({ origin = ORIGIN }) }).status == 204)
    assert(client:post("/events/batch", { body = batch, content_type = "text/plain",
      headers = headers({ origin = "https://elsewhere.example" }) }).status == 403)
    assert(client:post("/events/batch", { body = "[1]", content_type = "text/plain", headers = headers({ origin = ORIGIN }) }).status == 400)
    assert(command(client, { type = "abort" }).status == 204)
    assert(client:post("/ui/send", { body = "text=hi", content_type = "application/x-www-form-urlencoded",
      headers = headers({ ["x-agent-ui"] = "1", origin = ORIGIN }) }).status == 204)
    fx.built.feed('{"type":"session","id":5}')
    fx.built.feed('{"type":"message","message":{"role":"user","content":"hi"}}')
    fx.built.feed('{"type":"delta","text":"he"}')
    fx.built.feed('{"type":"end","ok":true}')
    local turns = Events.recent(store, 10, "turn")
    assert(#turns == 3 and turns[1]!.name == "total" and turns[2]!.name == "first_words" and turns[1]!.session == 5)
    local view = get(client, "/events/view", { headers = { ["hx-request"] = "true" } })
    assert(view.status == 200 and view.body:find("button#send", 1, true) ~= nil, view.body)
    local json = get(client, "/events/recent.json", { query = { n = "50" } })
    assert(json.status == 200)
    local body = json.body
    assert(body:find('"POST /events/batch"', 1, true) == nil, "a batch is not timed")
    assert(body:find('"POST /command"', 1, true) ~= nil and body:find('"GET /events/view"', 1, true) ~= nil, body)
  end)
end

local function test_a_server_with_no_events_kept_takes_a_batch_and_shows_none()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(client:post("/events/batch", { body = "{}", content_type = "text/plain", headers = headers({ origin = ORIGIN }) }).status == 204)
    assert(get(client, "/events/view").status == 404)
  end)
end

--- Approve and deny answer a proposal through the server's `decide`; a refusal shows as a notice, and a page that
--- answers none says so.
local function test_approve_and_deny_answer_a_proposal()
  local decided: mut {string} = {}
  local fx = Serve.build{
    token = TOKEN,
    port = 8765,
    library = LIBRARY,
    send = function(_line: string): boolean, string return true, "" end,
    decide = function(id: integer, approve: boolean): boolean, string
      local entry = tostring(id) .. (if approve then "+" else "-" end)
      decided[#decided + 1] = entry
      if id == 9 then return false, "session #3 is working: approve once its turn ends" end
      return true, ""
    end,
  }
  fx.feed('{"type":"session","id":7,"model":"m"}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/do", { cmd = "approve", arg = "4" }).status == 204)
    assert(ui_post(client, "/ui/do", { cmd = "deny", arg = "5" }).status == 204)
    assert(table.concat(decided, ",") == "4+,5-", table.concat(decided, ","))
    local refused = ui_post(client, "/ui/do", { cmd = "approve", arg = "9" })
    assert(refused.body:find("approve once its turn ends", 1, true) ~= nil, refused.body)
    local none = ui_post(client, "/ui/do", { cmd = "approve", arg = "x" })
    assert(none.body:find("name a proposal", 1, true) ~= nil, none.body)
  end)
  local plain = Serve.build{ token = TOKEN, port = 8765, library = LIBRARY,
    send = function(_line: string): boolean, string return true, "" end }
  plain.feed('{"type":"session","id":7,"model":"m"}')
  Web.with_client(plain.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "approve", arg = "4" })
    assert(res.body:find("answers no proposal", 1, true) ~= nil, res.body)
  end)
end

local function test_the_balance_is_data_for_the_footer_and_there_is_no_usage_function()
  local library: Serve.Library = {
    list = LIBRARY.list, load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
    value = function(name: string): string?
      return (if name == "CONTEXT_TARGET" then "100k" else nil end)
    end,
    usage = function(): Usage.Info?, string
      return Usage.parse('{"data":{"label":"k","usage":10,"limit":40,"limit_remaining":30}}', '{"data":{"total_credits":50,"total_usage":5}}')
    end,
  }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/ui/fn/usage").headers["hx-retarget"] == "#notice")
    local bal = get(client, "/ui/balance").body
    assert(bal:find('data-target="100000"', 1, true) ~= nil and bal:find('data-budget="25"', 1, true) ~= nil and
        bal:find('data-left="$30.00 left"', 1, true) ~= nil, bal)
    assert(get(client, "/ui/line", { query = { text = "usa" } }).body:find("/usage", 1, true) == nil)
  end)
  local plain = fixture()
  Web.with_client(plain.built.app, function(client: Web.TestClient)
    signed_in(client)
    local bal = get(client, "/ui/balance").body
    assert(bal:find('data-target="250000"', 1, true) ~= nil and bal:find('data-budget=""', 1, true) ~= nil, bal)
    assert(get(client, "/ui/fn/usage").headers["hx-retarget"] == "#notice")
  end)
end

local function test_openrouter_sign_in_sends_the_browser_with_a_challenge()
  local store: mut {string: string} = {}
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local shown = connecting(client, "openrouter").body
    assert(shown:find('href="/ui/openrouter/start"', 1, true) ~= nil, shown)
    local went = get(client, "/ui/openrouter/start")
    assert(went.status == 302, tostring(went.status))
    local location = went.headers["location"] or ""
    assert(location:find("^https://openrouter%.ai/auth%?") ~= nil, location)
    assert(location:find("code_challenge_method=S256", 1, true) ~= nil and location:find("callback_url=", 1, true) ~= nil, location)
    assert(location:find("%%2Fopenrouter%%2Fcallback") ~= nil, location)
  end)
end

local function test_openrouter_callback_takes_no_code_it_did_not_ask_for()
  local store: mut {string: string} = {}
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local back = get(client, "/openrouter/callback?code=theirs")
    assert(back.status == 400 and back.body:find("no OpenRouter sign-in waits", 1, true) ~= nil, back.body)
    assert(store["OPENROUTER_API_KEY"] == nil)
  end)
end

local function test_an_openrouter_sign_in_outlasts_a_restart()
  -- The verifier is held by the library (settings.db), so a server built afresh takes the callback.
  local store: mut {string: string} = {}
  local held: mut {string: string} = {}
  local base = keeping(store)
  local library: Serve.Library = { list = base.list, load = base.load, settings = base.settings, set = base.set,
    held = function(name: string): string? return held[name] end,
    hold = function(name: string, value?: string): boolean, string
      if value == nil then held[name] = nil else held[name] = value end
      return true, ""
    end }
  Web.with_client(fixture(library).built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/ui/openrouter/start").status == 302)
  end)
  local text = assert(held["openrouter-verifier"])
  assert(text:find('"verifier"', 1, true) ~= nil and text:find('"until"', 1, true) ~= nil, text)
  Web.with_client(fixture(library).built.app, function(client: Web.TestClient)
    signed_in(client)
    -- No network here: the exchange fails, but it is tried, so the verifier was found; it is let go either way.
    local back = get(client, "/openrouter/callback")
    assert(back.status == 400 and back.body:find("sent no code", 1, true) ~= nil, back.body)
    assert(held["openrouter-verifier"] == nil)
    local again = get(client, "/openrouter/callback?code=c")
    assert(again.status == 400 and again.body:find("no OpenRouter sign-in waits", 1, true) ~= nil, again.body)
  end)
end

local function test_the_line_completes_connect_and_never_shows_a_token()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local all = get(client, "/ui/line", { query = { text = "connect " } }).body
    assert(all:find("/connect github", 1, true) ~= nil and all:find("/connect openrouter", 1, true) ~= nil and
        all:find("/connect anthropic", 1, true) ~= nil, all)
    local some = get(client, "/ui/line", { query = { text = "connect git" } }).body
    assert(some:find("/connect github", 1, true) ~= nil and some:find("/connect anthropic", 1, true) == nil, some)
    local token = get(client, "/ui/line", { query = { text = "connect github ghp_secret" } }).body
    assert(token:find("save this token", 1, true) ~= nil, token)
    -- The token is nowhere in the row: it carries "<secret>", which the page fills from the line as it posts.
    assert(token:find("ghp_secret", 1, true) == nil and token:find("&lt;secret&gt;", 1, true) ~= nil, token)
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
    -- A turn whose events go past the limits: they start over, the saved messages give the rest, and its open group
    -- of runs has its live id, so its result (after) finds it.
    said({ role = "assistant", content = { { type = "tool_use", id = "t9", name = "run", input = { code = "1" } } } })
    for _ = 1, Serve.KEPT + 5 do
      fx.built.feed('{"type":"request","request":{"input_tokens":10,"output_tokens":1}}')
    end
    said({ role = "user", content = { { type = "tool_result", tool_use_id = "t9", content = "done" } } })
    local third = assert(get(client, "/ui/events", { stream = true }).stream)
    local turn = read_until(third, 'id="g-1-sum" hx-swap-oob')
    assert(count(turn, ">go<") == 1 and count(turn, "<strong>now</strong>") == 1, turn)
    assert(turn:find('id="g-1-body"', 1, true)! < turn:find('id="t-t9" hx-swap-oob', 1, true)!, turn)
    assert(third:close())
  end)
end

--- A fresh page of a long session gets the log's end first (at most [`Serve.TAIL`]), then the earlier cells, newest
--- first, each to go above what the log has; so the page draws its end at once and never scrolls there.
local function test_a_fresh_page_gets_the_end_of_the_log_first_then_what_came_before()
  local messages: mut {Json.Value} = {}
  for i = 1, 300 do
    local asked: Json.Value = { role = "user", content = "prompt " .. tostring(i) .. " " .. ("x"):rep(200) }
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
    local body = assert(get(client, "/ui/events", { stream = true }).stream)
    local text = ""
    while text:find('id="meta"', 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    assert(body:close())
    -- Each SSE event's data, in the order sent, from the history on.
    local datas: mut {string} = {}
    for event in (text .. "\n\n"):gmatch("(.-)\n\n") do
      local lines: mut {string} = {}
      for line in event:gmatch("data: ([^\n]*)") do
        lines[#lines + 1] = line
      end
      local data = table.concat(lines, "\n")
      if data:find(">answer ", 1, true) ~= nil then datas[#datas + 1] = data end
    end
    assert(#datas >= 2, tostring(#datas))
    local bottom = datas[1]!
    assert(#bottom <= Serve.TAIL + 4096, tostring(#bottom))
    assert(bottom:find(">answer 300<", 1, true) ~= nil and bottom:find(">answer 1<", 1, true) == nil, bottom:sub(1, 200))
    assert(bottom:find("hx-swap-oob", 1, true) == nil, bottom:sub(1, 200))
    -- The rest goes above, each part older than the one before it, and the oldest has the first message.
    local newest = 300
    for i, data in ipairs(datas) do
      if i > 1 then
        assert(data:find('<div id="log" hx-swap-oob="afterbegin">', 1, true) == 1, data:sub(1, 80))
        local top = assert(math.tointeger(tonumber(data:match(">answer (%d+)<"))))
        assert(top < newest, tostring(top) .. " " .. tostring(newest))
        newest = top
      end
    end
    local oldest = datas[#datas]!
    assert(oldest:find(">prompt 1 x", 1, true) ~= nil, oldest:sub(1, 200))
    -- Each message is sent once.
    local _, n = text:gsub(">answer %d+<", "")
    assert(n == 300, tostring(n))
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
    assert(before:find("new · m", 1, true) ~= nil, before)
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
  local View = require("build.agent_view")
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
  local View = require("build.agent_view")
  assert(View.user("hi\n\n[sent Sun 2026-11-29 16:17 PST, America/Los_Angeles]") == '<div class="msg user">hi</div>')
end

--- A session older than the library's list still has its project, and its project its meta: Ctrl+1 on its page goes
--- to that meta, not to the first project's.
local function test_a_session_past_the_list_keeps_its_project_and_meta()
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 7, started = "s", model = "m", messages = 1, first = "meta", cost = 0, context = 0, project = 1, meta = true },
        { id = 3, started = "s", model = "m", messages = 1, first = "home", cost = 0, context = 0, project = 1 },
      }, ""
    end,
    summary = function(id: integer): Sessions.Summary?, string
      if id == 50 then
        return { id = 50, started = "s", model = "m", messages = 1, first = "old web", cost = 0, context = 0, project = 2,
          number = 2, ref = "web/2" }, ""
      end
      return nil, ""
    end,
    meta = function(project: integer): integer?, string
      if project == 2 then return 48, "" end
      return nil, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
  }
  local fx = Serve.build{ token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end }
  fx.feed('{"type":"session","id":7}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local res = get(client, "/slot/1?at=/s/50")
    assert(res.headers["location"] == "/s/48", tostring(res.headers["location"]) .. " " .. tostring(res.status))
  end)
end
