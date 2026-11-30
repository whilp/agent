--- The web page of `cosmic agent serve`: a [`cosmic.web`] app that shows one
--- `cosmic agent rpc` session in a browser on this machine.
---
--- The app holds no key and runs no tool. The rpc child does both, held to
--- the sandbox its command line names; the app only passes the page's
--- commands to the child's standard input and the child's events (one JSON
--- object a line) to the page, as server-sent events. A page that loads
--- late, or comes back, gets the events kept so far first.
---
--- The model's words are made into HTML here, not in the page: an
--- assistant's `message` event gets an `html` member, its text as
--- [`cosmic.markdown`] renders it (raw HTML in the text stays text), and a
--- kept session's messages come with the same. A `delta` (the words as
--- they arrive) is sent but not kept, so a page that loads late gets the
--- messages and not the pieces of them.
---
--- Who may use the page: whoever holds the token that `serve` printed in
--- its URL. `/login?token=...` swaps the token for a cookie of this server
--- (HttpOnly, SameSite=Strict), and every other path needs that cookie,
--- but the manifest and icon, which a browser fetches without it.
--- A request must name this machine's loopback as its Host, and a command
--- must come from the page itself (a custom header, and an Origin that is
--- this server's).
---
--- Behind a proxy such as `tailscale serve`, `origin` names the address the
--- browser opens (`https://pi.example.ts.net`): its host is taken as a Host
--- too, its Origin as the page's, the printed URL is at it, and an https
--- origin gives a Secure cookie.
--- @public

local Child = require("cosmic.child")
local Codec = require("cosmic.codec")
local Cookies = require("cosmic.web.cookies")
local Time = require("cosmic.time")
local Csp = require("cosmic.web.csp")
local Hash = require("cosmic.hash")
local Headers = require("cosmic.web.headers")
local Keys = require("cosmic.agent.web.keys")
local Line = require("cosmic.agent.web.line")
local Events = require("cosmic.agent.web.events")
local View = require("cosmic.agent.web.view")
local Json = require("cosmic.json")
local Lane = require("cosmic.agent.web.lane")
local Children = require("cosmic.agent.web.children")
local Commands = require("cosmic.agent.web.commands")
local Release = require("cosmic.agent.web.release")
local Page = require("cosmic.agent.web.page")
local Nav = require("cosmic.agent.web.nav")
local Account = require("cosmic.agent.web.account")
local FILES = Page.FILES
local prefs_of = Page.prefs_of
local page = Page.render
local version = Page.version
local Auth = require("cosmic.agent.auth")
local Net = require("cosmic.net")
local Clock = require("cosmic.clock")
local Poll = require("cosmic.poll")
local Signal = require("cosmic.signal")
local Url = require("cosmic.url")
local Rand = require("cosmic.rand")
local Web = require("cosmic.web")
local Assets = require("cosmic.web.assets")
local Fs = require("cosmic.fs")

--- The role of a project's meta session ([`Sessions.META`]).
local META_ROLE <const> = "meta"
local Types = require("cosmic.agent.web.types")
local Server = require("cosmic.agent.web.server")
local Lanes = require("cosmic.agent.web.lanes")
local Stream = require("cosmic.agent.web.stream")
local Request = require("cosmic.agent.web.request")

local record Serve
  --- What [`Serve.build`] takes.
  --- The line serve puts last in a prompt from the page: the reader's local time ("" where no zone is known).
  sent_line: function(ns: integer, zone?: Time.Zone, name?: string): string
  type Options = Types.Options

  --- Where the GitHub sign-in stands, as the settings show it ([`View.github`]).
  type GithubState = View.GithubState

  --- The GitHub sign-in by the device flow ([`cosmic.agent.web.account`]).
  type GithubSignIn = Types.GithubSignIn

  type Library = Types.Library

  type Setup = Types.Setup

  type Built = Types.Built

  --- What takes the lines of one live child session.
  type Feed = Children.Feed

  --- The most events kept for a page that loads late.
  KEPT: integer
  --- What the line's rows carry in place of a secret typed after /connect <service>: the page puts the secret
  --- there as it posts, so a secret never goes in a URL (the line asks for its rows by GET) or in the page's rows.
  SECRET: string
  --- The most bytes of events kept.
  KEPT_BYTES: integer
  --- The longest event the page is sent whole.
  MAX_EVENT: integer
  --- The most of a fresh page's first part of history ([`Stream.TAIL`]), as the next [`Serve.build`] sets it.
  mut TAIL: integer
  --- How long the server stays up after the session ends, so the page reads why.
  LINGER_NS: integer
  --- How long a server that is up waits for a page to come back before it opens one.
  OPEN_WAIT_NS: integer
  --- How long a signal waits for the turn in progress to end before the server stops.
  DRAIN_NS: integer
  --- How long a child session the page starts has to name its session.
  START_NS: integer
  --- How often the page's files are read for an edit, where they come from a directory.
  FILES_POLL_NS: integer
  --- Waits while `still()` is true, for at most `limit_ns`: true where it ended, false where the time ran out.
  drain: function(still: function(): boolean, limit_ns: integer): boolean

  --- The source of the page's files: the directory `dir` where given, else the ones the tool
  --- carries, else (a tool that carries none) `cmd/cosmic/static/agent` of the working directory.
  assets: function(dir?: string): Assets.Source

  build: function(options: Serve.Options): Serve.Built
  --- The text of a message's content, its text blocks joined by a blank line: "" where it has none.
  words: function(content?: Json.Value): string
  --- The sessions Ctrl+2 to Ctrl+9 go to, in order: the ids of `rows` but the meta session's and the archived ones,
  --- lowest first.
  slots: function(meta: integer, rows: {View.Row}): {integer}
  --- What [`View.link_sessions`] reads of the projects and sessions.
  type Refs = View.Refs

  --- As [`View.link_sessions`].
  link_sessions: function(html: string, known: function(id: integer): boolean, root: integer, refs?: View.Refs): string
  --- The models of OpenRouter's /v1/models reply `body` that take tools, each as {id, name, context, prompt,
  --- completion} (USD a million tokens), by id. Nil and why where it is not that reply.
  models: function(body: string): {Json.Value}?, string
  --- `text` as an origin: `http` or `https`, a host, and maybe a port,
  --- lowercased and with no trailing slash. Nil and why where it is a URL
  --- with more (a path, query, fragment or user) or not one.
  origin: function(text: string): string?, string
  --- Runs the session's child and serves it at the port until it ends or a signal comes. Where the
  --- session is not ready, the child starts once a setting the page sets makes it so.
  main: function(setup: Serve.Setup): integer
end

Serve.KEPT = Lanes.KEPT
Serve.SECRET = Line.SECRET
Serve.KEPT_BYTES = Lanes.KEPT_BYTES
Serve.MAX_EVENT = Lanes.MAX_EVENT
Serve.TAIL = Stream.TAIL
Serve.LINGER_NS = 500 * 1000 * 1000
Serve.OPEN_WAIT_NS = 3 * 1000 * 1000 * 1000
Serve.DRAIN_NS = 10 * 60 * 1000 * 1000 * 1000
Serve.START_NS = Children.START_NS
Serve.FILES_POLL_NS = 700 * 1000 * 1000

--- How often a drain looks again for the turn's end.
local DRAIN_STEP_NS <const> = 100 * 1000 * 1000

function Serve.drain(still: function(): boolean, limit_ns: integer): boolean
  local waited = 0
  while still() do
    if waited >= limit_ns then return false end
    local _, _ = Clock.sleep(DRAIN_STEP_NS)
    waited = waited + DRAIN_STEP_NS
  end
  return true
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

Serve.sent_line = Stream.sent_line

Serve.assets = Page.assets

function Serve.origin(text: string): string?, string
  local parts, why = Url.parse(text)
  if parts == nil then return nil, "not a URL: " .. tostring(why) end
  if parts.scheme ~= "http" and parts.scheme ~= "https" then
    return nil, "not http or https: " .. text
  end
  if parts.host == "" then return nil, "names no host: " .. text end
  if parts.userinfo ~= nil or (parts.path ~= "" and parts.path ~= "/") or parts.query ~= nil or parts.fragment ~= nil then
    return nil, "an origin is a scheme, a host and a port, with nothing more: " .. text
  end
  local host = if parts.host:find(":", 1, true) ~= nil then "[" .. parts.host .. "]" else parts.host end
  local port = parts.port
  local default = if parts.scheme == "http" then 80 else 443 end
  if port == nil or port == default then return parts.scheme .. "://" .. host, "" end
  return parts.scheme .. "://" .. host .. ":" .. tostring(port), ""
end

--- A new random text: 24 bytes as base64url.
local function random_text(): string
  return Codec.base64url(assert(Rand.entropy(24)))
end

function Serve.models(body: string): {Json.Value}?, string
  local reply, bad = Json.decode_object(body)
  if reply == nil then return nil, "the models are not JSON: " .. tostring(bad) end
  local data = Json.array_of(reply["data"])
  if data == nil then return nil, "the models' reply has no data" end
  local function million(v?: Json.Value): Json.Value
    local n = if v is string then tonumber(v) elseif v is number then v else nil end
    return if n == nil then Json.null else n * 1000000 end
  end
  local out: mut {Json.Value} = {}
  for _, one in ipairs(data) do
    local m = Json.object_of(one)
    local id = if m ~= nil then Json.string_of(m["id"]) else nil end
    if m ~= nil and id ~= nil and Auth.routed(id) then
      -- A model that says what it takes is kept only where that is tools: the agent's one tool is all it does.
      local params = Json.array_of(m["supported_parameters"])
      local tools = params == nil
      if params ~= nil then
        for _, p in ipairs(params) do
          if p == "tools" then tools = true end
        end
      end
      if tools then
        local pricing = Json.object_of(m["pricing"])
        local name, context = m["name"], m["context_length"]
        out[#out + 1] = { id = id, name = if name is string then name else id end,
          context = if context is number then context else Json.null end,
          prompt = million(if pricing ~= nil then pricing["prompt"] else nil end),
          completion = million(if pricing ~= nil then pricing["completion"] else nil end) }
      end
    end
  end
  table.sort(out, function(a: Json.Value, b: Json.Value): boolean
    local x, y = Json.object_of(a), Json.object_of(b)
    local xid = if x ~= nil then Json.string_of(x["id"]) else nil end
    local yid = if y ~= nil then Json.string_of(y["id"]) else nil end
    return (xid or "") < (yid or "")
  end)
  return Json.array(out), ""
end

Serve.link_sessions = View.link_sessions

Serve.slots = Nav.slots

Serve.words = View.words

function Serve.build(options: Serve.Options): Serve.Built
  local files = options.assets or Serve.assets()
  -- The server's state ([`cosmic.agent.web.server`]): its lanes, hub, sign-in and directory.
  local s = Server.new(options, files)
  Stream.TAIL = Serve.TAIL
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
      ui_feed(root, if #line > Serve.MAX_EVENT then stub(line) else line end)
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
    lane = function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Serve.Feed
      local lane = Server.add_lane(s, send, parent, task, close)
      return {
        feed = function(line: string)
          if line:match("^%s*$") then return end
          ui_feed(lane, if #line > Serve.MAX_EVENT then stub(line) else line end)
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

function Serve.main(setup: Serve.Setup): integer
  local command, port, say, origin, socket = setup.command, setup.port, setup.say, setup.origin, setup.socket
  local token = random_text()
  local child: Child.Handle? = nil
  local over = false
  local guard, _ = Signal.guard()
  local code = 0
  local signalled: integer? = nil
  local restarting = false
  -- Set at each stop: every task that would wait on `over` ends at it, since the server returns only
  -- once they all have, and `over` is set only by the child's end or after that return.
  local stopping = false
  local server: Net.Server? = nil
  local made: Serve.Built? = nil
  -- Whether a turn is in progress: from a command the page sends to the child's `end`.
  local busy = false

  -- Where each line of the root's goes once its pump has read it: the child sessions' pool, once it is made.
  local hand_on: function(line: string) = function(_line: string) end

  --- The pump of the child's lines to `built`, until it ends; then the server goes too.
  local function pump(running: Child.Handle, at: Net.Server, built: Serve.Built)
    local why, result, cut = Children.read_out(running, function(line: string)
      built.feed(line)
      if line:find('"end"', 1, true) ~= nil and Children.kind_of(line) == "end" then
        busy = false
      end
      hand_on(line)
    end)
    over = true
    Events.note(setup.events, if signalled ~= nil then "rpc" else "rpc_exit" end, "root", nil, nil,
      { why = why, code = if result ~= nil and result.code ~= nil then result.code else Json.null end })
    if signalled ~= nil or restarting then return end
    built.finish(why)
    code = if result ~= nil and result.code ~= nil and cut == "" then result.code else 1 end
    -- The page reads the exit event before the server goes.
    local _, _ = Clock.sleep(Serve.LINGER_NS)
    at:stop()
  end

  --- Starts the child where it is not running and the session is ready: true, or false and why not.
  local function begin(): boolean, string
    if child ~= nil then return true, "" end
    local at = server
    if at == nil or not setup.ready() then return false, "" end
    local started, why = Child.start(command, { timeout_ns = Child.FOREVER, stdin = "stream", stdout = "stream" })
    if started == nil then
      Events.note(setup.events, "error", "rpc start", nil, nil, { why = tostring(why) })
      return false, tostring(why)
    end
    child = started
    Events.note(setup.events, "rpc", "start")
    local built = assert(made)
    Poll.spawn(function() pump(started, at, built) end)
    return true, ""
  end

  --- Passes one line to the root's child.
  local function send_root(line: string): boolean, string
    local running = child
    if running == nil then
      return false, "it has not started: set the API key with /connect anthropic <key>"
    end
    if over then return false, "its process ended" end
    local ok, trouble = assert(running.stdin_stream):write(line .. "\n")
    if ok == nil then return false, tostring(trouble) end
    -- Only a turn's start makes it busy: a command between turns (model, effort, clear) has no end to wait for.
    local kind = Children.kind_of(line)
    if kind == "prompt" or kind == "steer" or kind == "follow_up" or kind == "resume" then
      busy = true
    end
    return true, ""
  end

  --- Leaves the restart request for the watcher, on `tool` where given ([`Release.request`]).
  local function request_restart(tool?: string): string?, string
    return Release.request(setup.restart_file, setup.releases, tool)
  end

  -- The child sessions the page started, each its own rpc child: they end with the server ([`cosmic.agent.web.children`]).
  local pool = Children.new{
    command = setup.child, say = say, events = setup.events, send_root = send_root, restart = request_restart,
    over = function(): boolean return over end,
    host = function(): Children.Host?
      local b = made
      if b == nil then return nil end
      return { lane = b.lane, root = b.root, meta_of = b.meta_of, busy_of = b.busy_of, feed = b.feed, feed_of = b.feed_of }
    end,
    config = setup.library.config, set_config = setup.library.set_config, proposal = setup.library.proposal,
    resolve = setup.library.resolve, new_project = setup.library.new_project,
  }
  local start_child = pool.start
  hand_on = pool.hand_on

  local built = Serve.build{
    spawn = if setup.child ~= nil then pool.spawn else nil end,
    found = if setup.child ~= nil then function(project: integer): integer?, string
      return start_child("", 0, nil, { role = META_ROLE }, project)
    end else nil end,
    wake = if setup.child ~= nil then function(id: integer, parent: integer): boolean, string
      local _, why = start_child("", parent, id)
      if why ~= "" then return false, why end
      return true, ""
    end else nil end,
    reconfigure = if setup.child ~= nil then pool.reconfigure else nil end,
    restart = if setup.restart_file ~= nil then request_restart else nil end,
    decide = if setup.child ~= nil then pool.decide else nil end,
    token = token,
    port = port,
    library = setup.library,
    origin = origin,
    login = setup.login,
    socket = socket,
    sid = setup.sid,
    assets = if setup.assets ~= nil then Serve.assets(setup.assets) else nil end,
    events = setup.events,
    started = function(): boolean return child ~= nil end,
    changed = function()
      local ok, why = begin()
      if not ok and why ~= "" then say("serve: the session did not start: " .. why) end
    end,
    send = send_root,
  }
  made = built
  local failed = ""
  local listener = Net.tcp(setup.bind or "127.0.0.1", port)
  if socket ~= nil then
    -- A socket left by a server that ended is in the way of the bind; anything else at the path stays.
    local old = Fs.status(socket)
    if old ~= nil and old.stat ~= nil and old.stat.kind == "socket" then
      local _, _ = Fs.remove(socket)
    end
    listener = Net.unix(socket)
  end
  local served, trouble = Web.serve(built.app, {
    listeners = { listener },
    on_ready = function(_addresses: {Net.Address}, at: Net.Server)
      server = at
      if socket ~= nil then
        local held, why = Fs.chmod(socket, 384) -- 0600
        if held == nil then
          failed = "the socket: " .. tostring(why)
          stopping = true
          at:stop()
          return
        end
      end
      local kept_events = setup.events
      if kept_events ~= nil then
        -- The server's events are written every two seconds, and the page's as each batch comes.
        Poll.spawn(function()
          -- A stop ends this too (the last flush follows the server's return), or the server waits on it.
          while not over and not stopping do
            local _, _ = Clock.sleep(Clock.seconds(2))
            local _, _ = Events.flush(kept_events)
          end
        end)
      end
      if built.version() ~= "" then
        -- The page's files read from a directory (serve --assets): an edit to one reloads every open page.
        Poll.spawn(function()
          local seen = built.version()
          while not over and not stopping do
            local _, _ = Clock.sleep(Serve.FILES_POLL_NS)
            local now = built.version()
            if now ~= seen then
              seen = now
              built.files_changed()
            end
          end
        end)
      end
      local ok, why = begin()
      if not ok and why ~= "" then
        failed = why
        stopping = true
        at:stop()
        return
      end
      local url = (origin or ("http://127.0.0.1:" .. tostring(port))) .. "/login?token=" .. token
      if setup.login ~= nil then url = assert(origin) .. " (as " .. setup.login .. ")" end
      if ok then
        say("serve: open " .. url)
      else
        say("serve: open " .. url .. " and set the API key with /connect anthropic <key>: the session starts then")
      end
      local opener = setup.open
      if opener ~= nil and setup.login == nil then
        local link = url
        -- A page open before a restart reconnects in about a second (the events' retry), and is
        -- still signed in where the sid is kept: then there is no tab to open.
        Poll.spawn(function()
          local _, _ = Clock.sleep(Serve.OPEN_WAIT_NS)
          if not over and built.watchers() == 0 then opener(link) end
        end)
      end
      local restart_file = setup.restart_file
      if restart_file ~= nil then
        -- The supervisor leaves the request until this server consumes it, even during a turn.
        Poll.spawn(function()
          -- Each stop ends both watchers: the server returns only once every task has.
          while not over and not stopping do
            local status, status_why = Fs.status(restart_file)
            if status == nil then
              say("serve: restart file: " .. tostring(status_why))
            elseif status.exists then
              say("serve: restart requested by " .. restart_file)
              if (busy or built.busy()) and not over then
                say("serve: waiting for the turns to end before restarting")
                if not Serve.drain(function(): boolean
                  return (busy or built.busy()) and not over
                end, Serve.DRAIN_NS) then
                  say("serve: the turns did not end in time; stopping anyway")
                end
              end
              local _, remove_why = Fs.remove(restart_file)
              if remove_why ~= nil then say("serve: restart file: " .. tostring(remove_why)) end
              if not over then
                restarting = true
                stopping = true
                -- The rpc children end as at a signal: their input closes, so the pump's read
                -- ends, and with it `over` and every task that waits on it. A signal reaches
                -- them; this file does not, and serve would wait on them for good.
                pool.close()
                local running = child
                if running ~= nil then
                  local stdin = running.stdin_stream
                  if stdin ~= nil then local _, _ = stdin:close() end
                end
                at:stop()
              end
              return
            end
            local _, _ = Clock.sleep(DRAIN_STEP_NS)
          end
        end)
      end
      if guard ~= nil then
        Poll.spawn(function()
          while not over and not stopping do
            local taken, _ = guard:wait(Clock.seconds(1))
            if taken ~= nil then
              signalled = taken
              stopping = true
              -- A signal during a turn (the agent's own restart, say) waits for the turn to end, so
              -- its last reply is kept, and the next run goes on with the session.
              if (busy or built.busy()) and not over then
                say("serve: a signal came during a turn; the server stops when the turn ends")
                if not Serve.drain(function(): boolean
                  return (busy or built.busy()) and not over
                end, Serve.DRAIN_NS) then
                  say("serve: the turn did not end in time; stopping anyway")
                end
              end
              at:stop()
              return
            end
          end
        end)
      end
    end,
  })
  over = true
  local running = child
  if running ~= nil then
    local stdin = running.stdin_stream
    if stdin ~= nil then local _, _ = stdin:close() end
    local _, _ = running:close()
  end
  pool.stop()
  if guard ~= nil then local _, _ = guard:release() end
  local kept_events = setup.events
  if kept_events ~= nil then local _, _ = Events.flush(kept_events) end
  if failed ~= "" then
    say("serve: the session did not start: " .. failed)
    return 2
  end
  if served == nil then
    say("serve: " .. tostring(trouble))
    return 2
  end
  local signo = signalled
  if signo ~= nil then return 128 + signo end
  return code
end

return Serve
