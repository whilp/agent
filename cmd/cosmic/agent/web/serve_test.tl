--- The page of `cosmic agent serve` ([`cmd.cosmic.agent.web.serve`]): who may open it,
--- what a command must come with, and what a page that loads late is given.

local Json = require("cosmic.json")
local Test = require("cosmic.test")
local Serve = require("cmd.cosmic.agent.web.serve")
local Events = require("cmd.cosmic.agent.web.events")
local Web = require("cosmic.web")
local Net = require("cosmic.net")
local Assets = require("cosmic.web.assets")
local Fs = require("cosmic.fs")

-- The page is the files of the tool's directory, which the default fixture reads.
Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }
local Testing = require("cmd.cosmic.agent.web.testing")
local TOKEN = Testing.TOKEN
local ORIGIN = Testing.ORIGIN
local SOCKET = Testing.SOCKET
local fixture = Testing.fixture
local headers = Testing.headers
local get = Testing.get
local signed_in = Testing.signed_in
local stop = Testing.stop

local function test_nothing_opens_without_the_token()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    for _, path in ipairs({ "/", "/app.js", "/app.css", "/ui/events" }) do
      assert(get(client, path).status == 401, path)
    end
    assert(get(client, "/login").status == 403)
    assert(get(client, "/login", { query = { token = "guess" } }).status == 403)
    assert(stop(client).status == 401)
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
    assert(stop(client, {}).status == 403)
    assert(stop(client, { ["x-agent-ui"] = "1" }).status == 403)
    assert(stop(client, { ["x-agent-ui"] = "1", origin = "http://evil.example" }).status == 403)
    assert(#fx.sent == 0)
  end)
end

local function test_a_kept_sid_signs_in_a_page_from_before_the_restart_and_it_is_counted()
  local fx = fixture(nil, nil, nil, nil, "kept-sid")
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    assert(get(client, "/", { headers = { cookie = "agent_serve_8765=other" } }).status == 401)
    assert(fx.built.watchers() == 0)
    local res = get(client, "/ui/events", { stream = true, headers = { cookie = "agent_serve_8765=kept-sid" } })
    assert(res.status == 200 and fx.built.watchers() == 1, tostring(res.status))
    assert(assert(res.stream):close())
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
    assert(stop(client, { ["x-agent-ui"] = "1", origin = "http://localhost:8765" }).status == 204)
    assert(stop(client, { ["x-agent-ui"] = "1", origin = "http://localhost:9999" }).status == 403)
    assert(#fx.sent == 1)
  end)
end

local function test_the_script_writes_no_markup_but_the_servers()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local script = ""
    for _, name in ipairs({ "/app.js", "/composer.js", "/line.js", "/cells.js" }) do
      local res = get(client, name)
      assert(res.status == 200, name)
      script = script .. res.body
    end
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
    -- boot.js, which reports a page that does not come up, runs before every other script, and blocks (no defer).
    local first = page:find("<script", 1, true)
    assert(first ~= nil and page:find('^<script src="/boot%.js%?v=%x+"></script>', first) ~= nil, page)
    -- That version is kept for good; the bare URL, or another version, for no time.
    local named = get(client, "/app.js", { query = { v = v } })
    assert(named.status == 200 and named.headers["cache-control"] == "public, max-age=31536000, immutable", named.headers["cache-control"])
    assert(get(client, "/app.js").headers["cache-control"] == "no-store")
    assert(get(client, "/app.js", { query = { v = "0123456789abcdef" } }).headers["cache-control"] == "no-store")
  end)
end

--- A built tool serves the page it carries (cmd/cosmic/static/agent, held under "agent/"), not whatever a
--- cmd/cosmic/static/agent beside the working directory holds.
local function test_the_tool_serves_the_page_it_carries()
  local held = Assets.memory({ ["agent/index.html"] = "carried page", ["agent/boot.js"] = "boot", ["other/index.html"] = "no" })
  local files = Serve.assets(nil, held)
  local page, why = files:get("index.html")
  assert(page ~= nil and page.data == "carried page", why)
  assert(not files:dynamic(), "the page came from a directory, not the tool")
  local boot, _ = files:get("boot.js")
  assert(boot ~= nil and boot.data == "boot")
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
    assert(client:post("/ui/stop", { form = {}, headers = at }).status == 204)
    -- The loopback page still works, and another site still does not.
    assert(stop(client).status == 204)
    assert(stop(client, { ["x-agent-ui"] = "1", origin = "https://evil.example" }).status == 403)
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
    local res = client:post("/ui/stop", { peer = side, listener = at, form = {}, headers = sent })
    assert(res.status == 204, res.body)
    local foreign = from("me@example.com", { ["x-agent-ui"] = "1", ["origin"] = "https://evil.example" })
    assert(client:post("/ui/stop", { peer = side, listener = at, form = {}, headers = foreign }).status == 403)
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
    -- An open page is told (an SSE "reload"), so it loads the files again.
    assert(fx.built.version() == get(client, "/version").body)
    local body = assert(get(client, "/ui/events", { stream = true }).stream)
    local text = ""
    while text:find('id="page"', 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    fx.built.files_changed()
    while text:find("event: reload", 1, true) == nil do
      local chunk, why = body:read()
      assert(chunk is string, tostring(why) .. ": " .. text)
      text = text .. chunk
    end
    assert(body:close())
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
    assert(get(client, "/version").body == "" and fx.built.version() == "")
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
    assert(stop(client).status == 204)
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
    -- A batch taken is not timed; a refused one is, with the Origin it came from.
    assert(select(2, body:gsub('"POST /events/batch"', "")) == 2, "a refused batch is timed, a taken one not: " .. body)
    assert(body:find('"origin":"https://elsewhere.example"', 1, true) ~= nil, body)
    -- A file of the page is named by its path, with the version it asked for.
    assert(get(client, "/app.js", { query = { v = "0123456789abcdef" } }).status == 200)
    local files = get(client, "/events/recent.json", { query = { n = "50" } }).body
    assert(files:find('"name":"GET /app.js"', 1, true) ~= nil and files:find('"v":"0123456789abcdef"', 1, true) ~= nil, files)
    assert(body:find('"POST /ui/stop"', 1, true) ~= nil and body:find('"GET /events/view"', 1, true) ~= nil, body)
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
