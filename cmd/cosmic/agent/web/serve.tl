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
--- Who may use the page, and how it is reached (the loopback, a proxy, or
--- the tailnet), is [`cmd.cosmic.agent.web.access`]'s: the token of the printed
--- URL, swapped for a cookie, or a tailnet login at tailscaled's socket.
--- A request must name this machine's loopback as its Host, and a command
--- must come from the page itself (a custom header, and an Origin that is
--- this server's).
---
--- Behind a proxy, or on the tailnet, `origin` names the address the
--- browser opens (`https://pi.example.ts.net`): its host is taken as a Host
--- too, its Origin as the page's, the printed URL is at it, and an https
--- origin gives a Secure cookie.
--- @public

local Child = require("cosmic.child")
local Codec = require("cosmic.codec")
local Time = require("cosmic.time")
local Events = require("cmd.cosmic.agent.web.events")
local View = require("cmd.cosmic.agent.web.view")
local Json = require("cosmic.json")
local Children = require("cmd.cosmic.agent.web.children")
local Release = require("cmd.cosmic.agent.web.release")
local Page = require("cmd.cosmic.agent.web.page")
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
local Types = require("cmd.cosmic.agent.web.types")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Stream = require("cmd.cosmic.agent.web.stream")
local App = require("cmd.cosmic.agent.web.app")
local Access = require("cmd.cosmic.agent.web.access")

local record Serve
  --- What [`Serve.build`] takes.
  --- The line serve puts last in a prompt from the page: the reader's local time ("" where no zone is known).
  sent_line: function(ns: integer, zone?: Time.Zone, name?: string): string
  type Options = Types.Options

  --- Where the GitHub sign-in stands, as the settings show it ([`ListView.github`]).
  type GithubState = View.GithubState

  --- The GitHub sign-in by the device flow ([`cmd.cosmic.agent.web.account`]).
  type GithubSignIn = Types.GithubSignIn

  type Library = Types.Library

  type Setup = Types.Setup

  type Built = Types.Built

  --- What takes the lines of one live child session.
  type Feed = Children.Feed

  --- The most events kept for a page that loads late.
  KEPT: integer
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
  --- How often the page's files are read for an edit, where they come from a directory.
  FILES_POLL_NS: integer
  --- Waits while `still()` is true, for at most `limit_ns`: true where it ended, false where the time ran out.
  drain: function(still: function(): boolean, limit_ns: integer): boolean

  --- The source of the page's files: the directory `dir` where given, else the ones the tool
  --- carries, else (a tool that carries none) `cmd/cosmic/static/agent` of the working directory.
  assets: function(dir?: string, held?: Assets.Source): Assets.Source

  build: function(options: Serve.Options): Serve.Built
  --- The text of a message's content, its text blocks joined by a blank line: "" where it has none.
  words: function(content?: Json.Value): string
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
Serve.MAX_EVENT = Lanes.MAX_EVENT
Serve.TAIL = Stream.TAIL
Serve.LINGER_NS = 500 * 1000 * 1000
Serve.OPEN_WAIT_NS = 3 * 1000 * 1000 * 1000
Serve.DRAIN_NS = 10 * 60 * 1000 * 1000 * 1000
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

Serve.words = View.words

function Serve.build(options: Serve.Options): Serve.Built
  Stream.TAIL = Serve.TAIL
  return App.build(options)
end

function Serve.main(setup: Serve.Setup): integer
  local command, port, say, origin, socket = setup.command, setup.port, setup.say, setup.origin, setup.socket
  local token = setup.token or random_text()
  local logins = setup.logins or {}
  local child: Child.Handle? = nil
  local over = false
  local guard, _ = Signal.guard()
  local code = 0
  local signalled: integer? = nil
  local restarting = false
  -- A restart this server makes itself, by an exec once it has stopped ([`Types.Setup.reexec`]): "overlay" onto the
  -- checkout's changes, "same" on what it runs; nil for none (a supervisor's restart, by `--restart-file`).
  local in_place: string? = nil
  -- Set at each stop: every task that would wait on `over` ends at it, since the server returns only
  -- once they all have, and `over` is set only by the child's end or after that return.
  local stopping = false
  local server: Net.Server? = nil
  local made: Serve.Built? = nil
  -- The server's own timers (the events' flush, the files' poll, the restart file's watch, the signal's wait, the
  -- opener): each sleeps between looks, and the server returns only once every task has ended. A stop cancels
  -- them, so a restart is not held up to the longest of their sleeps (2 s, the events').
  local tickers: mut {Poll.Task} = {}
  local function tick(fn: function())
    local task = Poll.spawn(function() Events.guarded(setup.events, "timer", nil, fn) end)
    tickers[#tickers + 1] = task
  end
  local function halt(at: Net.Server)
    stopping = true
    for _, t in ipairs(tickers) do
      t:cancel()
    end
    at:stop()
  end
  -- Whether a turn is in progress: from a command the page sends to the child's `end`.
  local busy = false

  -- Where each line of the root's goes once its pump has read it: the child sessions' pool, once it is made.
  local hand_on: function(line: string) = function(_line: string) end

  --- The pump of the child's lines to `built`, until it ends; then the server goes too.
  local function pump(running: Child.Handle, at: Net.Server, built: Serve.Built)
    local why, result, cut = Children.read_out(running, function(line: string)
      if line:find('"end"', 1, true) ~= nil and Children.kind_of(line) == "end" then
        busy = false
      end
      Events.guarded(setup.events, "root line", nil, function()
        built.feed(line)
        hand_on(line)
      end)
    end)
    over = true
    Events.note(setup.events, if signalled ~= nil then "rpc" else "rpc_exit" end, "root", nil, nil,
      { why = why, code = if result ~= nil and result.code ~= nil then result.code else Json.null end })
    if signalled ~= nil or restarting then return end
    built.finish(why)
    code = if result ~= nil and result.code ~= nil and cut == "" then result.code else 1 end
    -- The page reads the exit event before the server goes.
    local _, _ = Clock.sleep(Serve.LINGER_NS)
    halt(at)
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

  --- Leaves the restart request for the watcher, on `tool` where given ([`Release.request`]); "overlay" checks the
  --- checkout's changes compile, and asks for a restart in place onto them.
  local function request_restart(tool?: string): string?, string
    if tool == "overlay" then
      local check, reexec = setup.overlay, setup.reexec
      if check == nil or reexec == nil then
        return nil, "this server cannot start again on the checkout's changes"
      end
      local note, why = check()
      if note == nil then return nil, why end
      in_place = "overlay"
      return note .. "; the server starts again on them once the turns end", ""
    end
    if setup.restart_file == nil and setup.reexec ~= nil and (tool == nil or tool == "") then
      in_place = "same"
      return "the server starts again once the turns end", ""
    end
    return Release.request(setup.restart_file, setup.releases, tool)
  end

  -- The child sessions the page started, each its own rpc child: they end with the server ([`cmd.cosmic.agent.web.children`]).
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
    restart = if setup.restart_file ~= nil or setup.reexec ~= nil then request_restart else nil end,
    decide = if setup.child ~= nil then pool.decide else nil end,
    token = token,
    port = port,
    library = setup.library,
    origin = origin,
    logins = setup.logins,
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
    -- `--reach tailnet`: tailscaled's Serve passes the node's name on to a private socket, beside the port.
    tailnet = if setup.tailnet == true then { via = "serve", domain = if origin ~= nil then assert(Url.parse(origin)).host else nil end } else nil end,
    on_ready = function(_addresses: {Net.Address}, at: Net.Server)
      server = at
      if socket ~= nil then
        local held, why = Fs.chmod(socket, 384) -- 0600
        if held == nil then
          failed = "the socket: " .. tostring(why)
          halt(at)
          return
        end
      end
      local kept_events = setup.events
      if kept_events ~= nil then
        -- The server's events are written every two seconds, and the page's as each batch comes.
        tick(function()
          -- A stop ends this too (the last flush follows the server's return), or the server waits on it.
          while not over and not stopping do
            local _, _ = Clock.sleep(Clock.seconds(2))
            local _, _ = Events.flush(kept_events)
          end
        end)
      end
      if built.version() ~= "" then
        -- The page's files read from a directory (serve --assets): an edit to one reloads every open page.
        tick(function()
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
        halt(at)
        return
      end
      local url = Access.url(origin, port, token)
      local printed = setup.printed
      if printed ~= nil then printed(origin or ("http://127.0.0.1:" .. tostring(port))) end
      if #logins > 0 then
        -- The token signs in a browser that is not one of the logins; `serve --url` prints it again.
        url = assert(origin) .. " (as " .. table.concat(logins, ", ") .. ")"
      end
      if ok then
        say("serve: open " .. url)
      else
        say("serve: open " .. url .. " and set the API key with /connect anthropic <key>: the session starts then")
      end
      local opener = setup.open
      if opener ~= nil and #logins == 0 then
        local link = url
        -- A page open before a restart reconnects within half a second (the events' retry), and is
        -- still signed in where the sid is kept: then there is no tab to open.
        tick(function()
          local slept, _ = Clock.sleep(Serve.OPEN_WAIT_NS)
          if slept == true and not over and not stopping and built.watchers() == 0 then
            opener(link)
          end
        end)
      end
      local restart_file = setup.restart_file
      if restart_file ~= nil or setup.reexec ~= nil then
        -- The supervisor leaves the request until this server consumes it, even during a turn; a restart in place is
        -- asked for by `in_place`.
        tick(function()
          -- Each stop ends both watchers: the server returns only once every task has.
          while not over and not stopping do
            local asked = in_place ~= nil
            if not asked and restart_file ~= nil then
              local status, status_why = Fs.status(restart_file)
              if status == nil then
                say("serve: restart file: " .. tostring(status_why))
              elseif status.exists then
                asked = true
              end
            end
            if asked then
              say("serve: restart requested " .. (if in_place ~= nil then "in place (" .. tostring(in_place) .. ")"
                else "by " .. tostring(restart_file) end))
              if (busy or built.busy()) and not over then
                say("serve: waiting for the turns to end before restarting")
                if not Serve.drain(function(): boolean
                  return (busy or built.busy()) and not over
                end, Serve.DRAIN_NS) then
                  say("serve: the turns did not end in time; stopping anyway")
                end
              end
              if in_place == nil and restart_file ~= nil then
                local _, remove_why = Fs.remove(restart_file)
                if remove_why ~= nil then say("serve: restart file: " .. tostring(remove_why)) end
              end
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
                halt(at)
              end
              return
            end
            local _, _ = Clock.sleep(DRAIN_STEP_NS)
          end
        end)
      end
      if guard ~= nil then
        tick(function()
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
              halt(at)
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
  local reexec = setup.reexec
  if in_place ~= nil and reexec ~= nil then
    local why = reexec(in_place == "overlay")
    say("serve: could not start again: " .. why)
    return 1
  end
  return code
end

return Serve
