--- The app of `cosmic agent serve` ([`cosmic.web`]): the server's state ([`cosmic.agent.web.server`]), every route
--- of the page over it, and the middleware that guards and times them; and what serve feeds it (the root's lines and
--- each child's) and asks of it (whether a turn is on, who watches, whether its files changed).

local Account = require("cosmic.agent.web.account")
local Children = require("cosmic.agent.web.children")
local Clock = require("cosmic.clock")
local Commands = require("cosmic.agent.web.commands")
local Cookies = require("cosmic.web.cookies")
local Csp = require("cosmic.web.csp")
local Events = require("cosmic.agent.web.events")
local Hash = require("cosmic.hash")
local Headers = require("cosmic.web.headers")
local Json = require("cosmic.json")
local Keys = require("cosmic.agent.web.keys")
local Lane = require("cosmic.agent.web.lane")
local Lanes = require("cosmic.agent.web.lanes")
local Nav = require("cosmic.agent.web.nav")
local Page = require("cosmic.agent.web.page")
local Request = require("cosmic.agent.web.request")
local Server = require("cosmic.agent.web.server")
local Stream = require("cosmic.agent.web.stream")
local Types = require("cosmic.agent.web.types")
local Url = require("cosmic.url")
local Web = require("cosmic.web")

local FILES = Page.FILES
local page = Page.render
local prefs_of = Page.prefs_of
local version = Page.version

local record App
end

--- The paths a request without the cookie may have: the login, and the
--- manifest and icon, which a browser fetches without credentials.
local OPEN <const>: {string: boolean} = { ["/login"] = true, ["/manifest.webmanifest"] = true, ["/icon.svg"] = true,
  ["/icon-192.png"] = true, ["/icon-512.png"] = true, ["/icon-maskable.png"] = true }

--- The paths whose requests are not timed: the page's polling and its event batches (its files, with a dot, neither).
local UNTIMED <const>: {string: boolean} = { ["/version"] = true, ["/events/batch"] = true }

--- An event whose line is too long for the page, as a small one that says so.
local function stub(line: string): string
  local object, _ = Json.decode_object(line)
  local kind = if object ~= nil then object["type"] else nil end
  local text, _ = Json.encode({ type = "large", of = if kind is string then kind else "event" end, bytes = #line })
  return text or '{"type":"large"}'
end

--- The app of `options`, and what serve feeds it and asks of it.
function App.build(options: Types.Options): Types.Built
  local files = options.assets or Page.assets()
  -- The server's state ([`cosmic.agent.web.server`]): its lanes, hub, sign-in and directory.
  local s = Server.new(options, files)
  local hub, origin, origin_name, public, secure = s.hub, s.origin, s.origin_name, s.public, s.secure
  local hosts: mut {string} = { "127.0.0.1", "localhost" }
  if public ~= nil then hosts[#hosts + 1] = assert(Url.parse(public)).host end
  local lanes, root, directory = s.lanes, s.root, s.directory
  local keys_value, meta_of, project_of = directory.keys_value, directory.meta_of, directory.project_of
  local store, pages = options.events, s.pages
  local function ui_feed(lane: Lane, line: string) Lanes.feed(s, lane, line) end
  local function live(n: integer): Lane? return Server.live(s, n) end
  local function from_page(req: Web.Request): boolean return Request.from_page(s, req) end
  local not_from_page = Request.not_from_page

  local function guard(inner: Web.Handler): Web.Handler
    return function(req: Web.Request): Web.Response
      if OPEN[req.path] == true or Request.signed_in(s, req) then return inner(req) end
      return Web.text("this page is for the URL that `cosmic agent serve` printed\n", { status = 401 })
    end
  end

  local routes: mut {Web.Route} = {
    Web.get("/login", function(req: Web.Request): Web.Response
      local query, why = req:query()
      if query == nil then return Web.text(tostring(why) .. "\n", { status = 400 }) end
      local given = Url.query_first(query, "token")
      if given == nil or not Hash.equal(given, options.token) then
        return Web.text("not the token that `cosmic agent serve` printed\n", { status = 403 })
      end
      local res = Web.redirect("/")
      local ok, trouble = Cookies.set(res, s.cookie, s.sid, { http_only = true, secure = secure, same_site = "Strict", path = "/" })
      if not ok then return Web.text(tostring(trouble) .. "\n", { status = 500 }) end
      return res
    end),
    Web.get("/version", function(_req: Web.Request): Web.Response
      return Web.text(version(files), { headers = { ["cache-control"] = "no-store" } })
    end),
  }

  -- The page's stream and what it posts ([`cosmic.agent.web.stream`]).
  for _, r in ipairs(Stream.routes(s)) do
    routes[#routes + 1] = r
  end
  -- A picture's ([`cosmic.agent.web.pictures`]).
  for _, r in ipairs(s.pics.routes(from_page, not_from_page, function(id: integer): {Json.Value}?
    local loaded, _ = options.library.load(id)
    return if loaded ~= nil then loaded.messages else nil end
  end)) do
    routes[#routes + 1] = r
  end
  -- The page's commands and functions ([`cosmic.agent.web.commands`]), its calls among them.
  for _, r in ipairs(Commands.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The page's events and what they say ([`cosmic.agent.web.events`]).
  for _, r in ipairs(Events.routes{
      store = store, files = files, origins = { origin, origin_name, public or origin },
      not_from_page = not_from_page, ui_html = Request.html,
  }) do
    routes[#routes + 1] = r
  end
  -- Between sessions and to them ([`cosmic.agent.web.nav`]).
  for _, r in ipairs(Nav.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The account's: the budget, and the OpenRouter and GitHub sign-ins ([`cosmic.agent.web.account`]).
  for _, r in ipairs(Account.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The key table, with the reader's keys from the AGENT_KEYS setting, as a script app.js finds already run.
  routes[#routes + 1] = Web.get("/keys.js", function(_req: Web.Request): Web.Response
    return Web.text(Keys.script(keys_value()),
      { headers = { ["content-type"] = "text/javascript; charset=utf-8", ["cache-control"] = "no-store" } })
  end)
  for _, one in ipairs(FILES) do
    local path, name, kind = one[1] or "", one[2] or "", one[3] or ""
    routes[#routes + 1] = Web.get(path, function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local want = if query ~= nil then Url.query_first(query, "v") else nil end
      return page(files, name, kind, nil, nil, prefs_of(req), nil, want, if name == "index.html" then Stream.first_paint(s) else nil end)
    end)
  end

  local middleware: mut {Web.Middleware} = { Headers.middleware{ csp = Csp.htmx_default(), referrer_policy = "no-referrer" } }
  if store ~= nil then
    -- Each request's route, status and time; the page's own polling, its batches and its files are left out.
    local kept_store = store
    middleware[#middleware + 1] = function(inner: Web.Handler): Web.Handler
      return function(req: Web.Request): Web.Response
        if UNTIMED[req.path] == true or req.path:find(".", 1, true) ~= nil then
          return inner(req)
        end
        local t0 = Clock.monotonic_ns()
        local res = inner(req)
        local name = req.method .. " " .. Events.route(req.path)
        Events.note(kept_store, "req", name, (Clock.monotonic_ns() - t0) / 1e6, nil, { status = res.status })
        if res.status >= 500 then
          Events.note(kept_store, "error", "http " .. tostring(res.status), nil, nil, { route = name })
        end
        return res
      end
    end
  end
  if options.login ~= nil then
    -- Who asked, from the daemon's headers at the socket alone; elsewhere nobody, and the token as before.
    middleware[#middleware + 1] = Web.tailnet{ socket = assert(options.socket, "a login comes with a socket"),
      required = false, whois = options.whois }
  end
  middleware[#middleware + 1] = guard
  local app = Web.app{
    routes = routes,
    middleware = middleware,
    trusted_hosts = hosts,
    hubs = { hub },
  }

  return {
    app = app,
    feed = function(line: string)
      if line:match("^%s*$") then return end
      ui_feed(root, if #line > Lanes.MAX_EVENT then stub(line) else line end)
    end,
    finish = function(why: string)
      if root.ended then return end
      root.ended = true
      local text, _ = Json.encode({ type = "exit", why = why })
      ui_feed(root, text or '{"type":"exit"}')
    end,
    -- Every topic: one a live session, and one a page.
    watchers = function(): integer return hub:subscribers() end,
    version = function(): string return version(files) end,
    files_changed = function()
      for id, _ in pairs(pages) do
        Lanes.to_page(s, id, { event = "reload", data = "files" })
      end
    end,
    lane = function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Children.Feed
      local lane = Server.add_lane(s, send, parent, task, close)
      return {
        feed = function(line: string)
          if line:match("^%s*$") then return end
          ui_feed(lane, if #line > Lanes.MAX_EVENT then stub(line) else line end)
        end,
        finish = function(why: string)
          if lane.ended then return end
          lane.ended = true
          local text, _ = Json.encode({ type = "exit", why = why })
          ui_feed(lane, text or '{"type":"exit"}')
          -- An ended child is asleep: it leaves the live ones, so its page starts it again.
          for i, one in ipairs(lanes) do
            if one == lane then
              table.remove(lanes, i)
              break
            end
          end
        end,
        session = function(): integer return lane.facts.session end,
      }
    end,
    root = function(): integer return root.facts.session end,
    meta_of = function(id: integer): integer return meta_of(project_of(id)) end,
    feed_of = function(id: integer, line: string)
      local lane = if id == root.facts.session then root else live(id) end
      ui_feed(lane or root, line)
    end,
    busy_of = function(id: integer): boolean
      local lane = live(id)
      return lane ~= nil and lane.facts.busy and not lane.ended
    end,
    busy = function(): boolean
      for _, lane in ipairs(lanes) do
        if lane.facts.busy and not lane.ended then return true end
      end
      return false
    end,
  }
end

return App
