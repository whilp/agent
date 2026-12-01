--- The app of `cosmic agent serve` ([`cosmic.web`]): the server's state ([`cmd.cosmic.agent.web.server`]), every route
--- of the page over it, and the middleware that guards and times them; and what serve feeds it (the root's lines and
--- each child's) and asks of it (whether a turn is on, who watches, whether its files changed).

local Access = require("cmd.cosmic.agent.web.access")
local Account = require("cmd.cosmic.agent.web.account")
local Children = require("cmd.cosmic.agent.web.children")
local Clock = require("cosmic.clock")
local Commands = require("cmd.cosmic.agent.web.commands")
local Csp = require("cosmic.web.csp")
local Events = require("cmd.cosmic.agent.web.events")
local Headers = require("cosmic.web.headers")
local Json = require("cosmic.json")
local Keys = require("cmd.cosmic.agent.web.keys")
local Lane = require("cmd.cosmic.agent.web.lane")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Nav = require("cmd.cosmic.agent.web.nav")
local Page = require("cmd.cosmic.agent.web.page")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Stream = require("cmd.cosmic.agent.web.stream")
local Types = require("cmd.cosmic.agent.web.types")
local Url = require("cosmic.url")
local Web = require("cosmic.web")

local FILES = Page.FILES
local page = Page.render
local prefs_of = Page.prefs_of
local version = Page.version

local record App
end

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
  -- The server's state ([`cmd.cosmic.agent.web.server`]): its lanes, hub, sign-in and directory.
  local s = Server.new(options, files)
  local hub, origin, origin_name, public = s.hub, s.origin, s.origin_name, s.public
  local hosts: mut {string} = { "127.0.0.1", "localhost" }
  if public ~= nil then hosts[#hosts + 1] = assert(Url.parse(public)).host end
  local lanes, root, directory = s.lanes, s.root, s.directory
  local keys_value, meta_of, project_of = directory.keys_value, directory.meta_of, directory.project_of
  local store, pages = options.events, s.pages
  local function ui_feed(lane: Lane, line: string) Lanes.feed(s, lane, line) end
  local function live(n: integer): Lane? return Server.live(s, n) end
  local function from_page(req: Web.Request): boolean return Request.from_page(s, req) end
  local not_from_page = Request.not_from_page

  local routes: mut {Web.Route} = {
    Web.get("/version", function(_req: Web.Request): Web.Response
      return Web.text(version(files), { headers = { ["cache-control"] = "no-store" } })
    end),
  }

  -- The token's login ([`cmd.cosmic.agent.web.access`]).
  for _, r in ipairs(Access.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The page's stream and what it posts ([`cmd.cosmic.agent.web.stream`]).
  for _, r in ipairs(Stream.routes(s)) do
    routes[#routes + 1] = r
  end
  -- A picture's ([`cmd.cosmic.agent.web.pictures`]).
  for _, r in ipairs(s.pics.routes(from_page, not_from_page, function(id: integer): {Json.Value}?
    local loaded, _ = options.library.load(id)
    return if loaded ~= nil then loaded.messages else nil end
  end)) do
    routes[#routes + 1] = r
  end
  -- The page's commands and functions ([`cmd.cosmic.agent.web.commands`]), its calls among them.
  for _, r in ipairs(Commands.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The page's events and what they say ([`cmd.cosmic.agent.web.events`]).
  for _, r in ipairs(Events.routes{
      store = store, files = files, origins = { origin, origin_name, public or origin },
      not_from_page = not_from_page, ui_html = Request.html,
  }) do
    routes[#routes + 1] = r
  end
  -- Between sessions and to them ([`cmd.cosmic.agent.web.nav`]).
  for _, r in ipairs(Nav.routes(s)) do
    routes[#routes + 1] = r
  end
  -- The account's: the budget, and the OpenRouter and GitHub sign-ins ([`cmd.cosmic.agent.web.account`]).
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
    -- Each request's route, status and time; the page's own polling is left out, and its batches unless refused.
    -- A file of the page (a path with a dot) is named by its path, with the version it asked for (?v=), so a page
    -- that does not come up shows which of its files it fetched.
    local kept_store = store
    middleware[#middleware + 1] = function(inner: Web.Handler): Web.Handler
      return function(req: Web.Request): Web.Response
        if req.path == "/version" then
          return inner(req)
        end
        local t0 = Clock.monotonic_ns()
        local res = inner(req)
        if UNTIMED[req.path] == true and res.status < 300 then
          return res
        end
        local data: mut {string: Json.Value} = { status = res.status }
        local name: string
        if req.path:find(".", 1, true) ~= nil then
          name = req.method .. " " .. req.path:sub(1, 80)
          local query, _ = req:query()
          local v = if query ~= nil then Url.query_first(query, "v") else nil end
          if v ~= nil then data["v"] = v:sub(1, 16) end
        else
          name = req.method .. " " .. Events.route(req.path)
        end
        if res.status >= 400 then
          data["origin"] = (req:header("origin") or ""):sub(1, 80)
        end
        Events.note(kept_store, "req", name, (Clock.monotonic_ns() - t0) / 1e6, nil, data)
        if res.status >= 500 then
          Events.note(kept_store, "error", "http " .. tostring(res.status), nil, nil, { route = name })
        end
        return res
      end
    end
  end
  -- Who signs in ([`cmd.cosmic.agent.web.access`]): the tailnet's logins at its socket, else the cookie.
  for _, one in ipairs(Access.middleware(s)) do
    middleware[#middleware + 1] = one
  end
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
