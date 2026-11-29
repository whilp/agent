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

local Child = require("cosmic.child")
local Codec = require("cosmic.codec")
local Cookies = require("cosmic.web.cookies")
local Csp = require("cosmic.web.csp")
local Hash = require("cosmic.hash")
local Headers = require("cosmic.web.headers")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Models = require("build.agent_models")
local View = require("build.agent_view")
local Json = require("cosmic.json")
local plural = require("build.plural")
local Auth = require("cosmic.agent.auth")
local Markdown = require("cosmic.markdown")
local Net = require("cosmic.net")
local Clock = require("cosmic.clock")
local Poll = require("cosmic.poll")
local Signal = require("cosmic.signal")
local Stream = require("cosmic.stream")
local Url = require("cosmic.url")
local Rand = require("cosmic.rand")
local Sse = require("cosmic.web.sse")
local Web = require("cosmic.web")
local Assets = require("cosmic.web.assets")
local type Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local type Tailscale = require("cosmic.tailscale")
local type Sessions = require("cosmic.agent.sessions")
local Settings = require("cosmic.agent.settings")

local record Serve
  --- What [`Serve.build`] takes.
  record Options
    --- The secret of the URL that `serve` prints: its holder may log in.
    token: string
    --- Passes one JSON line to the rpc child's standard input: true, or
    --- false and why not (the child has ended).
    send: function(line: string): boolean, string
    --- The port the page is served at, which its Origin names.
    port: integer
    --- The kept sessions the page may show.
    library: Serve.Library
    --- The origin the browser opens when it is not this machine's
    --- loopback, as [`Serve.origin`] gives it.
    origin?: string
    --- Whether the session runs.
    started?: function(): boolean
    --- Called after the page sets a setting.
    changed?: function()
    --- The tailnet login whose requests are signed in with no token, as [`Web.tailnet`]
    --- finds it in the headers `tailscale serve` sets on a request at `socket`.
    login?: string
    --- The Unix socket a Serve configuration filed outside serve passes requests to
    --- (a Tailscale Service's); it comes with `login`. Only the daemon and this user
    --- may reach it, or anyone could send the headers.
    socket?: string
    --- The value of the sign-in cookie. Kept from run to run (in settings.db, as
    --- [`Settings.secret`]), a page stays signed in when the server starts again;
    --- nil makes a new one, which signs every page out.
    sid?: string
    --- Where the page's files are read from ([`FILES`]); nil for [`Serve.assets`]. A source
    --- that reads a directory ([`Assets.directory`]) is dynamic: an edit to a file shows at
    --- the next request, and a page open in a browser reloads itself (`/version`).
    assets?: Assets.Source
    --- As in [`Web.TailnetOptions`]: a test's stand-in for the daemon.
    whois?: function(address: string): (Tailscale.WhoIs | false) | (nil, Failure)
    --- Starts a child session of session `parent` and gives it `task` as its first prompt ("" for none): its
    --- session's id, or nil and why. Nil where the page may start none.
    spawn?: function(task: string, parent: integer): integer?, string
    --- Starts child session `id` again, one that is not live (a server that started again ends its children):
    --- true, or false and why. Nil where the page starts none.
    wake?: function(id: integer, parent: integer): boolean, string
  end

  --- What the page reads of the kept sessions: the newest of this
  --- directory, and one by its id. Each is nil and why where it cannot.
  record Library
    list: function(): {Sessions.Summary}?, string
    load: function(id: integer): Sessions.Loaded?, string
    --- Which settings ([`cosmic.agent.settings`]) are set, by name: never their values.
    settings: function(): {string: boolean}?, string
    --- Sets a setting, or lets it go with no value: true, or false and why.
    set: function(name: string, value?: string): boolean, string
    --- The OpenRouter models a session may use, as [`Serve.models`] gives them; nil where none are offered.
    models?: function(): {Json.Value}?, string
    --- Archives session `id`, or unarchives it where `on` is false: true, or false and why. Nil where none may be.
    archive?: function(id: integer, on: boolean): boolean, string
    --- Names session `id` `name` ("" lets its name go): true, or false and why. Nil where none may be.
    rename?: function(id: integer, name: string): boolean, string
  end

  --- What [`Serve.main`] takes.
  record Setup
    --- `cosmic agent rpc ...`, run as the child that holds the session.
    command: {string}
    --- `cosmic agent rpc ... --new`, run for each child session the page starts, with `--parent <id>` after it.
    --- Nil where the page starts none.
    child?: {string}
    port: integer
    --- Writes a line to the person.
    say: function(line: string)
    library: Serve.Library
    --- As in [`Serve.Options`].
    origin?: string
    --- Whether the session has what it needs to start: a credential. Until it has, serve waits,
    --- and the page asks for the key.
    ready: function(): boolean
    --- A Unix socket to serve at, not the port of 127.0.0.1. It is made 0600, so only
    --- this user and root (tailscaled) reach it.
    socket?: string
    --- As in [`Serve.Options`]; it takes a socket and an origin.
    login?: string
    --- As in [`Serve.Options`].
    sid?: string
    --- The address the port is bound at (default 127.0.0.1): 0.0.0.0 in a container whose
    --- port the host publishes, which reaches its address and not its loopback.
    bind?: string
    --- The directory the page's files are read from, in place of the ones the tool carries:
    --- an edit to one shows in the browser at once, with no rebuild or restart.
    assets?: string
    --- Opens the login URL in a browser, where no page has come back [`Serve.OPEN_WAIT_NS`]
    --- after the server is up: so a restart under a page that is open opens no other.
    open?: function(url: string)
  end

  --- A built page.
  record Built
    app: Web.App
    --- Takes one line of the child's standard output.
    feed: function(line: string)
    --- Tells the page that the child ended, and with what text.
    finish: function(why: string)
    --- How many events are kept for a page that loads.
    kept: function(): integer
    --- How many pages are reading the events now, of any live session.
    watchers: function(): integer
    --- Adds a live child session, whose commands go to `send`: what takes its lines. `parent` is the session that
    --- started it and `task` what it was asked first; `close` ends its process, which puts it to sleep.
    lane: function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Serve.Feed
    --- Whether a turn is on in any live session.
    busy: function(): boolean
    --- The root session's id, 0 until its child names it.
    root: function(): integer
  end

  --- What takes the lines of one live child session.
  record Feed
    --- Takes one line of the child's standard output.
    feed: function(line: string)
    --- Tells the page that the child ended, and with what text.
    finish: function(why: string)
    --- The child's session id, 0 until it names it.
    session: function(): integer
  end

  --- The commands a page may send, and whether each takes text.
  COMMANDS: {string: boolean}
  --- The most events kept for a page that loads late.
  KEPT: integer
  --- The most bytes of events kept.
  KEPT_BYTES: integer
  --- The longest event the page is sent whole.
  MAX_EVENT: integer
  --- How long the server stays up after the session ends, so the page reads why.
  LINGER_NS: integer
  --- How long a server that is up waits for a page to come back before it opens one.
  OPEN_WAIT_NS: integer
  --- How long a signal waits for the turn in progress to end before the server stops.
  DRAIN_NS: integer
  --- How long a child session the page starts has to name its session.
  START_NS: integer
  --- Waits while `still()` is true, for at most `limit_ns`: true where it ended, false where the time ran out.
  drain: function(still: function(): boolean, limit_ns: integer): boolean

  --- The source of the page's files: the directory `dir` where given, else the ones the tool
  --- carries, else (a tool that carries none) `cmd/cosmic/static/agent` of the working directory.
  assets: function(dir?: string): Assets.Source

  build: function(options: Serve.Options): Serve.Built
  --- The text of a message's content, its text blocks joined by a blank line: "" where it has none.
  words: function(content?: Json.Value): string
  --- What the root is told when a turn of child session `id` ends: a prompt that names the child and its task,
  --- says how the turn ended, and holds the child's last words (cut to [`Serve.REPORT`] bytes).
  report: function(id: integer, task: string, ok: boolean, trouble: string, words: string): string
  --- The most bytes of a child's last words a report holds.
  REPORT: integer
  --- `html` with each `#123` of its text that `known` takes as a session made a link to that session's page (the
  --- root's is `/`, which `root` names): `<a class="sref" href="/s/123">#123</a>`. Text in a tag, an entity, a
  --- word (`a#1`), code, pre or a link is left as it is.
  link_sessions: function(html: string, known: function(id: integer): boolean, root: integer): string
  --- `line` with an `html` member where it is an assistant's message with words, else as it is.
  with_html: function(line: string): string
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

Serve.COMMANDS = { prompt = true, steer = true, follow_up = true, model = true, abort = false, resume = false }
Serve.KEPT = 2000
Serve.KEPT_BYTES = 8 * 1024 * 1024
Serve.MAX_EVENT = 1024 * 1024
Serve.LINGER_NS = 500 * 1000 * 1000
Serve.OPEN_WAIT_NS = 3 * 1000 * 1000 * 1000
Serve.DRAIN_NS = 10 * 60 * 1000 * 1000 * 1000
Serve.START_NS = 30 * 1000 * 1000 * 1000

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

--- The page's files, by the path each is served at: their name under the
--- page's directory, `cmd/cosmic/static/agent/` (the tool carries them, as
--- [`Assets.embedded`] reads them), and the type each is served with.
--- The service worker, `sw.js`, keeps the page's shell, so the installed app
--- opens (and says the server is gone) when the server is not running. It
--- asks the network first, so a page never runs an old script while the
--- server is up. Events, commands and sessions always go to the network.
local FILES <const>: {{string}} = {
  { "/", "index.html", "text/html; charset=utf-8" },
  { "/app.js", "app.js", "text/javascript; charset=utf-8" },
  { "/app.css", "app.css", "text/css; charset=utf-8" },
  { "/sw.js", "sw.js", "text/javascript; charset=utf-8" },
  { "/manifest.webmanifest", "manifest.webmanifest", "application/manifest+json" },
  { "/icon.svg", "icon.svg", "image/svg+xml" },
  { "/icon-192.png", "icon-192.png", "image/png" },
  { "/icon-512.png", "icon-512.png", "image/png" },
  { "/icon-maskable.png", "icon-maskable.png", "image/png" },
  { "/apple-touch-icon.png", "apple-touch-icon.png", "image/png" },
  { "/editors.html", "editors.html", "text/html; charset=utf-8" },
}

--- The paths a request without the cookie may have: the login, and the
--- manifest and icon, which a browser fetches without credentials.
local OPEN <const>: {string: boolean} = { ["/login"] = true, ["/manifest.webmanifest"] = true, ["/icon.svg"] = true,
  ["/icon-192.png"] = true, ["/icon-512.png"] = true, ["/icon-maskable.png"] = true }

local TOPIC <const> = "agent"
local MAX_COMMAND <const> = 256 * 1024
--- The most pictures to a message, and the bytes of pictures the server keeps for the page.
local record Picture
  media: string
  data: string
end

local MAX_IMAGES <const> = 6
local IMAGE_CACHE <const> = 96 * 1024 * 1024

--- The media type of a picture from its first bytes, or nil where it is none the model takes.
local function sniff_image(bytes: string): string?
  if bytes:sub(1, 3) == "\255\216\255" then return "image/jpeg" end
  if bytes:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png" end
  if bytes:sub(1, 4) == "GIF8" then return "image/gif" end
  if bytes:sub(1, 4) == "RIFF" and bytes:sub(9, 12) == "WEBP" then return "image/webp" end
  return nil
end

--- An event whose line is too long for the page, as a small one that says so.
local function stub(line: string): string
  local object, _ = Json.decode_object(line)
  local kind = if object ~= nil then object["type"] else nil end
  local text, _ = Json.encode({ type = "large", of = if kind is string then kind else "event" end, bytes = #line })
  return text or '{"type":"large"}'
end

--- The directory of the page's files in a checkout.
local DIRECTORY <const> = "cmd/cosmic/static/agent"

function Serve.assets(dir?: string): Assets.Source
  if dir ~= nil then return Assets.directory(dir) end
  local carried = Assets.embedded()
  local found, _ = carried:get("index.html")
  if found ~= nil then return carried end
  return Assets.directory(DIRECTORY)
end

--- A file of the page, as a response of its own type and a cache of none. The page itself,
--- index.html, gets the htmx the binary carries (with its integrity values) where it says
--- `<!--htmx-->`, and `past` (a kept session's view, or nothing) where it says `<!--past-->`.
local function page(source: Assets.Source, name: string, content_type: string, past?: string, live?: integer, theme?: string): Web.Response
  local file, why = source:get(name)
  if file == nil then
    return Web.text("the page's file " .. name .. ": " .. why .. "\n", { status = 500 })
  end
  local data = file.data
  if name == "index.html" then
    local function put(mark: string, with: string)
      local at, stop = data:find(mark, 1, true)
      if at ~= nil and stop ~= nil then data = data:sub(1, at - 1) .. with .. data:sub(stop + 1) end
    end
    put("<!--htmx-->", Html.raw(Htmx.head{ sse = true }))
    put("<!--past-->", past or "")
    -- The theme from the page's cookie, so the first paint has its colors (View.theme names only known ones).
    put('data-theme="github-dark-colorblind"', 'data-theme="' .. View.theme(theme) .. '"')
    if live ~= nil then
      -- A child session's own page: its events and its commands name it, so they reach its child.
      local n = tostring(live)
      put([[hx-headers='{"x-agent-ui": "1"}']], [[hx-headers='{"x-agent-ui": "1", "x-agent-session": "]] .. n .. [["}' data-session="]] .. n .. '"')
      put('sse-connect="/ui/events"', 'sse-connect="/ui/events?s=' .. n .. '"')
    end
  end
  return Web.text(data, { headers = { ["content-type"] = content_type, ["cache-control"] = "no-store" } })
end

--- What the page's files are now, as one text, so a page open in a browser knows an edit was
--- made: "" where the source is no directory, which no edit changes.
local function version(source: Assets.Source): string
  if not source:dynamic() then return "" end
  local parts: mut {string} = {}
  for _, one in ipairs(FILES) do
    local file, _ = source:get(one[2] or "")
    parts[#parts + 1] = if file ~= nil then file.sha256 else "-" end
  end
  return Hash.hex_sha256(table.concat(parts, ","))
end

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

Serve.REPORT = 8000

--- The elements whose text is never linked: code, a link already, and what is not text.
local UNLINKED <const>: {string: boolean} = { code = true, pre = true, a = true, textarea = true, script = true,
  style = true, kbd = true }

function Serve.link_sessions(html: string, known: function(id: integer): boolean, root: integer): string
  if html:find("#", 1, true) == nil then return html end
  local out: mut {string} = {}
  local skip = 0
  local function text(t: string): string
    if skip > 0 or t:find("#", 1, true) == nil then return t end
    return (t:gsub("()#(%d+)()", function(at: integer, digits: string, after: integer): string
      local before = if at > 1 then t:sub(at - 1, at - 1) else "" end
      local following = t:sub(after, after)
      local id = math.tointeger(tonumber(digits))
      if before:match("[%w&#/;_]") ~= nil or following:match("[%w_]") ~= nil or id == nil or not known(id) then
        return "#" .. digits
      end
      local href = if id == root then "/" else "/s/" .. digits end
      return '<a class="sref" href="' .. href .. '">#' .. digits .. "</a>"
    end))
  end
  local at = 1
  while at <= #html do
    local open, close = html:find("<[^>]*>", at)
    if open == nil or close == nil then
      out[#out + 1] = text(html:sub(at))
      break
    end
    out[#out + 1] = text(html:sub(at, open - 1))
    local tag = html:sub(open, close)
    local ending, name = tag:match("^<(/?)([%w]+)")
    if name ~= nil and UNLINKED[name:lower()] == true and tag:sub(-2) ~= "/>" then
      skip = if ending == "/" then math.max(0, skip - 1) else skip + 1 end
    end
    out[#out + 1] = tag
    at = close + 1
  end
  return table.concat(out)
end

function Serve.report(id: integer, task: string, ok: boolean, trouble: string, words: string): string
  local name = task:gsub("%s+", " ")
  if #name > 80 then name = View.cut(name, 77) .. "..." end
  local head = "[child #" .. tostring(id) .. (if name ~= "" then " · " .. name else "" end) .. "] "
  local why = if trouble ~= "" then trouble else "it failed" end
  local how = if ok then "finished its turn." else "ended its turn early: " .. why .. "." end
  if words == "" then return head .. how .. " It said nothing." end
  local said = words
  if #said > Serve.REPORT then
    said = View.cut(said, Serve.REPORT) .. "\n\n(cut; Host.history reads the rest)"
  end
  return head .. how .. " Its last words:\n\n" .. said
end

function Serve.words(content?: Json.Value): string
  if content == nil then return "" end
  if content is string then return content end
  local blocks = Json.array_of(content)
  if blocks == nil then return "" end
  local out: mut {string} = {}
  for _, one in ipairs(blocks) do
    local block = Json.object_of(one)
    if block ~= nil and block["type"] == "text" then
      local text = Json.string_of(block["text"])
      if text ~= nil and text ~= "" then out[#out + 1] = text end
    end
  end
  return table.concat(out, "\n\n")
end

--- The HTML of an assistant's message, or nil for any other message or one with no words.
local function message_html(m?: Json.Value): string?
  local message = Json.object_of(m)
  if message == nil or message["role"] ~= "assistant" then return nil end
  local words = Serve.words(message["content"])
  if words == "" then return nil end
  return Html.raw(Markdown.html(words))
end

function Serve.with_html(line: string): string
  local object, _ = Json.decode_object(line)
  if object == nil or object["type"] ~= "message" or object["html"] ~= nil then return line end
  local html = message_html(object["message"])
  if html == nil then return line end
  local quoted, _ = Json.encode(html)
  local body = line:match("^%s*(.*)}%s*$")
  if quoted == nil or body == nil then return line end
  return body .. ',"html":' .. quoted .. "}"
end

function Serve.build(options: Serve.Options): Serve.Built
  local hub = Sse.new_hub{ replay = Serve.KEPT, queue = Serve.KEPT, max_event_bytes = Serve.MAX_EVENT }
  local sid = options.sid or random_text()
  -- Cookies of a host do not part by port, so the port names this server's cookie:
  -- two servers on one machine keep apart, and one does not take the other's sid.
  local cookie = "agent_serve_" .. tostring(options.port)
  local origin = "http://127.0.0.1:" .. tostring(options.port)
  local origin_name = "http://localhost:" .. tostring(options.port)
  local public = options.origin
  local hosts: mut {string} = { "127.0.0.1", "localhost" }
  local secure = false
  if public ~= nil then
    local parts = assert(Url.parse(public))
    hosts[#hosts + 1] = parts.host
    secure = parts.scheme == "https"
  end
  local kept: mut {Sse.Event} = {}
  local sizes: mut {integer} = {}
  local total = 0
  local seq = 0
  local ended = false

  local function keep(ev: Sse.Event)
    local size = #(ev.data or "")
    kept[#kept + 1] = ev
    sizes[#sizes + 1] = size
    total = total + size
    while #kept > Serve.KEPT or total > Serve.KEPT_BYTES do
      table.remove(kept, 1)
      total = total - (table.remove(sizes, 1) or 0)
    end
  end

  -- The page's own events: HTML fragments (build.agent_view) of the same lines, kept the same way, one lane a
  -- live session. The first lane is the root session, which the command line started; each other is a child.
  local record Lane
    view: View.State
    kept: mut {Sse.Event}
    sizes: mut {integer}
    mut total: integer
    mut seq: integer
    topic: string
    send: function(line: string): boolean, string
    mut ended: boolean
    parent: integer
    task: string
    --- What the session is called ([`Sessions.rename`]): "" for no name.
    mut name: string
    close?: function()
  end
  local lanes: mut {Lane} = {}
  -- How many lanes were made: each lane's topic is its own number, never reused, as an ended child leaves `lanes`.
  local made_lanes = 0
  local function new_lane(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Lane
    made_lanes = made_lanes + 1
    local lane: Lane = { view = View.new(), kept = {}, sizes = {}, total = 0, seq = 0,
      topic = if made_lanes == 1 then "ui" else "ui:" .. tostring(made_lanes) end, send = send, ended = false,
      parent = parent, task = task, name = "", close = close }
    lanes[#lanes + 1] = lane
    return lane
  end
  local root = new_lane(options.send, 0, "")

  -- The ids of the sessions a page may link to: the live ones and the kept ones of this directory, read again at
  -- most once a second.
  local known_ids: {integer: boolean} = {}
  local known_at = -1
  local function known(id: integer): boolean
    local now = Clock.monotonic_ns()
    if known_at < 0 or now - known_at > 1000 * 1000 * 1000 then
      local ids: mut {integer: boolean} = {}
      local list, _ = options.library.list()
      for _, one in ipairs(list or {}) do ids[one.id] = true end
      known_ids, known_at = ids, now
    end
    if known_ids[id] == true then return true end
    for _, lane in ipairs(lanes) do
      if lane.view.session == id then return true end
    end
    return false
  end

  local function ui_publish(lane: Lane, out: View.Out)
    lane.seq = lane.seq + 1
    local data = if out.event == "log" then Serve.link_sessions(out.data, known, root.view.session) else out.data end
    if #data > Serve.MAX_EVENT then
      data = '<div class="note">(a part of ' .. tostring(#data // 1024) .. ' KiB was too long to show)</div>'
    end
    local ev: Sse.Event = { id = tostring(lane.seq), event = out.event, data = data }
    if out.keep then
      local kept_events, kept_sizes = lane.kept, lane.sizes
      kept_events[#kept_events + 1] = ev
      kept_sizes[#kept_sizes + 1] = #data
      lane.total = lane.total + #data
      while #kept_events > Serve.KEPT or lane.total > Serve.KEPT_BYTES do
        table.remove(kept_events, 1)
        lane.total = lane.total - (table.remove(kept_sizes, 1) or 0)
      end
    end
    hub:publish(lane.topic, ev)
  end

  --- Shows a lane's header: its session, its name, and its parent where it has one.
  local function header(lane: Lane)
    local id = lane.view.session
    if id <= 0 then return end
    local text = "session " .. tostring(id)
    if lane.name ~= "" then text = text .. " · " .. lane.name end
    if lane.parent ~= 0 then text = text .. " · child of #" .. tostring(lane.parent) end
    ui_publish(lane, { event = "log", keep = true, data = '<span id="session" hx-swap-oob="true">' ..
        View.escape(text) .. "</span>" })
  end

  local function ui_feed(lane: Lane, line: string)
    local before = lane.view.session
    for _, out in ipairs(View.render(lane.view, line)) do ui_publish(lane, out) end
    if line:find('"session"', 1, true) == nil and line:find('"name"', 1, true) == nil then
      return
    end
    local object, _ = Json.decode_object(line)
    local kind = if object ~= nil then object["type"] else nil end
    if object ~= nil and kind == "name" then
      local given = object["name"]
      lane.name = if given is string then given else "" end
      header(lane)
    elseif kind == "session" and lane.view.session > 0 then
      if before == 0 then
        -- A session that starts again has the name it was given before.
        local list, _ = options.library.list()
        for _, one in ipairs(list or {}) do
          if one.id == lane.view.session and one.name ~= nil then lane.name = assert(one.name) end
        end
      end
      if lane.name ~= "" or lane.parent ~= 0 then header(lane) end
    end
  end

  --- What a session is called in the palette: its name, else what it was asked first.
  local function called(name?: string, first: string): string
    if name ~= nil and name ~= "" then return name end
    return first
  end

  --- The live session of id `n`; nil where none is.
  local function live(n: integer): Lane?
    if n <= 0 then return nil end
    for _, lane in ipairs(lanes) do
      if lane.view.session == n then return lane end
    end
    return nil
  end

  --- The live session a request is for: the one its `x-agent-session` header or `s` query names, else the
  --- root. Nil where it names one that is not live.
  local function lane_of(req: Web.Request): Lane?
    local given = req:header("x-agent-session")
    if given == nil then
      local query, _ = req:query()
      if query ~= nil then given = Url.query_first(query, "s") end
    end
    if given == nil or given == "" then return root end
    local n = if given:match("^%d+$") then math.tointeger(tonumber(given)) else nil end
    if n == nil then return nil end
    if n == root.view.session then return root end
    return live(n)
  end

  --- A lane's line of the page's tree of live sessions: its state, in words.
  local function state_of(lane: Lane): string
    if lane.ended then return "ended" end
    if lane.view.busy then return "working" end
    if lane.view.session == 0 then return "starting" end
    return "idle"
  end

  --- The root's children that are kept but not live, newest first, by id, with their first prompt.
  local function asleep(): {Sessions.Summary}
    local out: mut {Sessions.Summary} = {}
    local id = root.view.session
    if id == 0 then return out end
    local list, _ = options.library.list()
    for _, one in ipairs(list or {}) do
      if one.parent == id and live(one.id) == nil and one.archived ~= true then
        out[#out + 1] = one
      end
    end
    return out
  end

  --- As [`lane_of`], but a child of the root that is asleep (a server that started again under an open page) is
  --- started again first, so its open page goes on.
  local function lane_for(req: Web.Request): Lane?
    local lane = lane_of(req)
    if lane ~= nil then return lane end
    local wake = options.wake
    if wake == nil then return nil end
    local given = req:header("x-agent-session")
    if given == nil then
      local query, _ = req:query()
      if query ~= nil then given = Url.query_first(query, "s") end
    end
    if given == nil or given:match("^%d+$") == nil then return nil end
    local n = math.tointeger(tonumber(given))
    if n == nil then return nil end
    -- A server that just started knows its root's children once the root names its session: a page that comes
    -- back at once (its events, after a restart) waits for that, as a 404 would end its event stream for good.
    local waited = 0
    while root.view.session == 0 and not root.ended and waited < Serve.START_NS do
      local _, _ = Clock.sleep(50 * 1000 * 1000)
      waited = waited + 50 * 1000 * 1000
    end
    for _, one in ipairs(asleep()) do
      if one.id == n then
        local ok, _ = wake(n, root.view.session)
        if ok then return live(n) end
        return nil
      end
    end
    return nil
  end

  local function publish(data: string, kept_too?: boolean)
    seq = seq + 1
    local ev: Sse.Event = { id = tostring(seq), event = "agent", data = data }
    if kept_too ~= false then keep(ev) end
    hub:publish(TOPIC, ev)
  end

  local function signed_in(req: Web.Request): boolean
    local login = options.login
    if login ~= nil then
      local who = Web.who(req).tailnet
      if who ~= nil and Hash.equal(who.login_name, login) then return true end
    end
    local jar = Cookies.parse(req:header("cookie"))
    local given = jar[cookie]
    return given ~= nil and Hash.equal(given, sid)
  end

  local function guard(inner: Web.Handler): Web.Handler
    return function(req: Web.Request): Web.Response
      if OPEN[req.path] == true or signed_in(req) then return inner(req) end
      return Web.text("this page is for the URL that `cosmic agent serve` printed\n", { status = 401 })
    end
  end

  local function from_page(req: Web.Request): boolean
    if req:header("x-agent-ui") ~= "1" then return false end
    local from = req:header("origin")
    return from ~= nil and (from == origin or from == origin_name or from == public)
  end

  --- The page's theme, from its cookie (the browser's choice, not the server's).
  local function theme_of(req: Web.Request): string
    return View.theme(Cookies.parse(req:header("cookie"))["agent_theme"])
  end

  local function ui_html(body: string): Web.Response
    return Web.html(Html.trust(body), { headers = { ["cache-control"] = "no-store" } })
  end

  --- An error as a notice in the page's #notice, which htmx swaps in place of the target.
  local function ui_fail(why: string): Web.Response
    local res = ui_html(View.notice(why))
    local ok, _ = Htmx.apply(res, { retarget = "#notice", reswap = "innerHTML" })
    if not ok then return Web.text(why .. "\n", { status = 422 }) end
    return res
  end

  local function ui_form(req: Web.Request): Url.Query?
    local body, _ = req:text()
    if body == nil or #body > MAX_COMMAND then return nil end
    local form, _ = Url.decode_query(body)
    return form
  end

  -- The pictures of the page, by the SHA-256 of their bytes: what the composer uploaded, and what a kept session holds
  -- (the page asks for it by the sha its events carry). The oldest go when the cache is over IMAGE_CACHE bytes.
  local pictures: mut {string: Picture} = {}
  local picture_order: mut {string} = {}
  local picture_bytes = 0
  local function remember_picture(media: string, data: string): string
    local sha = Hash.hex_sha256(data)
    if pictures[sha] == nil then
      pictures[sha] = { media = media, data = data }
      picture_order[#picture_order + 1] = sha
      picture_bytes = picture_bytes + #data
      while picture_bytes > IMAGE_CACHE and #picture_order > 1 do
        local old = table.remove(picture_order, 1)
        local gone = if old ~= nil then pictures[old] else nil end
        if old ~= nil and gone ~= nil then
          picture_bytes = picture_bytes - #gone.data
          pictures[old] = nil
        end
      end
    end
    return sha
  end

  --- The images of a kept session's messages, put in the cache (so the page can ask for them).
  local function remember_pictures(messages: {Json.Value})
    for _, m in ipairs(messages) do
      local message = Json.object_of(m)
      local blocks = if message ~= nil then Json.array_of(message["content"]) else nil end
      for _, b in ipairs(blocks or {}) do
        local block = Json.object_of(b)
        local source = if block ~= nil then Json.object_of(block["source"]) else nil end
        local media = if source ~= nil then Json.string_of(source["media_type"]) else nil end
        local data = if source ~= nil then Json.string_of(source["data"]) else nil end
        if block ~= nil and block["type"] == "image" and media ~= nil and data ~= nil then
          local _ = remember_picture(media, (Codec.unbase64(data)) or "")
        end
      end
    end
  end

  local function ui_send(lane: Lane, kind: string, text?: string, images?: {Json.Value}): Web.Response
    local line = if text == nil then Json.encode({ type = kind })
      elseif images ~= nil and #images > 0 then Json.encode({ type = kind, text = text, images = Json.array(images) })
      else Json.encode({ type = kind, text = text }) end
    local ok, trouble = lane.send(assert(line))
    if not ok then return ui_fail("the session: " .. trouble) end
    return Web.empty(204)
  end

  local function ui_settings(text: string): Web.Response
    local set, why = options.library.settings()
    if set == nil then return ui_fail("the settings: " .. why) end
    local names: mut {string} = {}
    for name in pairs(Settings.NAMES) do names[#names + 1] = name end
    table.sort(names)
    local items: mut {View.Setting} = {}
    for _, name in ipairs(names) do
      items[#items + 1] = { name = name, about = Settings.NAMES[name] or "", set = set[name] == true }
    end
    local note = text
    if note == "" and options.started ~= nil and not options.started() then
      note = "The session starts once the API key is set."
    end
    return ui_html(View.settings(items, note))
  end

  --- A kept session as the page shows it, read only, by its id as the URL gives it.
  local function past_view(given: string): string?, string
    local id = if given:match("^%d+$") then math.tointeger(tonumber(given)) else nil end
    if id == nil then return nil, "a session's id is a number" end
    local loaded, why = options.library.load(id)
    if loaded == nil then return nil, why end
    remember_pictures(loaded.messages)
    local html: mut {Json.Value} = {}
    for i, m in ipairs(loaded.messages) do html[i] = message_html(m) or "" end
    return Serve.link_sessions(View.past(id, loaded.model, loaded.messages, html), known, root.view.session), ""
  end

  --- Every session as the list and detail views show it: the live tree, the root's sleeping children, then the kept ones.
  local function session_rows(archived_too: boolean, here: integer): {View.Row}
    local out: mut {View.Row} = {}
    local list, _ = options.library.list()
    local by: mut {integer: Sessions.Summary} = {}
    for _, one in ipairs(list or {}) do by[one.id] = one end
    local seen: mut {integer: boolean} = {}
    local can_archive = options.library.archive ~= nil
    for _, lane in ipairs(lanes) do
      local id = lane.view.session
      if id > 0 then
        local k = by[id]
        seen[id] = true
        out[#out + 1] = { id = id, title = called(lane.name, if k ~= nil then k.first else "" end), kind = "live", state = state_of(lane),
          started = if k ~= nil then k.started else "" end, model = lane.view.model, messages = if k ~= nil then k.messages else 0 end,
          cost = if k ~= nil then k.cost else 0 end, context = if k ~= nil then k.context else 0 end, first = if k ~= nil then k.first else "" end,
          parent = if k ~= nil then k.parent else nil end, can_continue = false, can_archive = false, here = id == here }
      end
    end
    for _, one in ipairs(list or {}) do
      if seen[one.id] == nil and (archived_too or one.archived ~= true) then
        local kind = if one.archived == true then "archived" elseif one.parent ~= nil and one.parent == root.view.session then "asleep" else "" end
        out[#out + 1] = { id = one.id, title = called(one.name, one.first), kind = kind, state = "", started = one.started, model = one.model,
          messages = one.messages, cost = one.cost, context = one.context, first = one.first, parent = one.parent,
          can_continue = options.wake ~= nil, can_archive = can_archive, here = false }
      end
    end
    return out
  end

  --- What the palette offers now, in the order it shows it; the search is View.palette's.
  --- The session a request's page shows: the id of its URL (`/s/<id>`, as htmx's HX-Current-URL names it), else
  --- its live session's.
  local function viewing(req: Web.Request, lane: Lane): integer
    local current = req:header("hx-current-url") or ""
    local id = current:match("^https?://[^/]+/s/(%d+)") or current:match("^/s/(%d+)")
    local n = if id ~= nil then math.tointeger(tonumber(id)) else nil end
    return n or lane.view.session
  end

  local function palette_items(req: Web.Request, q: string, lane: Lane, theme: string): {View.Item}
    local view = lane.view
    local items: mut {View.Item} = {}
    if view.busy then
      items[#items + 1] = { group = "Turn", label = "Stop the turn", words = "abort cancel", method = "post", cmd = "stop" }
    end
    if view.unfinished then
      items[#items + 1] = { group = "Turn", label = "Finish the interrupted turn", words = "resume continue", method = "post", cmd = "resume" }
    end
    local wait = if view.busy then "after the turn ends" else "" end
    local free = q:match("^%s*model%s+(%S+)%s*$")
    if free ~= nil then
      items[#items + 1] = { group = "Model", label = "Use model " .. free, hint = wait, words = "model", method = "post", cmd = "model", arg = free, disabled = view.busy }
    end
    -- The model picker: "model " scopes the palette to these rows. The short list (build/agent_models.tl)
    -- is always offered; OpenRouter's whole list only to a search inside the scope. Its reply tells what
    -- each model costs and holds, and which curated ids it does not know.
    local picking = q:match("^%s*model%s") ~= nil
    local searching = q:match("^%s*model%s+%S") ~= nil
    local offered: mut {string: {string: Json.Value}} = {}
    local listed = false
    local models = options.library.models
    if models ~= nil and picking then
      local list, _ = models()
      for _, one in ipairs(list or {}) do
        local m = Json.object_of(one)
        local id = if m ~= nil then Json.string_of(m["id"]) else nil end
        if m ~= nil and id ~= nil then offered[id] = m end
        listed = true
      end
    end
    local function detail(m?: {string: Json.Value}): {string}
      if m == nil then return {} end
      local out: mut {string} = {}
      local prompt = Json.number_of(m["prompt"])
      if prompt ~= nil then out[#out + 1] = string.format("$%.2f/$%.2f per M", prompt, Json.number_of(m["completion"]) or 0) end
      local context = Json.number_of(m["context"])
      if context ~= nil then out[#out + 1] = string.format("%dk ctx", math.floor(context / 1000)) end
      return out
    end
    local settings, _ = options.library.settings()
    local keyed = settings ~= nil and settings["OPENROUTER_API_KEY"] == true
    local shown_ids: mut {string: boolean} = {}
    for _, row in ipairs(Models.ROWS) do
      shown_ids[row.id] = true
      local current = view.model == row.id or (not row.routed and view.model:find(row.id, 1, true) ~= nil)
      local cols: mut {string} = { row.id }
      local entry = offered[row.id]
      for _, c in ipairs(detail(entry)) do cols[#cols + 1] = c end
      local why = ""
      if row.routed and not keyed then
        why = "needs OPENROUTER_API_KEY"
      elseif row.routed and listed and entry == nil then
        why = "not on OpenRouter"
      end
      items[#items + 1] = { group = "Model", label = Models.label(row), hint = if current then "current" elseif why ~= "" then why else wait end,
        cols = cols, words = row.id .. " " .. row.vendor .. " " .. row.tier .. " switch use" .. (if row.routed then " openrouter" else "" end),
        method = "post", cmd = "model", arg = row.id, disabled = view.busy or why ~= "" }
    end
    if picking and searching then
      local ids: mut {string} = {}
      for id in pairs(offered) do ids[#ids + 1] = id end
      table.sort(ids)
      for _, id in ipairs(ids) do
        local m = offered[id]!
        if shown_ids[id] == nil then
          items[#items + 1] = { group = "Model", label = "Model: " .. id, hint = if id == view.model then "current" else "" end,
            cols = detail(m), words = (Json.string_of(m["name"]) or "") .. " openrouter", method = "post", cmd = "model", arg = id,
            disabled = view.busy or not keyed }
        end
      end
    elseif picking and not searching then
      items[#items + 1] = { group = "Model", label = "More: type to search every OpenRouter model, or a vendor/name id",
        words = "all list", method = "post", cmd = "", disabled = true }
    end
    local working = 0
    for i, one in ipairs(lanes) do
      if i > 1 and one.view.busy and not one.ended then working = working + 1 end
    end
    if working > 0 then
      items[#items + 1] = { group = "Live", label = "Stop every child's turn", hint = tostring(working) .. " working",
        words = "abort cancel children all", method = "post", cmd = "stop-children" }
    end
    if lane ~= root and not lane.ended and lane.close ~= nil then
      items[#items + 1] = { group = "Live", label = "Put this child to sleep", hint = "ends its process; it wakes when opened",
        words = "close end quit sleep free memory", method = "post", cmd = "sleep" }
    end
    -- What the page shows: the session of its URL (a kept one's, or a live child's), else the root.
    local sessions, _ = options.library.list()
    local shown_id = viewing(req, lane)
    local shown: Sessions.Summary? = nil
    for _, one in ipairs(sessions or {}) do
      if one.id == shown_id then shown = one end
    end
    if shown ~= nil and shown_id ~= root.view.session then
      local name = "session #" .. tostring(shown_id)
      if live(shown_id) == nil and options.wake ~= nil then
        local was = if shown.archived == true then "archived" else "" end
        items[#items + 1] = { group = "Session", label = "Continue " .. name, hint = was,
          words = "resume go on live start wake", method = "post", cmd = "continue", arg = tostring(shown_id) }
      end
      if options.library.archive ~= nil then
        if shown.archived == true then
          items[#items + 1] = { group = "Session", label = "Unarchive " .. name, words = "restore archived", method = "post",
            cmd = "unarchive", arg = tostring(shown_id) }
        else
          items[#items + 1] = { group = "Session", label = "Archive " .. name, hint = "hides it from search",
            words = "hide put away", method = "post", cmd = "archive", arg = tostring(shown_id) }
        end
      end
    end
    -- The tree of live sessions: the root, then each child.
    for i, one in ipairs(lanes) do
      local id = one.view.session
      if id > 0 then
        local name = if i == 1 then ("Root #" .. tostring(id) .. (if one.name ~= "" then " " .. one.name else "" end))
          else "  Child #" .. tostring(id) .. " " .. called(one.name, one.task) end
        items[#items + 1] = { group = "Live", label = name, hint = state_of(one) .. (if one == lane then " · here" else "" end),
          words = "live tree session go switch " .. (if i == 1 then "root" else "child" end), method = "get",
          url = "/ui/go/" .. tostring(id), target = "#past" }
      end
    end
    for _, one in ipairs(asleep()) do
      items[#items + 1] = { group = "Live", label = "  Child #" .. tostring(one.id) .. " " .. called(one.name, one.first), hint = "asleep",
        words = "live tree session go switch child wake", method = "get", url = "/ui/go/" .. tostring(one.id), target = "#past" }
    end
    -- An archived session is found only by a search that says so.
    local archived_too = q:lower():find("archiv", 1, true) ~= nil
    for _, one in ipairs(sessions or {}) do
      if live(one.id) == nil and (one.parent == nil or one.parent ~= root.view.session) and
          (one.archived ~= true or archived_too) then
        items[#items + 1] = { group = "Session", label = "#" .. tostring(one.id) .. " " .. called(one.name, if one.first ~= "" then one.first else "(no prompt)" end) ..
            (if one.archived == true then " (archived)" else "" end),
          hint = one.started, words = "open switch session read " .. one.model, method = "get", url = "/s/" .. tostring(one.id), target = "#past", push = "/s/" .. tostring(one.id) }
      end
    end
    items[#items + 1] = { group = "View", label = "All sessions", hint = "list", words = "sessions list history browse all", method = "get",
      url = "/ui/sessions", target = "#past", push = "/list" }
    items[#items + 1] = { group = "Settings", label = "Settings", words = "api key openrouter credentials", method = "get", url = "/ui/settings", target = "#settings-body" }
    for _, t in ipairs(View.theme_items(theme)) do items[#items + 1] = t end
    -- Last, so that Enter on a search that names something else does that: a child with the search as its task.
    local task = q:match("^%s*(.-)%s*$") or ""
    local new_name = task:match("^[Rr]ename%s+(.-)$")
    if options.library.rename ~= nil and shown_id > 0 and new_name ~= nil and new_name ~= "" then
      items[#items + 1] = { group = "Session", label = "Rename session #" .. tostring(shown_id) .. " to " .. new_name,
        words = "rename name call title", method = "post", cmd = "rename", arg = tostring(shown_id) .. " " .. new_name }
    end
    if options.spawn ~= nil and #task >= 3 and root.view.session > 0 then
      items[#items + 1] = { group = "New", label = "New child: " .. task, hint = "under #" .. tostring(root.view.session),
        words = "new child session task spawn start", method = "post", cmd = "child", arg = task }
    end
    return items
  end

  local files = options.assets or Serve.assets()
  local routes: mut {Web.Route} = {
    Web.get("/login", function(req: Web.Request): Web.Response
      local query, why = req:query()
      if query == nil then return Web.text(tostring(why) .. "\n", { status = 400 }) end
      local given = Url.query_first(query, "token")
      if given == nil or not Hash.equal(given, options.token) then
        return Web.text("not the token that `cosmic agent serve` printed\n", { status = 403 })
      end
      local res = Web.redirect("/")
      local ok, trouble = Cookies.set(res, cookie, sid, { http_only = true, secure = secure, same_site = "Strict", path = "/" })
      if not ok then return Web.text(tostring(trouble) .. "\n", { status = 500 }) end
      return res
    end),
    Web.get("/version", function(_req: Web.Request): Web.Response
      return Web.text(version(files), { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.get("/sessions", function(_req: Web.Request): Web.Response
      local list, why = options.library.list()
      if list == nil then return Web.text("the sessions: " .. why .. "\n", { status = 500 }) end
      local out: mut {Json.Value} = {}
      for i, one in ipairs(list) do
        out[i] = { id = one.id, started = one.started, model = one.model, messages = one.messages,
          first = one.first, cost = one.cost, context = one.context }
      end
      return Web.json(Json.array(out), { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.get("/sessions/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local id = if given:match("^%d+$") then math.tointeger(tonumber(given)) else nil end
      if id == nil then
        return Web.text("a session's id is a number\n", { status = 404 })
      end
      local loaded, why = options.library.load(id)
      if loaded == nil then return Web.text(why .. "\n", { status = 404 }) end
      local html: mut {Json.Value} = {}
      for i, m in ipairs(loaded.messages) do html[i] = message_html(m) or "" end
      return Web.json({ id = id, model = loaded.model, ended = loaded.ended, messages = Json.array(loaded.messages),
        html = Json.array(html) },
        { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.get("/settings", function(_req: Web.Request): Web.Response
      local set, why = options.library.settings()
      if set == nil then return Web.text("the settings: " .. why .. "\n", { status = 500 }) end
      local names: mut {string} = {}
      for name in pairs(Settings.NAMES) do names[#names + 1] = name end
      table.sort(names)
      local out: mut {Json.Value} = {}
      for _, name in ipairs(names) do
        out[#out + 1] = { name = name, about = Settings.NAMES[name] or "", set = set[name] == true }
      end
      local started = options.started
      return Web.json({ settings = Json.array(out), started = started == nil or started() },
        { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.get("/models", function(_req: Web.Request): Web.Response
      local models = options.library.models
      if models == nil then return Web.json({ models = Json.array({}) }) end
      local list, why = models()
      if list == nil then return Web.text(why .. "\n", { status = 502 }) end
      return Web.json({ models = Json.array(list) }, { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.post("/settings", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a setting comes from the page\n", { status = 403 })
      end
      local body, why = req:text()
      if body == nil then return Web.text(tostring(why) .. "\n", { status = 400 }) end
      if #body > Settings.MAX_VALUE * 2 then
        return Web.text("that setting is too long\n", { status = 413 })
      end
      local given, bad = Json.decode_object(body)
      if given == nil then
        return Web.text("not a JSON object: " .. tostring(bad) .. "\n", { status = 400 })
      end
      local name, value = given["name"], given["value"]
      if not name is string or Settings.NAMES[name] == nil then
        return Web.text("name is a setting's name\n", { status = 400 })
      end
      if value ~= nil and value ~= Json.null and not value is string then
        return Web.text("value is text, or null to let it go\n", { status = 400 })
      end
      local ok, trouble = options.library.set(name, if value is string then value else nil end)
      if not ok then return Web.text(trouble .. "\n", { status = 400 }) end
      local changed = options.changed
      if changed ~= nil then changed() end
      return Web.empty(204)
    end),
    Web.get("/events", function(req: Web.Request): Web.Response
      local after = Sse.last_event_id(req)
      -- A page that loads fresh is given all that is kept, and joins the hub
      -- in the same step, so that nothing is between.
      local initial: {Sse.Event} = {}
      if after == nil then
        local copy: mut {Sse.Event} = {}
        for i, ev in ipairs(kept) do copy[i] = ev end
        initial = copy
      end
      local sub, why = hub:subscribe({ TOPIC }, { after = after })
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 1000, initial = initial })
    end),
    Web.post("/command", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a command comes from the page\n", { status = 403 })
      end
      local body, why = req:text()
      if body == nil then return Web.text(tostring(why) .. "\n", { status = 400 }) end
      if #body > MAX_COMMAND then
        return Web.text("that command is too long\n", { status = 413 })
      end
      local command, bad = Json.decode_object(body)
      if command == nil then
        return Web.text("not a JSON object: " .. tostring(bad) .. "\n", { status = 400 })
      end
      local kind, text = command["type"], command["text"]
      if not kind is string or Serve.COMMANDS[kind] == nil then
        return Web.text("type is prompt, steer, follow_up, model, abort or resume\n", { status = 400 })
      end
      local line: string?
      if Serve.COMMANDS[kind] == true then
        if not text is string then return Web.text(kind .. " takes text\n", { status = 400 }) end
        if text:match("^%s*$") then return Web.text(kind .. " takes text\n", { status = 400 }) end
        line = Json.encode({ type = kind, text = text })
      else
        line = Json.encode({ type = kind })
      end
      local ok, trouble = options.send(assert(line))
      if not ok then
        return Web.text("the session: " .. trouble .. "\n", { status = 503 })
      end
      return Web.empty(204)
    end),
    Web.get("/ui/events", function(req: Web.Request): Web.Response
      local after = Sse.last_event_id(req)
      local initial: {Sse.Event} = {}
      local lane = lane_for(req)
      if lane == nil then return Web.text("no such live session\n", { status = 404 }) end
      -- An id past the lane's last is a server's that ran before this one (or a lane's that ended): the page
      -- starts again from what is kept, or it would skip this server's first events.
      local last = if after ~= nil then math.tointeger(tonumber(after)) else nil end
      if last ~= nil and last > lane.seq then after = nil end
      if after == nil then
        local copy: mut {Sse.Event} = { { event = "log", data = View.clear() } }
        for _, ev in ipairs(lane.kept) do copy[#copy + 1] = ev end
        initial = copy
      end
      local sub, why = hub:subscribe({ lane.topic }, { after = after })
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 1000, initial = initial })
    end),
    Web.post("/ui/send", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a command comes from the page\n", { status = 403 })
      end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local text = Url.query_first(form, "text") or ""
      local shas = Url.query_all(form, "image")
      if text:match("^%s*$") and #shas == 0 then return Web.empty(204) end
      if #text > MAX_COMMAND then return ui_fail("that command is too long") end
      if #shas > MAX_IMAGES then
        return ui_fail("at most " .. plural.count(MAX_IMAGES, "picture") .. " to a message")
      end
      local images: mut {Json.Value} = {}
      for _, sha in ipairs(shas) do
        local held = pictures[sha]
        if held == nil then return ui_fail("a picture is gone from the server: add it again") end
        images[#images + 1] = { media_type = held.media, data = Codec.base64(held.data) }
      end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, if lane.view.busy then "steer" else "prompt" end, text, images)
    end),
    -- A picture for the composer: its bytes as the body, its type from its first bytes. The answer is its sha, which the page makes a chip of.
    Web.post("/ui/image", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a picture comes from the page\n", { status = 403 })
      end
      local body, _ = req:bytes()
      if body == nil or #body == 0 then return Web.text("no picture came\n", { status = 400 }) end
      local media = sniff_image(body)
      if media == nil then
        return Web.text("that is not a jpeg, png, gif or webp picture\n", { status = 415 })
      end
      local sha = remember_picture(media, body)
      return Web.text(sha, { headers = { ["cache-control"] = "no-store" } })
    end),
    Web.get("/ui/img/:sha", function(req: Web.Request): Web.Response
      local sha = req.params["sha"] or ""
      local held = pictures[sha]
      if held == nil then
        -- A kept session's picture, after the server started again: read it from the session the page names.
        local query, _ = req:query()
        local given = if query ~= nil then Url.query_first(query, "s") else nil end
        local id = if given ~= nil and given:match("^%d+$") ~= nil then math.tointeger(tonumber(given)) else nil end
        if id ~= nil then
          local loaded, _ = options.library.load(id)
          if loaded ~= nil then remember_pictures(loaded.messages) end
          held = pictures[sha]
        end
      end
      if held == nil then return Web.text("no such picture\n", { status = 404 }) end
      return Web.text(held.data, { headers = { ["content-type"] = held.media, ["cache-control"] = "private, max-age=86400, immutable" } })
    end),
    Web.post("/ui/stop", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a command comes from the page\n", { status = 403 })
      end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "abort")
    end),
    Web.post("/ui/resume", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a command comes from the page\n", { status = 403 })
      end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "resume")
    end),
    Web.post("/ui/do", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a command comes from the page\n", { status = 403 })
      end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local cmd, given = Url.query_first(form, "cmd") or "", Url.query_first(form, "arg") or ""
      if cmd == "theme" then
        if View.theme(given) ~= given then return ui_fail("not a theme: " .. given) end
        local res = ui_html("")
        local ok, trouble = Cookies.set(res, "agent_theme", given, { secure = secure, same_site = "Strict", path = "/", max_age = 400 * 86400 })
        if not ok then return ui_fail(tostring(trouble)) end
        -- The page sets <html data-theme> on this event; the next load has it from the cookie.
        local applied, bad = Htmx.apply(res, { trigger = { { name = "theme", detail = { name = given } } } })
        if applied == nil then return ui_fail(tostring(bad)) end
        return applied
      end
      if cmd == "rename" then
        local id_text, wanted = given:match("^(%d+)%s+(.-)%s*$")
        local n = if id_text ~= nil then math.tointeger(tonumber(id_text)) else nil end
        local rename = options.library.rename
        if rename == nil then return ui_fail("sessions are not named here") end
        if n == nil or wanted == nil then return ui_fail("name a session, then its new name") end
        local ok, why = rename(n, wanted)
        if not ok then return ui_fail(why) end
        local open = if n == root.view.session then root else live(n) end
        if open ~= nil then
          open.name = (wanted:gsub("%s+", " "))
          header(open)
        end
        return Web.empty(204)
      end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      if cmd == "stop" then return ui_send(lane, "abort") end
      if cmd == "resume" then return ui_send(lane, "resume") end
      if cmd == "model" then
        if given:match("^%s*$") then return ui_fail("name a model") end
        if lane.view.busy then return ui_fail("wait for the turn to end to change the model") end
        return ui_send(lane, "model", given)
      end
      if cmd == "continue" or cmd == "archive" or cmd == "unarchive" then
        local n = if given:match("^%d+$") then math.tointeger(tonumber(given)) else nil end
        if n == nil or n == root.view.session then
          return ui_fail("name a session other than the root")
        end
        local found: Sessions.Summary? = nil
        local list, _ = options.library.list()
        for _, one in ipairs(list or {}) do
          if one.id == n then found = one end
        end
        if found == nil then return ui_fail("no session #" .. given .. " here") end
        local archive = options.library.archive
        if cmd ~= "continue" then
          if archive == nil then return ui_fail("sessions are not archived here") end
          local ok, why = archive(n, cmd == "archive")
          if not ok then return ui_fail(why) end
          local open = live(n)
          if cmd == "archive" and open ~= nil and open.close ~= nil and not open.view.busy then
            local close = assert(open.close)
            close()
          end
          -- The page goes to the root, which an archived session's page is no longer worth showing over.
          local res, bad = Htmx.redirect_to(req, if cmd == "archive" then "/" else "/s/" .. given end)
          if res == nil then return ui_fail(tostring(bad)) end
          return res
        end
        -- Continue: an archived session comes back, and its child starts, as a child of its parent where it has one.
        if found.archived == true and archive ~= nil then local _, _ = archive(n, false) end
        local wake = options.wake
        if wake == nil then return ui_fail("this page continues no session") end
        if live(n) == nil then
          local ok, why = wake(n, found.parent or 0)
          if not ok then return ui_fail("session #" .. given .. " did not start: " .. why) end
        end
        local res, bad = Htmx.redirect_to(req, "/s/" .. given)
        if res == nil then return ui_fail(tostring(bad)) end
        return res
      end
      if cmd == "stop-children" then
        for i, one in ipairs(lanes) do
          if i > 1 and one.view.busy and not one.ended then
            local _, _ = one.send('{"type":"abort"}')
          end
        end
        return Web.empty(204)
      end
      if cmd == "sleep" then
        local close = lane.close
        if lane == root or close == nil then return ui_fail("only a child session sleeps") end
        if lane.view.busy then return ui_fail("stop its turn first") end
        close()
        local res, bad = Htmx.redirect_to(req, "/")
        if res == nil then return ui_fail(tostring(bad)) end
        return res
      end
      if cmd == "child" then
        local spawn = options.spawn
        if spawn == nil then return ui_fail("this page starts no child session") end
        if root.view.session == 0 then return ui_fail("the root session has not started") end
        local id, why = spawn(given:match("^%s*(.-)%s*$") or "", root.view.session)
        if id == nil then return ui_fail("the child session: " .. why) end
        local res, bad = Htmx.redirect_to(req, "/s/" .. tostring(id))
        if res == nil then return ui_fail(tostring(bad)) end
        return res
      end
      return ui_fail("not a command: " .. cmd)
    end),
    Web.get("/ui/palette", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local q = if query ~= nil then Url.query_first(query, "q") or "" else "" end
      return ui_html(View.palette(palette_items(req, q, lane_of(req) or root, theme_of(req)), q))
    end),
    -- The session list, and one session's detail: as fragments for htmx, as whole pages for a load.
    Web.get("/ui/sessions", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local archived_too = query ~= nil and Url.query_first(query, "archived") == "1"
      return ui_html(View.sessions(session_rows(archived_too, (lane_of(req) or root).view.session), archived_too))
    end),
    Web.get("/list", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local archived_too = query ~= nil and Url.query_first(query, "archived") == "1"
      local html = View.sessions(session_rows(archived_too, root.view.session), archived_too)
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, theme_of(req))
    end),
    Web.get("/ui/info/:id", function(req: Web.Request): Web.Response
      local n = math.tointeger(tonumber(req.params["id"] or ""))
      for _, r in ipairs(session_rows(true, (lane_of(req) or root).view.session)) do
        if r.id == n then return ui_html(View.info(r)) end
      end
      return ui_fail("no such session")
    end),
    Web.get("/info/:id", function(req: Web.Request): Web.Response
      local n = math.tointeger(tonumber(req.params["id"] or ""))
      for _, r in ipairs(session_rows(true, root.view.session)) do
        if r.id == n then
          local html = View.info(r)
          if Htmx.partial(req) then return ui_html(html) end
          return page(files, "index.html", "text/html; charset=utf-8", html, nil, theme_of(req))
        end
      end
      return Web.text("no such session\n", { status = 404 })
    end),
    Web.get("/ui/past/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      if given == "0" then return ui_html("") end
      local html, why = past_view(given)
      if html == nil then return ui_fail(why) end
      return ui_html(html)
    end),
    -- To a live session's own page, as a whole page: its events are another stream.
    Web.get("/ui/go/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local target = if given == tostring(root.view.session) then "/" else "/s/" .. given end
      local res, bad = Htmx.redirect_to(req, target)
      if res == nil then return ui_fail(tostring(bad)) end
      return res
    end),
    -- A session's own URL: a live child's page, or a kept session's, the whole page with it shown, or for htmx the
    -- kept view alone.
    Web.get("/s/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      if given == tostring(root.view.session) then return Web.redirect("/") end
      local n = if given:match("^%d+$") then math.tointeger(tonumber(given)) else nil end
      local wake = options.wake
      if n ~= nil and wake ~= nil and live(n) == nil and not Htmx.partial(req) then
        -- An asleep child of the root starts again as its page opens.
        for _, one in ipairs(asleep()) do
          if one.id == n then
            local ok, why = wake(n, root.view.session)
            if not ok then
              return Web.text("session " .. given .. " did not start again: " .. why .. "\n", { status = 503 })
            end
            break
          end
        end
      end
      if n ~= nil and live(n) ~= nil and not Htmx.partial(req) then
        return page(files, "index.html", "text/html; charset=utf-8", nil, n, theme_of(req))
      end
      local html, why = past_view(given)
      if html == nil then return Web.text(why .. "\n", { status = 404 }) end
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, theme_of(req))
    end),
    Web.get("/ui/settings", function(_req: Web.Request): Web.Response
      return ui_settings("")
    end),
    Web.post("/ui/settings", function(req: Web.Request): Web.Response
      if not from_page(req) then
        return Web.text("a setting comes from the page\n", { status = 403 })
      end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local name = Url.query_first(form, "name") or ""
      local value = Url.query_first(form, "value") or ""
      local forget = Url.query_first(form, "forget") == "1"
      if Settings.NAMES[name] == nil then return ui_fail("not a setting: " .. name) end
      if #value > Settings.MAX_VALUE then return ui_fail("that setting is too long") end
      if not forget and value:match("^%s*$") ~= nil then return ui_settings("") end
      local ok, trouble = options.library.set(name, if forget then nil else (value:match("^%s*(.-)%s*$") or value) end)
      if not ok then return ui_fail(trouble) end
      local changed = options.changed
      if changed ~= nil then changed() end
      return ui_settings(if forget then name .. " is forgotten." else name .. " is saved." end)
    end),
  }

  for _, one in ipairs(FILES) do
    local path, name, kind = one[1] or "", one[2] or "", one[3] or ""
    routes[#routes + 1] = Web.get(path, function(req: Web.Request): Web.Response
      return page(files, name, kind, nil, nil, theme_of(req))
    end)
  end

  local middleware: mut {Web.Middleware} = { Headers.middleware{ csp = Csp.htmx_default(), referrer_policy = "no-referrer" } }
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
      if #line > Serve.MAX_EVENT then
        local small = stub(line)
        publish(small)
        ui_feed(root, small)
        return
      end
      -- A delta is told and let go: the message it is part of is kept, and many deltas would push older events out.
      local object, _ = Json.decode_object(line)
      if object ~= nil and object["type"] == "delta" then
        publish(line, false)
        ui_feed(root, line)
        return
      end
      local shown = Serve.with_html(line)
      publish(if #shown > Serve.MAX_EVENT then line else shown end)
      ui_feed(root, line)
    end,
    finish = function(why: string)
      if ended then return end
      ended = true
      root.ended = true
      local text, _ = Json.encode({ type = "exit", why = why })
      publish(text or '{"type":"exit"}')
      ui_feed(root, text or '{"type":"exit"}')
    end,
    kept = function(): integer return #kept end,
    -- Every topic: the JSON page's events and the htmx page's (one topic a live session).
    watchers = function(): integer return hub:subscribers() end,
    lane = function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Serve.Feed
      local lane = new_lane(send, parent, task, close)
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
        session = function(): integer return lane.view.session end,
      }
    end,
    root = function(): integer return root.view.session end,
    busy = function(): boolean
      for _, lane in ipairs(lanes) do
        if lane.view.busy and not lane.ended then return true end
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
  local server: Net.Server? = nil
  local made: Serve.Built? = nil
  -- Whether a turn is in progress: from a command the page sends to the child's `end`.
  local busy = false

  --- The `type` of a JSON line, or "".
  local function kind_of(line: string): string
    local object, _ = Json.decode_object(line)
    local kind = if object ~= nil then object["type"] else nil end
    return if kind is string then kind else "" end
  end

  -- What the root's `spawn` and `tell` events go to: set below, once the children's code is made.
  local on_asked: function(line: string) = function(_line: string) end

  --- The pump of the child's lines to `built`, until it ends; then the server goes too.
  local function pump(running: Child.Handle, at: Net.Server, built: Serve.Built)
    local lines = Stream.lines(assert(running.stdout_stream), Serve.MAX_EVENT * 4)
    for line in lines:each() do
      built.feed(line)
      if line:find('"end"', 1, true) ~= nil and kind_of(line) == "end" then busy = false end
      if (line:find('"spawn"', 1, true) ~= nil or line:find('"tell"', 1, true) ~= nil) then
        local kind = kind_of(line)
        if kind == "spawn" or kind == "tell" then Poll.spawn(function() on_asked(line) end) end
      end
    end
    over = true
    -- A line past the most `lines` holds ends the read with the rest unread, and a
    -- child left writing to a pipe nobody reads never ends: stop it first.
    local cut = lines:failure()
    if cut ~= "" then local _, _ = running:stop() end
    local result = running:wait()
    if signalled ~= nil then return end
    local ended = if result ~= nil then ("the rpc process ended, code " .. tostring(result.code)) else "the rpc process ended" end
    built.finish(if cut ~= "" then ("its output stopped: " .. cut .. "; " .. ended) else ended end)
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
    if started == nil then return false, tostring(why) end
    child = started
    local built = assert(made)
    Poll.spawn(function() pump(started, at, built) end)
    return true, ""
  end

  -- The child sessions the page started, each its own rpc child: they end with the server.
  local children: mut {Child.Handle} = {}

  --- The send of each live child session, by its id: where a `tell` of the root goes.
  local tells: mut {integer: function(line: string): boolean, string} = {}
  -- Set once the root's send is made, below: where a child's report goes.
  local report: function(text: string) = function(_text: string) end

  --- The pump of a child session's lines to its lane, until it ends; the server stays. Each of its turns that
  --- ends is told to the root, with the child's last words.
  local function child_pump(running: Child.Handle, lane: Serve.Feed, task: string, parent: integer)
    local lines = Stream.lines(assert(running.stdout_stream), Serve.MAX_EVENT * 4)
    local last = ""
    for line in lines:each() do
      lane.feed(line)
      if (line:find('"spawn"', 1, true) ~= nil or line:find('"tell"', 1, true) ~= nil) then
        local kind = kind_of(line)
        if kind == "spawn" or kind == "tell" then Poll.spawn(function() on_asked(line) end) end
      end
      if line:find('"assistant"', 1, true) ~= nil or line:find('"end"', 1, true) ~= nil then
        local object, _ = Json.decode_object(line)
        local kind = if object ~= nil then object["type"] else nil end
        if object ~= nil and kind == "message" then
          local m = Json.object_of(object["message"])
          if m ~= nil and m["role"] == "assistant" then
            local words = Serve.words(m["content"])
            if words ~= "" then last = words end
          end
        elseif object ~= nil and kind == "end" then
          local trouble = object["error"]
          local said = if trouble is string then trouble else "" end
          -- Only the root's children report to it; a session continued on its own reports to nobody.
          local b = made
          if b ~= nil and parent ~= 0 and parent == b.root() then
            report(Serve.report(lane.session(), task, object["ok"] == true, said, last))
          end
          last = ""
        end
      end
    end
    tells[lane.session()] = nil
    local cut = lines:failure()
    if cut ~= "" then local _, _ = running:stop() end
    local result = running:wait()
    local ended = if result ~= nil then ("the rpc process ended, code " .. tostring(result.code)) else "the rpc process ended" end
    lane.finish(if cut ~= "" then ("its output stopped: " .. cut .. "; " .. ended) else ended end)
  end

  -- A server that starts again (deploy/neo/dev-reload.sh) leaves its children asleep: each starts again when the
  -- root tells it something or its page opens, so no idle child holds memory.
  --- Starts a child session of `parent` with `task` as its first prompt ("" for none): a new one, or session `id`
  --- where given (one the root made, or one that ended). Its id, or nil and why.
  local function start_child(task: string, parent: integer, id?: integer): integer?, string
    local built = made
    local child_command = setup.child
    if built == nil or over then return nil, "the server is stopping" end
    if child_command == nil then return nil, "this server starts no child session" end
    local argv: mut {string} = {}
    for _, word in ipairs(child_command) do
      if id == nil or word ~= "--new" then argv[#argv + 1] = word end
    end
    argv[#argv + 1] = if id ~= nil then "--session" else "--parent" end
    argv[#argv + 1] = tostring(id or parent)
    -- A child of the root is of its tree: it may start sessions, tell them things, and name itself.
    if parent ~= 0 and parent == built.root() then
      argv[#argv + 1] = "--root"
      argv[#argv + 1] = tostring(parent)
    end
    local started, why = Child.start(argv, { timeout_ns = Child.FOREVER, stdin = "stream", stdout = "stream" })
    if started == nil then return nil, tostring(why) end
    local running = started
    children[#children + 1] = running
    local gone = false
    local function send(line: string): boolean, string
      if gone then return false, "its process ended" end
      local ok, trouble = assert(running.stdin_stream):write(line .. "\n")
      if ok == nil then return false, tostring(trouble) end
      return true, ""
    end
    local lane = built.lane(send, parent, task, function()
      local stdin = running.stdin_stream
      if stdin ~= nil then local _, _ = stdin:close() end
    end)
    Poll.spawn(function()
      child_pump(running, lane, task, parent)
      gone = true
    end)
    -- Its first event names its session, which is the page's address of it.
    local waited = 0
    while lane.session() == 0 and not gone do
      if waited >= Serve.START_NS then return nil, "it named no session in time" end
      local _, _ = Clock.sleep(DRAIN_STEP_NS)
      waited = waited + DRAIN_STEP_NS
    end
    if lane.session() == 0 then return nil, "its process ended before it started" end
    tells[lane.session()] = send
    if task ~= "" then
      local ok, trouble = send(assert(Json.encode({ type = "prompt", text = task })))
      if not ok then return nil, "its first prompt: " .. trouble end
    end
    return lane.session(), ""
  end

  local function spawn(task: string, parent: integer): integer?, string
    return start_child(task, parent)
  end

  --- Passes one line to the root's child.
  local function send_root(line: string): boolean, string
    local running = child
    if running == nil then return false, "it has not started: set the API key under Settings" end
    if over then return false, "its process ended" end
    local ok, trouble = assert(running.stdin_stream):write(line .. "\n")
    if ok == nil then return false, tostring(trouble) end
    if kind_of(line) ~= "abort" then busy = true end
    return true, ""
  end

  --- What a `spawn` or `tell` event of a session of the tree asks: a child of the root started, or a prompt sent
  --- to the root or a child, which begins "[from #<id>]" to name the session that sent it.
  local function asked(line: string)
    local object, _ = Json.decode_object(line)
    if object == nil then return end
    local kind, given, sender = object["type"], object["id"], object["from"]
    local said = if object["task"] ~= nil then object["task"] else object["text"] end
    local id = if given is number then math.tointeger(given) else nil end
    local from = if sender is number then math.tointeger(sender) else nil end
    if id == nil or not (said is string) then return end
    local text = said
    if kind == "tell" and from ~= nil then text = "[from #" .. tostring(from) .. "] " .. said end
    local b = made
    if b == nil then return end
    local parent = b.root()
    if kind == "tell" and id == parent then
      local ok, trouble = send_root(assert(Json.encode({ type = "prompt", text = text })))
      if not ok then
        say("serve: a message from #" .. tostring(from or 0) .. " did not reach the root: " .. trouble)
      end
      return
    end
    if kind == "spawn" then
      local _, why = start_child(text, parent, id)
      if why ~= "" then report("[child #" .. tostring(id) .. "] did not start: " .. why) end
      return
    end
    local send = tells[id]
    if send == nil then
      -- A child that ended (or a server that started again) is started again, and the prompt is its first.
      local _, why = start_child(text, parent, id)
      if why ~= "" then report("[child #" .. tostring(id) .. "] did not start again: " .. why) end
      return
    end
    local ok, trouble = send(assert(Json.encode({ type = "prompt", text = text })))
    if not ok then report("[child #" .. tostring(id) .. "] was not told: " .. trouble) end
  end

  on_asked = asked

  local built = Serve.build{
    spawn = if setup.child ~= nil then spawn else nil end,
    wake = if setup.child ~= nil then function(id: integer, parent: integer): boolean, string
      local _, why = start_child("", parent, id)
      if why ~= "" then return false, why end
      return true, ""
    end else nil end,
    token = token,
    port = port,
    library = setup.library,
    origin = origin,
    login = setup.login,
    socket = socket,
    sid = setup.sid,
    assets = if setup.assets ~= nil then Serve.assets(setup.assets) else nil end,
    started = function(): boolean return child ~= nil end,
    changed = function()
      local ok, why = begin()
      if not ok and why ~= "" then say("serve: the session did not start: " .. why) end
    end,
    send = send_root,
  }
  made = built
  report = function(text: string)
    local ok, trouble = send_root(assert(Json.encode({ type = "prompt", text = text })))
    if not ok then say("serve: a child's report did not reach the root: " .. trouble) end
  end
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
          at:stop()
          return
        end
      end
      local ok, why = begin()
      if not ok and why ~= "" then
        failed = why
        at:stop()
        return
      end
      local url = (origin or ("http://127.0.0.1:" .. tostring(port))) .. "/login?token=" .. token
      if setup.login ~= nil then url = assert(origin) .. " (as " .. setup.login .. ")" end
      if ok then
        say("serve: open " .. url)
      else
        say("serve: open " .. url .. " and set the API key under Settings: the session starts then")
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
      if guard ~= nil then
        Poll.spawn(function()
          local taken, _ = guard:wait()
          if taken ~= nil then
            signalled = taken
            -- A signal during a turn (the agent's own restart, say) waits for the turn to end, so
            -- its last reply is kept, and the next run goes on with the session.
            if (busy or built.busy()) and not over then
              say("serve: a signal came during a turn; the server stops when the turn ends")
              if not Serve.drain(function(): boolean return (busy or built.busy()) and not over end, Serve.DRAIN_NS) then
                say("serve: the turn did not end in time; stopping anyway")
              end
            end
            at:stop()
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
  for _, one in ipairs(children) do
    local stdin = one.stdin_stream
    if stdin ~= nil then local _, _ = stdin:close() end
    local _, _ = one:close()
  end
  if guard ~= nil then local _, _ = guard:release() end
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
