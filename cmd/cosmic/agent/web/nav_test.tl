--- Moving between sessions and showing them ([`cmd.cosmic.agent.web.nav`]): kept sessions, child and asleep ones, slots,
--- projects, refs, forks and names.

local Json = require("cosmic.json")
local Test = require("cosmic.test")
local Serve = require("cmd.cosmic.agent.web.serve")
local type Sessions = require("cosmic.agent.sessions")
local type Config = require("cosmic.agent.config")
local Web = require("cosmic.web")
local Assets = require("cosmic.web.assets")
local Fs = require("cosmic.fs")
local Testing = require("cmd.cosmic.agent.web.testing")
local TOKEN = Testing.TOKEN
local ORIGIN = Testing.ORIGIN
local LIBRARY = Testing.LIBRARY
local fixture = Testing.fixture
local get = Testing.get
local moved_to = Testing.moved_to
local signed_in = Testing.signed_in
local ui_post = Testing.ui_post
local ui_wrote = Testing.ui_wrote

Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }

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
    -- "Read it" is a move to its page, which is drawn as a live session's is: its log in #log, with no event stream.
    local res = get(client, "/ui/past/4", { headers = { ["hx-request"] = "true" } })
    local to = assert(Testing.moved_to(res), tostring(res.status))
    assert(to:match("4%?read=1$") ~= nil, to)
    local page = get(client, (to:gsub("%?.*$", "")), { query = { read = "1" } }).body
    local log = assert(page:match('<div id="log" sse%-swap="log" hx%-swap="beforeend">(.-)</main>'), page)
    assert(log:find("<p><strong>ok</strong> &lt;b&gt;</p>", 1, true) ~= nil, log)
    assert(page:find('sse-connect=', 1, true) == nil and page:find('data-kept="4"', 1, true) ~= nil, page)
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
    -- Asked for into a part of the page, it is a move to its page; into #view, the page itself.
    local part = get(client, "/s/4", { headers = { ["hx-request"] = "true" } })
    assert((Testing.moved_to(part) or ""):match("4$") ~= nil, tostring(part.status))
    local view = get(client, "/s/4", { headers = { ["hx-request"] = "true", ["hx-target"] = "view" } })
    assert(view.body:find('id="pastbar"', 1, true) ~= nil, view.body)
    assert(get(client, "/s/5").status == 404 and get(client, "/s/x").status == 404)
    -- The meta session's URL is its own page; "/" lists the projects.
    local live = get(client, "/s/9")
    assert(live.status == 200, tostring(live.status))
    assert(get(client, "/ui/past/0").body == "")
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
    assert(moved_to(made) == "/s/8", made.body)
    assert(asked[1] == "fix the bug@7", tostring(asked[1]))
    local lane = assert(feed)
    lane.feed('{"type":"message","message":{"role":"user","content":"child words"}}')
    -- Its page names it in its events and its commands.
    local page = get(client, "/s/8").body
    assert(page:find('sse-connect="/ui/events?s=8&amp;painted=8.', 1, true) ~= nil, page)
    assert(page:find('id="view" data-session="8"', 1, true) ~= nil, page)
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
    -- A page that moved to the child in place names it by its address alone (HX-Current-URL), not by a header.
    assert(ui_post(client, "/ui/send", { text = "by url" }, { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true",
      ["hx-current-url"] = ORIGIN .. "/s/8" }).status == 204)
    assert(child_sent[2] == '{"text":"by url","type":"steer"}' and #root_sent == 1, tostring(child_sent[2]))
    -- htmx's swap of the page's #view gets the child's whole page, and its fragment request the view alone.
    local swapped = get(client, "/s/8", { headers = { ["hx-request"] = "true", ["hx-target"] = "view" } }).body
    assert(swapped:find('id="view" data-session="8"', 1, true) ~= nil, swapped)
    -- The palette shows the meta session and its siblings, and the meta session's own URL is the page itself.
    local tree = get(client, "/ui/palette").body
    assert(tree:find("Meta #7", 1, true) ~= nil and tree:find("#8 fix the bug", 1, true) ~= nil, tree)
    assert(tree:find('hx-get="/ui/go/8"', 1, true) ~= nil, tree)
    local go = get(client, "/ui/go/7", { headers = { ["hx-request"] = "true" } })
    assert(moved_to(go) == "/s/7", tostring(go.status))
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
    assert(moved_to(slept) == "/s/7" and closed == 1, slept.body)
    lane.finish("done")
    assert(get(client, "/ui/events", { query = { s = "8" } }).status == 404)
    -- /tutorial starts a session of role tutorial, begun by "[begin]", and goes to it.
    local tut = ui_post(client, "/ui/do", { cmd = "tutorial" }, { ["x-agent-ui"] = "1", origin = ORIGIN, ["hx-request"] = "true" })
    assert(moved_to(tut) == "/s/8", tut.body)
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
    assert(#woken == 1 and page:find('sse-connect="/ui/events?s=12&amp;painted=12.', 1, true) ~= nil, page)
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
    assert(slot(1) == "/s/7" and slot(2) == "/s/3" and slot(3) == "/s/11" and slot(4) == "/s/15", slot(2) .. slot(3))
    assert(slot(5) == "stay" and slot(0) == "stay")
    -- The slot of the page the keys were pressed on stays.
    local function from(n: integer, at: string): string
      local res = get(client, "/slot/" .. tostring(n) .. "?at=" .. at)
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(from(1, "/") == "/s/7" and from(1, "/s/7") == "stay" and from(2, "/s/3") == "stay", from(1, "/"))
    assert(from(1, "/s/3") == "/s/7" and from(2, "/") == "/s/3" and from(3, "/s/3") == "/s/11")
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
    assert(from(2, "/") == "/s/3" and from(3, "/") == "stay" and from(1, "/s/3") == "/s/7")
    -- The keys that step through the project's sessions go in Ctrl+1..9's order, wrapping round.
    local function step(way: string, at: string): string
      local res = get(client, "/step/" .. way .. "?at=" .. at)
      if res.status == 204 then return "stay" end
      return res.headers["location"] or tostring(res.status)
    end
    assert(step("after", "/s/20") == "/s/21" and step("after", "/s/21") == "/s/23" and step("after", "/s/23") == "/s/20")
    assert(step("before", "/s/20") == "/s/23" and step("before", "/s/21") == "/s/20" and step("after", "/") == "/s/3")
    assert(step("before", "/s/3") == "/s/7" and step("sideways", "/") == "404")
    -- A project's page is its view, over its meta session's page: its sessions, the meta session on top.
    local view = get(client, "/p/2")
    assert(view.status == 200 and view.body:find('id="pastbar" data-list="1"', 1, true) ~= nil, view.body)
    assert(view.body:find(' meta" href="/s/20"', 1, true) ~= nil, view.body)
    assert(view.body:find('href="/s/3"', 1, true) == nil, view.body)
    assert(get(client, "/p/web").body:find('href="/s/20"', 1, true) ~= nil)
    local p1 = get(client, "/p/1").body
    assert(p1:find(' meta" href="/s/7"', 1, true) ~= nil, p1:match("<section id=\"past\">.-</section>"))
    -- The landing page lists the projects, each a link to its view; its refresh is the list alone.
    local landing = get(client, "/").body
    assert(landing:find('<span class="where">Projects</span>', 1, true) ~= nil, landing)
    assert(landing:find('href="/p/1"', 1, true) ~= nil and landing:find('href="/p/2"', 1, true) ~= nil, landing)
    local plist = get(client, "/ui/projects", { headers = { ["hx-request"] = "true" } }).body
    assert(plist:find('class="plist"', 1, true) ~= nil and plist:find("<html", 1, true) == nil, plist)
    -- Back from a project's view goes to the projects; from a session, to its project's view.
    local function back(at: string): string?
      return Testing.moved_to(get(client, "/ui/back", { headers = { ["hx-request"] = "true", ["hx-current-url"] = "http://127.0.0.1:8765" .. at } }))
    end
    assert(back("/p/2") == "/" and back("/s/21") == "/p/2", tostring(back("/p/2")) .. " " .. tostring(back("/s/21")))
    assert(get(client, "/p/nope").status == 404 and #made == 0)
    -- The view's page talks to the meta session: its address names it.
    local on_p2 = { headers = { ["hx-request"] = "true", ["hx-current-url"] = "http://127.0.0.1:8765/p/2" } }
    assert(get(client, "/ui/sessions", on_p2).body:find('href="/s/21"', 1, true) ~= nil)
    local page: {string: string} = { ["x-agent-ui"] = "1", ["origin"] = ORIGIN, ["hx-request"] = "true",
      ["hx-current-url"] = "http://127.0.0.1:8765/s/21" }
    -- A tap on a group's head keeps it shut (a cookie) and answers with the head's next tap.
    local fold = ui_post(client, "/ui/fold", { group = "Idle", count = "2", open = "0" }, page)
    assert(fold.body:find("&quot;open&quot;:&quot;1&quot;", 1, true) ~= nil, fold.body)
    assert((fold.headers["set-cookie"] or ""):find("agent_folds=idle:0", 1, true) ~= nil, tostring(fold.headers["set-cookie"]))
    -- A second group joins the first in the cookie (whose value holds no comma).
    local both = ui_post(client, "/ui/fold", { group = "Archived", count = "1", open = "1" }, page)
    assert((both.headers["set-cookie"] or ""):find("agent_folds=idle:0.archived:1", 1, true) ~= nil, tostring(both.headers["set-cookie"]) .. both.body)
    local shut = get(client, "/p/2").body
    assert(shut:find('data-group="archived" open>', 1, true) ~= nil, shut)
    assert(shut:find('data-group="idle"><summary', 1, true) ~= nil, shut)
    assert(ui_post(client, "/ui/fold", { group = "Nope", open = "1" }, page).body:find("not a group", 1, true) ~= nil)
    local went = ui_post(client, "/ui/do", { cmd = "project", arg = "WEB" }, page)
    assert(moved_to(went) == "/p/2" and #made == 0, went.body)
    local fresh = ui_post(client, "/ui/do", { cmd = "project", arg = " docs " }, page)
    assert(moved_to(fresh) == "/p/3" and made[1] == "docs" and founded[1] == 3, fresh.body)
    -- A new session of the page's project is a sibling of its meta session.
    local child = ui_post(client, "/ui/do", { cmd = "child", arg = "fix it" }, page)
    assert(moved_to(child) == "/s/40" and spawned[1] == "fix it@20", tostring(spawned[1]))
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
  assert(got == '<p>see <a class="sref" href="/s/9" title="session #9">#9</a>, root <a class="sref" href="/s/7" title="session #7">#7</a> ' ..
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
  assert(named == '<p>' .. chip .. ', <a class="sref" href="/s/7" title="session home/1">home/1</a>. ' .. chip ..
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
    assert(moved_to(went) == "/s/4" and woken[1] == "4@0", went.body)
    local put = ui_post(client, "/ui/do", { cmd = "archive", arg = "4" }, page)
    assert(moved_to(put) == "/s/7" and archived[4] == true, put.body)
    local back = ui_post(client, "/ui/do", { cmd = "continue", arg = "12" }, page)
    assert(moved_to(back) == "/s/12" and archived[12] == false and woken[2] == "12@0", back.body)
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
    assert(moved_to(went) == "/s/21" and forked[1] == "7:6:m@0" and woken[1] == "21@0", went.body)
    assert(names[21] == "fork of #7")
    local first = ui_post(client, "/ui/do", { cmd = "fork", arg = "turn 1" }, page)
    assert(moved_to(first) == "/s/22" and forked[2] == "7:2:m@0", forked[2])
    local kept = ui_post(client, "/ui/do", { cmd = "fork", arg = "7 seq 1" }, page)
    assert(moved_to(kept) == "/s/23" and forked[3] == "7:0:m@0", forked[3])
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
    assert(had:find('<span class="sid">8</span> <span class="sname">counter</span></span>', 1, true) ~= nil, had)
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
    assert(shown:find('<span class="sid">7</span> <span class="sname">tidy up</span>', 1, true) ~= nil, shown)
    assert(root_body:close())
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

--- A session's address is its ref: /s/web/2 opens it, its id's address goes there, and the keys go there.
local function test_a_session_is_addressed_by_its_ref()
  local library: Serve.Library = {
    list = function(): {Sessions.Summary}?, string
      return {
        { id = 7, started = "s", model = "m", messages = 1, first = "meta", cost = 0, context = 0, project = 1, meta = true,
          number = 1, ref = "home/1" },
        { id = 4, started = "s", model = "m", messages = 3, first = "hi", cost = 0, context = 0, project = 1, number = 2, ref = "home/2" },
      }, ""
    end,
    load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
  }
  local fx = Serve.build{ token = TOKEN, port = 8765, library = library,
    send = function(_line: string): boolean, string return true, "" end }
  fx.feed('{"type":"session","id":7}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    local by_id = get(client, "/s/4")
    assert(by_id.headers["location"] == "/s/home/2", tostring(by_id.headers["location"]))
    local by_ref = get(client, "/s/home/2")
    assert(by_ref.status == 200 and by_ref.body:find('<span class="sid ref" data-id="4">home/2</span>', 1, true) ~= nil, by_ref.body)
    assert(get(client, "/s/home/1").status == 200)
    -- The header comes in the page itself, so it does not move as the stream fills it.
    assert(by_ref.body:find('<span id="session" data-id="4"><span class="sep">/</span>', 1, true) ~= nil, by_ref.body)
    assert(get(client, "/slot/2").headers["location"] == "/s/home/2")
    -- The keys know the page they were pressed on by its ref.
    assert(get(client, "/slot/2", { query = { at = "/s/home/2" } }).status == 204)
  end)
end
