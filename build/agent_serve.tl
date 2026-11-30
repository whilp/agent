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
local Config = require("cosmic.agent.config")
local Codec = require("cosmic.codec")
local Cookies = require("cosmic.web.cookies")
local Time = require("cosmic.time")
local Csp = require("cosmic.web.csp")
local Hash = require("cosmic.hash")
local Headers = require("cosmic.web.headers")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Keys = require("build.agent_keys")
local Line = require("build.agent_line")
local Palette = require("build.agent_palette")
local Tutorial = require("build.agent_tutorial")
local Usage = require("build.agent_usage")
local Events = require("build.agent_events")
local OpenrouterAuth = require("cosmic.openrouter_auth")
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

--- The first project's id ([`Sessions.HOME`]): the one a session the store names no project of is in.
local HOME <const> = 1
--- The role of a project's meta session ([`Sessions.META`]).
local META_ROLE <const> = "meta"
local Settings = require("cosmic.agent.settings")

local record Serve
  --- What [`Serve.build`] takes.
  --- The line serve puts last in a prompt from the page: the reader's local time ("" where no zone is known).
  sent_line: function(ns: integer, zone?: Time.Zone, name?: string): string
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
    --- Starts a session, a sibling of the meta session `parent` (0: the first one), in its project, and
    --- gives it `task` as its first prompt ("" for none), with `with` (a role, say) added to its config: its session's
    --- id, or nil and why. Nil where the page may start none.
    spawn?: function(task: string, parent: integer, with?: Config.Settings): integer?, string
    --- Starts a new meta session for project `project` ([`Sessions.projects`]), which manages that project's
    --- sessions: its id, or nil and why. Nil where the page may start none.
    found?: function(project: integer): integer?, string
    --- Asks the supervisor to start this server again (`--restart-file`), on `tool` where given ([`Serve.Setup.releases`]):
    --- the server lets its turns end, then exits, and the page reconnects. A note of what it did, or nil and why. Nil
    --- where nothing would start it again.
    restart?: function(tool?: string): string?, string
    --- Starts session `id` again, one that is not live (a server that started again leaves its sessions asleep);
    --- `parent` is not used: true, or false and why. Nil where the page starts none.
    wake?: function(id: integer, parent: integer): boolean, string
    --- Changes the config of child session `id` by `diff` ([`Config.merge`]): the lines it changes
    --- ([`Config.describe`]) and why not. It is kept; a model or effort change goes to the session at once, and a
    --- change to what holds its tools ([`Config.restarts`]) ends its process and starts it again, so the session must
    --- be idle. Nil where the page changes none.
    reconfigure?: function(id: integer, diff: Config.Settings): {string}?, string
    --- Answers proposal `id` (what the root asked of the person, [`Sessions.propose`]): approved, it is done (a
    --- child's config changed, or a child started); denied, it is not. True, or false and why not (it is not pending,
    --- or the session it changes is working). Nil where the page answers none.
    decide?: function(id: integer, approve: boolean): boolean, string
    --- Where the page's events and the server's own are kept ([`build.agent_events`]); nil for none.
    events?: Events.Store
  end

  --- Where the GitHub sign-in stands, as the settings show it ([`View.github`]).
  type GithubState = View.GithubState

  --- The GitHub sign-in by the device flow ([`cosmic.github_device`]): the token is kept in settings.db and never
  --- reaches the page.
  record GithubSignIn
    --- Where things stand; `fresh` asks GitHub again in place of a recent answer.
    state: function(fresh?: boolean): Serve.GithubState
    --- Starts a sign-in: a code to show, or nil and why.
    start: function(): Serve.GithubState?, string
    --- Asks GitHub once whether the code was entered (no more often than it allows): where things stand, or nil
    --- and why (the code expired, say).
    poll: function(): Serve.GithubState?, string
    --- Signs out, or ends a sign-in that waits: true, or false and why.
    logout: function(): boolean, string
  end

  --- What the page reads of the kept sessions: the newest of this
  --- directory, and one by its id. Each is nil and why where it cannot.
  record Library
    list: function(): {Sessions.Summary}?, string
    --- Session `id` of this directory as `list` gives it, however old ([`Sessions.summary`]): nil where none is.
    --- Nil where the library reads only `list`.
    summary?: function(id: integer): Sessions.Summary?, string
    --- The id of the session a ref names ("web/2", [`Sessions.find_ref`]): nil where none does. Nil where the
    --- library reads only `list`.
    find_ref?: function(ref: string): integer?, string
    --- The newest meta session of project `project` not archived ([`Sessions.meta`]): nil where none is. Nil where
    --- the library reads only `list`.
    meta?: function(project: integer): integer?, string
    load: function(id: integer): Sessions.Loaded?, string
    --- Which settings ([`cosmic.agent.settings`]) are set, by name: never their values.
    settings: function(): {string: boolean}?, string
    --- Sets a setting, or lets it go with no value: true, or false and why.
    set: function(name: string, value?: string): boolean, string
    --- The GitHub sign-in; nil where the page offers none.
    github?: Serve.GithubSignIn
    --- The secret `name` the server keeps for itself (in settings.db, never listed or shown): nil where none.
    --- Nil where the server keeps such secrets in memory only.
    held?: function(name: string): string?
    --- Keeps the secret `name` as `value`, or lets it go where nil: true, or false and why.
    hold?: function(name: string, value?: string): boolean, string
    --- The OpenRouter models a session may use, as [`Serve.models`] gives them; nil where none are offered.
    models?: function(): {Json.Value}?, string
    --- What OpenRouter says of the key's budget and the account's credits ([`build.agent_usage`]), or nil and why;
    --- the library keeps an answer for a short while. Nil where the page shows none.
    usage?: function(): Usage.Info?, string
    --- The setting `name` ([`cosmic.agent.settings`]), or the environment's: nil where neither is set.
    value?: function(name: string): string?
    --- Archives session `id`, or unarchives it where `on` is false: true, or false and why. Nil where none may be.
    archive?: function(id: integer, on: boolean): boolean, string
    --- The projects not archived, the first first ([`Sessions.projects`]). Nil where the page has none.
    projects?: function(): {Sessions.Project}?, string
    --- Makes a project named `name` ([`Sessions.new_project`]): its id, or nil and why. Nil where none may be made.
    new_project?: function(name: string): integer?, string
    --- Names session `id` `name` ("" lets its name go): true, or false and why. Nil where none may be.
    rename?: function(id: integer, name: string): boolean, string
    --- A new session (a child of `parent` where it is not 0), that holds the first `keep` messages of session `id` and goes on with
    --- `model` ([`Sessions.fork`]): its id, or nil and why. Nil where none may be made.
    fork?: function(id: integer, keep: integer, model: string, parent: integer): integer?, string
    --- Session `id`'s config ([`Sessions.config`]): empty where none is kept. Nil where none is kept at all.
    config?: function(id: integer): Config.Settings?, string
    --- Keeps session `id`'s config ([`Sessions.set_config`]): true, or false and why.
    set_config?: function(id: integer, config: Config.Settings): boolean, string
    --- Proposal `id` ([`Sessions.proposal`]). Nil where none are kept.
    proposal?: function(id: integer): Sessions.Proposal?, string
    --- The proposals that are `status` ("pending", "approved", "denied", "failed"; any where nil), oldest first
    --- ([`Sessions.proposals`]). Nil where none are kept.
    proposals?: function(status?: string): {Sessions.Proposal}?, string
    --- Ends a pending proposal ([`Sessions.resolve`]): true, or false and why.
    resolve?: function(id: integer, status: string, note: string): boolean, string
  end

  --- What [`Serve.main`] takes.
  record Setup
    --- `cosmic agent rpc ...`, run as the child that holds the session.
    command: {string}
    --- `cosmic agent rpc ... --new`, run for each session but the meta session, with `--root <meta id>` after it.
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
    --- A file whose presence asks this server to finish its turns and exit for a supervisor to restart it.
    restart_file?: string
    --- Where a restart onto a new tool keeps it: `<releases>/<digest>/cosmic`, with the links `live` (what the
    --- supervisor starts) and `previous` (what it falls back to). Nil where a restart keeps the running tool.
    releases?: string
    --- Opens the login URL in a browser, where no page has come back [`Serve.OPEN_WAIT_NS`]
    --- after the server is up: so a restart under a page that is open opens no other.
    open?: function(url: string)
    --- As in [`Serve.Options`].
    events?: Events.Store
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
    --- Adds a live session but the meta session, whose commands go to `send`: what takes its lines. `parent` is not
    --- used, `task` is what it was asked first; `close` ends its process, which puts it to sleep.
    lane: function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Serve.Feed
    --- Whether a turn is on in any live session.
    busy: function(): boolean
    --- Whether a turn is on in live session `id`.
    busy_of: function(id: integer): boolean
    --- The root session's id, 0 until its child names it.
    root: function(): integer
    --- The meta session of session `id`'s project ([`Sessions.projects`]), 0 for none.
    meta_of: function(id: integer): integer
    --- Takes one line of live session `id`'s (the root's where it is not live).
    feed_of: function(id: integer, line: string)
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
  --- What the line's rows carry in place of a secret typed after /connect <service>: the page puts the secret
  --- there as it posts, so a secret never goes in a URL (the line asks for its rows by GET) or in the page's rows.
  SECRET: string
  --- The most bytes of events kept.
  KEPT_BYTES: integer
  --- The longest event the page is sent whole.
  MAX_EVENT: integer
  mut TAIL: integer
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
  --- The sessions Ctrl+2 to Ctrl+9 go to, in order: the ids of `rows` but the meta session's and the archived ones,
  --- lowest first.
  slots: function(meta: integer, rows: {View.Row}): {integer}
  --- What [`Serve.link_sessions`] reads of the projects and sessions, beside which ids are sessions.
  record Refs
    --- The name of a project, by its id; nil where none is known.
    project?: function(id: integer): string?
    --- A session's ref ("web/2"), by its unique id; nil where none is known.
    ref?: function(id: integer): string?
    --- The unique id of the session a ref names ("web/2"); nil where none is known.
    find?: function(ref: string): integer?
  end

  --- `html` with each ref of its text that `refs.find` knows (`web/2`: its project's key and its number) made a chip
  --- that opens that session's page (the root's is `/`, which `root` names): `<a class="sref" href="/s/123">web/2</a>`.
  --- An older message's `#123`, a unique id that `known` takes, is the chip of that session, showing its ref
  --- (`refs.ref`), and so is a link the model wrote as `[#1](123)`. "proposal #6"
  --- is a proposal's chip (`a.pref`, to its card) and "project 3" a project's (`a.pjref`, its name, to `/p/3`). Text
  --- in a tag, an entity, a word (`a#1`), code, pre or another link is left as it is.
  link_sessions: function(html: string, known: function(id: integer): boolean, root: integer, refs?: Serve.Refs): string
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
Serve.SECRET = Line.SECRET
Serve.KEPT_BYTES = 8 * 1024 * 1024
Serve.MAX_EVENT = 1024 * 1024
--- The most of a fresh page's first part of history: the bottom of the log, sent first so the page draws it at once.
Serve.TAIL = 32 * 1024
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
  { "/events.js", "events.js", "text/javascript; charset=utf-8" },
  { "/reveal.js", "reveal.js", "text/javascript; charset=utf-8" },
  { "/times.js", "times.js", "text/javascript; charset=utf-8" },
  { "/app.css", "app.css", "text/css; charset=utf-8" },
  { "/sw.js", "sw.js", "text/javascript; charset=utf-8" },
  { "/manifest.webmanifest", "manifest.webmanifest", "application/manifest+json" },
  { "/icon.svg", "icon.svg", "image/svg+xml" },
  { "/icon-192.png", "icon-192.png", "image/png" },
  { "/icon-512.png", "icon-512.png", "image/png" },
  { "/icon-maskable.png", "icon-maskable.png", "image/png" },
  { "/apple-touch-icon.png", "apple-touch-icon.png", "image/png" },
  { "/plex-sans-400.woff2", "plex-sans-400.woff2", "font/woff2" },
  { "/plex-sans-400i.woff2", "plex-sans-400i.woff2", "font/woff2" },
  { "/plex-sans-600.woff2", "plex-sans-600.woff2", "font/woff2" },
  { "/plex-mono-400.woff2", "plex-mono-400.woff2", "font/woff2" },
  { "/plex-mono-600.woff2", "plex-mono-600.woff2", "font/woff2" },
}

--- The paths a request without the cookie may have: the login, and the
--- manifest and icon, which a browser fetches without credentials.
local OPEN <const>: {string: boolean} = { ["/login"] = true, ["/manifest.webmanifest"] = true, ["/icon.svg"] = true,
  ["/icon-192.png"] = true, ["/icon-512.png"] = true, ["/icon-maskable.png"] = true }

local TOPIC <const> = "agent"
--- The paths whose requests are not timed: the page's polling and its event batches (its files, with a dot, neither).
local UNTIMED <const>: {string: boolean} = { ["/version"] = true, ["/events/batch"] = true }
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

--- The events kept for a page that loads late: the newest, at most [`Serve.KEPT`] of them and
--- [`Serve.KEPT_BYTES`] of their data.
local record Kept
  events: mut {Sse.Event}
  sizes: mut {integer}
  mut total: integer
end

local function new_kept(): Kept
  return { events = {}, sizes = {}, total = 0 }
end

--- Keeps `ev`, letting the oldest go past the limits.
local function keep_event(k: Kept, ev: Sse.Event)
  local size = #(ev.data or "")
  k.events[#k.events + 1] = ev
  k.sizes[#k.sizes + 1] = size
  k.total = k.total + size
  while #k.events > Serve.KEPT or k.total > Serve.KEPT_BYTES do
    table.remove(k.events, 1)
    k.total = k.total - (table.remove(k.sizes, 1) or 0)
  end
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

--- What a page tells the server of its reader, from its cookies and headers: each a choice the reader made, or the
--- browser's, that the server renders with.
local record Prefs
  --- The theme's name ([`View.theme`]).
  theme: string
  --- "off" where replies show in whole blocks, else "words" (one by one).
  reveal: string
  --- "on" where every message shows its time, else "off".
  times: string
  --- "12" or "24" for the clock, "" for the locale's own.
  clock: string
  --- "reduce" where the device asks for less motion, else "".
  motion: string
  --- The reader's language, the first of Accept-Language ("en-US"), "en" where it names none.
  lang: string
  --- The device's time zone name ("America/Los_Angeles"), "" where it is not known.
  tz: string
end

--- The first language of an Accept-Language header, as a tag safe to write in an attribute, "en" where none is.
local function lang_of(header?: string): string
  local first = (header or ""):match("^%s*([%a%d%-]+)")
  if first == nil or #first < 2 or #first > 20 or first == "*" then return "en" end
  return first
end

--- The reader's [`Prefs`], from the request's cookies (agent_theme, agent_reveal, agent_times, agent_clock,
--- agent_motion, agent_tz) and its Accept-Language.
local function prefs_of(req: Web.Request): Prefs
  local jar = Cookies.parse(req:header("cookie"))
  local function one(name: string, allowed: {string: boolean}): string
    local v = jar[name]
    return if v ~= nil and allowed[v] == true then v else "" end
  end
  local tz = jar["agent_tz"] or ""
  if #tz > 64 or tz:match("^[%w_+%-/]*$") == nil then tz = "" end
  local motion = one("agent_motion", { reduce = true })
  return {
    theme = View.theme(jar["agent_theme"]),
    -- Less motion asked for: replies show whole, as reveal.js would show them.
    reveal = if jar["agent_reveal"] == "off" or motion == "reduce" then "off" else "words" end,
    times = if jar["agent_times"] == "on" then "on" else "off" end,
    clock = one("agent_clock", { ["12"] = true, ["24"] = true }),
    motion = motion,
    lang = lang_of(req:header("accept-language")),
    tz = tz,
  }
end

local DAY_NAMES <const> = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

--- The line serve puts last in a prompt from the page, "[sent Sun 2026-11-29 16:17 PST, America/Los_Angeles]": the
--- reader's local time at `ns`, in `zone` (named `name`); "" where no zone is known.
function Serve.sent_line(ns: integer, zone?: Time.Zone, name?: string): string
  if zone == nil then return "" end
  local c = Time.civil(ns, zone)
  local where = if name ~= nil and name ~= "" then ", " .. name else "" end
  return string.format("[sent %s %04d-%02d-%02d %02d:%02d %s%s]", DAY_NAMES[c.weekday] or "", c.year, c.month, c.day, c.hour, c.minute,
    c.abbreviation, where)
end

--- The page's files index.html names by their content ([`page`]).
local VERSIONED <const>: {string} = { "events.js", "app.js", "reveal.js", "times.js", "app.css" }

--- A file of the page, as a response of its own type and a cache of none. The page itself,
--- index.html, gets the htmx the binary carries (with its integrity values) where it says
--- `<!--htmx-->`, and `past` (a kept session's view, or nothing) where it says `<!--past-->`.
local function page(source: Assets.Source, name: string, content_type: string, past?: string, live?: integer, prefs?: Prefs, status?: integer,
                    want?: string): Web.Response
  local file, why = source:get(name)
  if file == nil then
    return Web.text("the page's file " .. name .. ": " .. why .. "\n", { status = 500 })
  end
  local data = file.data
  if name == "index.html" then
    local function put(mark: string, with: string): boolean
      local at, stop = data:find(mark, 1, true)
      if at == nil or stop == nil then return false end
      data = data:sub(1, at - 1) .. with .. data:sub(stop + 1)
      return true
    end
    local _ = put("<!--htmx-->", Html.raw(Htmx.head{ sse = true }))
    -- The scripts and the styles by their content ("/app.js?v=<hash>"): a URL names one version of its file,
    -- so the browser and the service worker keep it for good and never run an old one.
    for _, one in ipairs(VERSIONED) do
      local got, _ = source:get(one)
      if got ~= nil then
        local attr = if one:match("%.css$") ~= nil then 'href="/' else 'src="/' end
        local _ = put(attr .. one .. '"', attr .. one .. "?v=" .. got.sha256:sub(1, 16) .. '"')
      end
    end
    local _ = put("<!--past-->", past or "")
    -- The reader's choices from the page's cookies, so the first paint has them: its colors (View.theme names only
    -- known ones), its language, whether replies show word by word, whether times show, its clock, less motion.
    local p = prefs or { theme = View.theme(nil), reveal = "words", times = "off", clock = "", motion = "", lang = "en", tz = "" }
    local _ = put('lang="en"', 'lang="' .. Html.raw_attr(Html.escape_attr(p.lang)) .. '"')
    local _ = put('data-theme="github-dark-colorblind"', 'data-theme="' .. p.theme .. '"')
    local _ = put('data-reveal="words"', 'data-reveal="' .. p.reveal .. '" data-times="' .. p.times .. '" data-clock="' .. p.clock ..
        '" data-motion="' .. p.motion .. '"')
    if live ~= nil then
      -- A child session's own page: its events and its commands name it, so they reach its child.
      local n = tostring(live)
      -- Without both, the child's page would show and steer the root: an edit of index.html that drops either
      -- text is an error here, not a page that quietly talks to the wrong session.
      local headed = put([[hx-headers='{"x-agent-ui": "1"}']], [[hx-headers='{"x-agent-ui": "1", "x-agent-session": "]] .. n .. [["}' data-session="]] .. n .. '"')
      local connected = put('sse-connect="/ui/events"', 'sse-connect="/ui/events?s=' .. n .. '"')
      if not headed or not connected then
        return Web.text("index.html has lost hx-headers='{\"x-agent-ui\": \"1\"}' or sse-connect=\"/ui/events\", " ..
            "which a child session's page needs\n", { status = 500 })
      end
    end
  end
  -- Asked for by its content's hash ("?v="), and this is that content: it never changes, so it is kept for good.
  local cache = if want ~= nil and want ~= "" and file.sha256:sub(1, #want) == want and #want >= 8 then
    "public, max-age=31536000, immutable" else "no-store" end
  return Web.text(data, { status = status, headers = { ["content-type"] = content_type, ["cache-control"] = cache } })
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

--- The session id `text` names (digits alone), or nil.
local function id_of(text?: string): integer?
  if text == nil or text:match("^%d+$") == nil then return nil end
  return math.tointeger(tonumber(text))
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

--- The elements whose text is never linked: code, a link already, and what is not text.
local UNLINKED <const>: {string: boolean} = { code = true, pre = true, a = true, textarea = true, script = true,
  style = true, kbd = true }

function Serve.link_sessions(html: string, known: function(id: integer): boolean, root: integer, refs?: Serve.Refs): string
  local project = if refs ~= nil then refs.project else nil end
  local ref = if refs ~= nil then refs.ref else nil end
  local find = if refs ~= nil then refs.find else nil end
  if html:find("#", 1, true) == nil and (project == nil or html:find("roject", 1, true) == nil) and
      (find == nil or html:find("%a/%d") == nil) then
    return html
  end
  local function sref_chip(id: integer, shown: string): string
    local href = if id == root then "/" else "/s/" .. tostring(id) end
    return '<a class="sref" href="' .. href .. '" title="session ' .. View.escape(shown) .. '">' .. View.escape(shown) .. "</a>"
  end
  local out: mut {string} = {}
  local skip = 0
  local function sessions(t: string): string
    if find ~= nil and t:find("%a/%d") ~= nil then
      t = t:gsub("()(%a[%w-]*/%d+)()", function(at: integer, given: string, after: integer): string
        local before = if at > 1 then t:sub(at - 1, at - 1) else "" end
        local following = t:sub(after, after + 1)
        if before:match("[%w&#/;_.:\1-]") ~= nil or following:match("^[%w_/]") ~= nil or following:match("^%.%w") ~= nil then
          return given
        end
        local id = find(given)
        if id == nil or not known(id) then return given end
        return sref_chip(id, given)
      end)
    end
    if t:find("#", 1, true) == nil then return t end
    return (t:gsub("()#(%d+)()", function(at: integer, digits: string, after: integer): string
      local before = if at > 1 then t:sub(at - 1, at - 1) else "" end
      local following = t:sub(after, after)
      local id = math.tointeger(tonumber(digits))
      if before:match("[%w&#/;_\1]") ~= nil or following:match("[%w_]") ~= nil or id == nil or not known(id) then
        return "#" .. digits
      end
      local shown = if ref ~= nil then ref(id) else nil end
      return sref_chip(id, shown or "#" .. digits)
    end))
  end
  local function text(t: string): string
    if skip > 0 then return t end
    -- A proposal ("proposal #6") and a project ("project 3") are chips of their own kinds: held apart as \1n\1
    -- while the sessions' numbers are linked, so a proposal's number is not taken for a session's.
    local held: mut {string} = {}
    local function hold(chip: string): string
      held[#held + 1] = chip
      return "\1" .. tostring(#held) .. "\1"
    end
    local marked = t:gsub("([Pp]roposal) #(%d+)", function(word: string, digits: string): string
      return hold('<a class="pref" href="#proposal-' .. digits .. '">' .. word .. " #" .. digits .. "</a>")
    end)
    if project ~= nil then
      marked = marked:gsub("([Pp]roject) (%d+)", function(word: string, digits: string): string
        local name = project(math.tointeger(tonumber(digits)) or 0)
        if name == nil or name == "" then return word .. " " .. digits end
        return hold('<a class="pjref" href="/p/' .. digits .. '" title="' .. word .. " " .. digits .. '">' ..
            View.escape(name) .. "</a>")
      end)
    end
    local linked = sessions(marked)
    return (linked:gsub("\1(%d+)\1", function(n: string): string
      return held[math.tointeger(tonumber(n)) or 0] or ""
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
    -- A Markdown link the model wrote to a bare number (text #1, target 123) is the chip of that session.
    local target = tag:match('^<a href="(%d+)">$')
    local id = if target ~= nil then math.tointeger(tonumber(target)) else nil end
    if id ~= nil and known(id) then
      local shown = if ref ~= nil then ref(id) else nil end
      tag = '<a class="sref" href="' .. (if id == root then "/" else "/s/" .. tostring(id) end) .. '" title="session ' ..
        View.escape(shown or "#" .. tostring(id)) .. '">'
    end
    local ending, name = tag:match("^<(/?)([%w]+)")
    if name ~= nil and UNLINKED[name:lower()] == true and tag:sub(-2) ~= "/>" then
      skip = if ending == "/" then math.max(0, skip - 1) else skip + 1 end
    end
    out[#out + 1] = tag
    at = close + 1
  end
  return table.concat(out)
end

function Serve.slots(meta: integer, rows: {View.Row}): {integer}
  local seen: mut {integer: boolean} = {}
  local out: mut {integer} = {}
  for _, r in ipairs(rows) do
    if r.id ~= meta and r.kind ~= "archived" and seen[r.id] == nil then
      seen[r.id] = true
      out[#out + 1] = r.id
    end
  end
  table.sort(out)
  return out
end

Serve.words = View.words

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
  -- An OpenRouter sign-in that waits for the browser to come back: its PKCE verifier and when it ends (wall clock),
  -- never sent to the page. The library keeps it where it can, so a restart before the callback loses nothing.
  local openrouter_waits: string? = nil
  local OPENROUTER_HELD <const> = "openrouter-verifier"
  local function openrouter_hold(value?: string): boolean, string
    local hold = options.library.hold
    if hold ~= nil then
      openrouter_waits = nil
      return hold(OPENROUTER_HELD, value)
    end
    openrouter_waits = value
    return true, ""
  end
  local function openrouter_held(): string?
    local held = options.library.held
    if held ~= nil then return held(OPENROUTER_HELD) end
    return openrouter_waits
  end
  -- The JSON page's events (cosmic's /events), kept for a page that loads late.
  local kept = new_kept()
  local seq = 0
  local ended = false

  -- The page's own events: HTML fragments (build.agent_view) of the same lines, kept the same way, one lane a
  -- live session. The first lane is the root session, which the command line started; each other is a child.
  local record Lane
    mut view: View.State
    --- Its events, kept for a page that loads late.
    mut kept: Kept
    mut seq: integer
    topic: string
    send: function(line: string): boolean, string
    mut ended: boolean
    parent: integer
    task: string
    --- What the session is called ([`Sessions.rename`]): "" for no name.
    mut name: string
    close?: function()
    --- When the page last sent a prompt, when the turn began, and whether its first words came (monotonic ns; 0 for none).
    mut sent_at: integer
    mut turn_at: integer
    mut first: boolean
    --- The calls the page ran in this session since its last prompt ("/model haiku"): the next prompt opens with
    --- them, a "[you ran ...]" line each, so the session sees what was done on the page.
    mut ran: mut {string}
    --- The request that ran the newest of them, and that call: a function row the same request prints shows it, so
    --- the next prompt does not show it again ([`View.fn_add`]).
    mut ran_req?: Web.Request
    mut ran_call: string
    --- What a page that loads afresh is shown first ("Context cleared."): "" for nothing.
    mut intro: string
    --- How many of the session's messages are saved, as of the line being fed; how many of them a page that loads
    --- afresh is drawn from the saved session (the lane's kept events hold what came after); and the live log's
    --- open group then, which the saved messages' last group is drawn as (0 for none).
    mut saved: integer
    mut cut: integer
    mut cut_open: integer
  end
  local lanes: mut {Lane} = {}
  -- How many lanes were made: each lane's topic is its own number, never reused, as an ended child leaves `lanes`.
  local made_lanes = 0
  local function new_lane(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Lane
    made_lanes = made_lanes + 1
    local lane: Lane = { view = View.new(), kept = new_kept(), seq = 0,
      topic = if made_lanes == 1 then "ui" else "ui:" .. tostring(made_lanes) end, send = send, ended = false,
      parent = parent, task = task, name = "", close = close, sent_at = 0, turn_at = 0, first = false, ran = {}, ran_call = "", intro = "",
      saved = 0, cut = 0, cut_open = 0 }
    lanes[#lanes + 1] = lane
    return lane
  end
  local root = new_lane(options.send, 0, "")

  -- The kept sessions as the palette lists them. The page asks for its pickers ahead (four requests at once, after each
  -- close), and each used to read the store twice; so one read serves the requests of a moment. A command that changes
  -- the sessions (`forget_list`) drops it.
  local listed_rows: {Sessions.Summary} = {}
  local listed_at = -1
  -- Sessions older than the list holds, and refs, as the library answered them since the list was read (false: none).
  local older: mut {integer: Sessions.Summary | boolean} = {}
  local found_refs: mut {string: integer | boolean} = {}
  local function listed(): {Sessions.Summary}
    local now = Clock.monotonic_ns()
    if listed_at < 0 or now - listed_at > 1500 * 1000 * 1000 then
      local list, _ = options.library.list()
      listed_rows, listed_at, older, found_refs = list or {}, now, {}, {}
    end
    return listed_rows
  end
  local keyed_set: {string: boolean} = {}
  local keyed_at = -1
  --- The reader's key bindings ([`build.agent_keys`]): the AGENT_KEYS setting, nil where none.
  local function keys_value(): string?
    local value = options.library.value
    if value == nil then return nil end
    return value("AGENT_KEYS")
  end

  local function settings_set(): {string: boolean}
    local now = Clock.monotonic_ns()
    if keyed_at < 0 or now - keyed_at > 1500 * 1000 * 1000 then
      local set, _ = options.library.settings()
      keyed_set, keyed_at = set or {}, now
    end
    return keyed_set
  end
  local function forget_list() listed_at, keyed_at = -1, -1 end

  -- The projects, read again at most once in 1.5 s, as the sessions are.
  local projects_rows: {Sessions.Project} = {}
  local projects_at = -1
  local function projects(): {Sessions.Project}
    local read = options.library.projects
    if read == nil then return {} end
    local now = Clock.monotonic_ns()
    if projects_at < 0 or now - projects_at > 1500 * 1000 * 1000 then
      local list, _ = read()
      projects_rows, projects_at = list or {}, now
    end
    return projects_rows
  end

  --- The kept summary of session `id`, however old; nil where none is kept. A session made a moment ago is read afresh.
  local function summary(id: integer): Sessions.Summary?
    if id <= 0 then return nil end
    for _, one in ipairs(listed()) do
      if one.id == id then return one end
    end
    local memo = older[id]
    if memo is Sessions.Summary then return memo end
    if memo == false then return nil end
    local read = options.library.summary
    if read == nil then
      listed_at = -1
      for _, one in ipairs(listed()) do
        if one.id == id then return one end
      end
      return nil
    end
    local one, _ = read(id)
    if one == nil then older[id] = false else older[id] = one end
    return one
  end

  --- The project session `id` is in: the first where none is known.
  local function project_of(id: integer): integer
    local one = summary(id)
    return if one ~= nil then one.project or HOME else HOME end
  end

  --- The meta session of project `p`: the server's first (the root lane) for its own project, else the newest kept
  --- one its config marks; 0 for none.
  local function meta_of(p: integer): integer
    local first = root.view.session
    if first > 0 and project_of(first) == p then return first end
    local found = 0
    for _, one in ipairs(listed()) do
      if one.meta == true and one.archived ~= true and (one.project or HOME) == p and one.id > found then
        found = one.id
      end
    end
    -- A project's meta older than the sessions the list holds.
    local read = options.library.meta
    if found == 0 and read ~= nil then
      local id, _ = read(p)
      found = id or 0
    end
    return found
  end

  --- The page's address of session `id`: `/` for the server's first meta session.
  local function url_of(id: integer): string
    if id == root.view.session then return "/" end
    return "/s/" .. tostring(id)
  end

  --- The name of project `p`: "" where it is not known.
  local function project_name(p: integer): string
    for _, one in ipairs(projects()) do
      if one.id == p then return one.name end
    end
    return ""
  end
  --- What the chips of the page's log read: a project's name, a session's ref ("web/2"), and the session a ref names.
  local refs: Serve.Refs = {
    project = function(p: integer): string?
      local name = project_name(p)
      return if name ~= "" then name else nil end
    end,
    ref = function(id: integer): string?
      local one = summary(id)
      return if one ~= nil then one.ref else nil end
    end,
    find = function(given: string): integer?
      local lower = given:lower()
      for _, one in ipairs(listed()) do
        if one.ref == lower then return one.id end
      end
      local memo = found_refs[lower]
      if memo is integer then return memo end
      local read = options.library.find_ref
      if memo == false or read == nil then return nil end
      local id, _ = read(lower)
      if id == nil then found_refs[lower] = false else found_refs[lower] = id end
      return id
    end,
  }

  -- Whether a page may link to session `id`: a live one, or one kept in this directory, however old.
  local function known(id: integer): boolean
    for _, lane in ipairs(lanes) do
      if lane.view.session == id then return true end
    end
    return summary(id) ~= nil
  end

  local function ui_publish(lane: Lane, out: View.Out)
    lane.seq = lane.seq + 1
    local data = if out.event == "log" then Serve.link_sessions(out.data, known, root.view.session, refs) else out.data end
    if #data > Serve.MAX_EVENT then
      data = '<div class="note">(a part of ' .. tostring(#data // 1024) .. ' KiB was too long to show)</div>'
    end
    local ev: Sse.Event = { id = tostring(lane.seq), event = out.event, data = data }
    if out.keep then
      -- Past the limits, the kept events start over here, and what came before is drawn from the saved session:
      -- letting the oldest go lost the parts (messages, tool boxes) the later ones update.
      if #lane.kept.events >= Serve.KEPT or lane.kept.total + #data > Serve.KEPT_BYTES then
        lane.kept, lane.cut = new_kept(), lane.saved
      end
      keep_event(lane.kept, ev)
    end
    hub:publish(lane.topic, ev)
  end

  --- The pages connected now, by id (/ui/events gives each its own), and the lane each shows; the newest
  --- PAGES are remembered.
  local PAGES <const> = 200
  local pages: mut {string: Lane} = {}
  local page_order: mut {string} = {}
  local function remember_page(id: string, lane: Lane)
    pages[id] = lane
    page_order[#page_order + 1] = id
    while #page_order > PAGES do
      local gone = table.remove(page_order, 1)
      if gone ~= nil then pages[gone] = nil end
    end
  end
  --- Sends `ev` to one page only: what is for its reader alone, not kept for replay by others.
  local function page_publish(id: string, ev: Sse.Event)
    hub:publish("page:" .. id, ev)
  end

  --- Shows a lane's header: its session and its name.
  local function header_html(lane: Lane): string
    local id = lane.view.session
    if id <= 0 then return "" end
    -- The header names the session; the model, size and cost are the composer's and the meter's.
    -- The id's "#" is the stylesheet's, so it is not linked to the page it is on.
    local text = if lane.name ~= "" then " " .. View.escape(lane.name) else "" end
    -- Its ref ("web/2": its project's key and its number), not its unique id.
    local one = summary(id)
    local ref = if one ~= nil then one.ref else nil end
    local sid_html = if ref ~= nil then '<span class="sid ref" data-id="' .. tostring(id) .. '">' .. View.escape(ref) .. "</span>" else '<span class="sid">' .. tostring(id) .. "</span>" end
    local p = project_of(id)
    local about = if project_name(p) ~= "" then " title=\"project " .. View.escape(project_name(p)) .. '"' else "" end
    -- data-id is the unique id, which the page's script names the session by (times.js's reads): the sid is its ref.
    return '<span id="session" hx-swap-oob="true"' .. about .. ' data-id="' .. tostring(id) .. '">' .. sid_html .. text .. "</span>"
  end
  local function header(lane: Lane)
    if lane.view.session <= 0 then return end
    ui_publish(lane, { event = "log", keep = true, data = header_html(lane) })
  end

  -- A kept session's messages as the log shows them, "" where it has none: set once the library's pictures are
  -- known (past_view's neighbors, below).
  local history_html: function(id: integer): string = function(_id: integer): string return "" end

  local store = options.events

  -- What the reader read and opened, kept for the server in settings.db (Library.hold, a JSON value each), so a
  -- reload, another device and a restart know it. Where the library keeps nothing, they last as long as the server.
  --- A JSON object the server keeps as `name`, read once.
  local function kept_object(name: string): mut {string: Json.Value}
    local held = options.library.held
    local text = if held ~= nil then held(name) else nil end
    if text == nil then return {} end
    local object, _ = Json.decode_object(text)
    local out: mut {string: Json.Value} = {}
    for k, v in pairs(object or {}) do
      out[k] = v
    end
    return out
  end
  local function keep_object(name: string, object: {string: Json.Value})
    local hold = options.library.hold
    if hold == nil then return end
    local text, _ = Json.encode(object)
    if text ~= nil then local _, _ = hold(name, text) end
  end
  --- When the reader last read each session (Unix seconds, by its id as text): what the page saw last of it.
  local reads: mut {string: Json.Value} = kept_object("ui_read")
  local function read_of(id: integer): integer
    return Json.integer_of(reads[tostring(id)]) or 0
  end
  --- What the reader opened (true) or shut (false) by hand ([`View.opened`]), the newest last; at most OPENED kept.
  local OPENED <const> = 2000
  local open_order: mut {string} = {}
  do
    local saved = kept_object("ui_open")
    local list = Json.array_of(saved["order"]) or {}
    local by = Json.object_of(saved["open"]) or {}
    local into: mut {string: boolean} = {}
    for _, one in ipairs(list) do
      if one is string and by[one] is boolean then
        open_order[#open_order + 1] = one
        into[one] = by[one] == true
      end
    end
    View.opened = into
  end

  --- What the reader opened or shut by hand, the newest SHOWN_OPENED, for a page to apply to what it was sent drawn
  --- before (kept events): `<span id="opened" data-keys="{...}">`.
  local SHOWN_OPENED <const> = 300
  local function opened_span(): string
    local recent: mut {string: Json.Value} = {}
    for i = math.max(1, #open_order - SHOWN_OPENED + 1), #open_order do
      local key = open_order[i]
      local v = if key ~= nil then View.opened[key] else nil end
      if key ~= nil and v ~= nil then recent[key] = v end
    end
    local text = Json.encode(recent) or "{}"
    if text == "[]" then text = "{}" end
    return '<span id="opened" hidden hx-swap-oob="true" data-keys="' .. Html.raw_attr(Html.escape_attr(text)) .. '"></span>'
  end

  --- A turn's times, as the server sees them: from the page's send (or the turn's start) to its first words,
  --- and to its end.
  local function turn_times(lane: Lane, was_busy: boolean, line: string)
    if store == nil then return end
    local now = Clock.monotonic_ns()
    if not was_busy and lane.view.busy then
      lane.turn_at = if lane.sent_at > 0 then lane.sent_at else now end
      lane.sent_at, lane.first = 0, false
      if lane.turn_at < now then
        Events.note(store, "turn", "start", (now - lane.turn_at) / 1e6, lane.view.session)
      end
    end
    if lane.turn_at > 0 and not lane.first and line:find('"delta"', 1, true) ~= nil then
      lane.first = true
      Events.note(store, "turn", "first_words", (now - lane.turn_at) / 1e6, lane.view.session)
    end
    if was_busy and not lane.view.busy and lane.turn_at > 0 then
      local object, _ = Json.decode_object(line)
      local trouble = if object ~= nil then object["error"] else nil end
      Events.note(store, "turn", "total", (now - lane.turn_at) / 1e6, lane.view.session, {
        ok = object ~= nil and object["ok"] == true, error = if trouble is string then View.cut(trouble, 200) else Json.null end,
        child = lane ~= root })
      if trouble is string and trouble ~= "" then
        Events.note(store, "error", "turn", nil, lane.view.session, { error = View.cut(trouble, 200) })
      end
      lane.turn_at = 0
    end
  end

  local function ui_feed(lane: Lane, line: string)
    local before = lane.view.session
    local was_busy = lane.view.busy
    local open = lane.view.open
    lane.view.now = Clock.now_ns() // 1000000000
    local outs = View.render(lane.view, line)
    local cut = lane.cut
    for _, out in ipairs(outs) do
      ui_publish(lane, out)
    end
    -- Kept events that started over in this line (ui_publish: past their limits) may update the group that was
    -- open before it. They start over only there, not at each prompt: the saved messages lack what only the log
    -- shows (notes, errors, proposals, reports), so a page drawn from them showed a part of the log.
    if lane.cut ~= cut then lane.cut_open = open end
    -- Each message the session tells of is saved before it is told (cosmic.agent's add).
    if line:find('"message"', 1, true) ~= nil then
      local object, _ = Json.decode_object(line)
      if object ~= nil and (object["type"] == "message" or (object["type"] == "large" and object["of"] == "message")) then
        lane.saved = lane.saved + 1
      end
    end
    turn_times(lane, was_busy, line)
    if line:find('"session"', 1, true) == nil and line:find('"name"', 1, true) == nil and
        line:find('"cleared"', 1, true) == nil then
      return
    end
    local object, _ = Json.decode_object(line)
    local kind = if object ~= nil then object["type"] else nil end
    if object ~= nil and kind == "cleared" then
      -- The context is empty again: the log starts over, on every page that shows it, and a page that loads late
      -- is given only what came after.
      local was = lane.view
      local fresh = View.new()
      fresh.session, fresh.model, fresh.effort = was.session, was.model, was.effort
      lane.view, lane.kept, lane.ran = fresh, new_kept(), {}
      lane.saved, lane.cut, lane.cut_open = 0, 0, 0
      local into = object["into"]
      local where = if into is number then " Its earlier messages are in #" .. tostring(math.tointeger(into)) .. "." else "" end
      -- Not kept: a page that loads afresh is shown it first (snapshot, below).
      lane.intro = '<div id="log" hx-swap-oob="innerHTML"><div class="note">' .. "Context cleared." .. where .. "</div></div>"
      ui_publish(lane, { event = "log", keep = false, data = lane.intro })
      if lane.name ~= "" then header(lane) end
    elseif object ~= nil and kind == "name" then
      local given = object["name"]
      lane.name = if given is string then given else "" end
      header(lane)
    elseif kind == "session" and lane.view.session > 0 then
      if before == 0 then
        -- A session that starts again shows what it said before, ahead of its new turns.
        -- Not kept: a page that loads afresh reads it from the saved messages.
        local loaded, _ = options.library.load(lane.view.session)
        lane.saved = if loaded ~= nil then #loaded.messages else 0 end
        lane.cut = lane.saved
        local earlier = history_html(lane.view.session)
        if earlier ~= "" then ui_publish(lane, { event = "log", keep = false, data = earlier }) end
        -- A session that starts again has the name it was given before.
        local list, _ = options.library.list()
        for _, one in ipairs(list or {}) do
          if one.id == lane.view.session and one.name ~= nil then lane.name = assert(one.name) end
        end
      end
      -- The header shows the session's number in its project, its project's name, and its own name.
      header(lane)
    end
  end

  local called = Palette.called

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
  --- The session a request names: its `x-agent-session` header, else its `s` query; nil where it names none.
  local function named_session(req: Web.Request): string?
    local given = req:header("x-agent-session")
    if given == nil then
      local query, _ = req:query()
      if query ~= nil then given = Url.query_first(query, "s") end
    end
    return given
  end

  local function lane_of(req: Web.Request): Lane?
    local given = named_session(req)
    if given == nil or given == "" then return root end
    local n = id_of(given)
    if n == nil then return nil end
    if n == root.view.session then return root end
    return live(n)
  end

  --- Notes that the page ran `call` in the session of `req`, for its next prompt (its `ran`); at most 20 kept.
  local function ran(req: Web.Request, call: string)
    local lane = lane_of(req)
    if lane == nil then return end
    if #lane.ran >= 20 then table.remove(lane.ran, 1) end
    local said = call:gsub("[%c%]]", " ")
    table.insert(lane.ran, said)
    lane.ran_req, lane.ran_call = req, said
  end

  --- A lane's line of the page's tree of live sessions: its state, in words.
  local function state_of(lane: Lane): string
    if lane.ended then return "ended" end
    if lane.view.busy then return "working" end
    if lane.view.session == 0 then return "starting" end
    return "idle"
  end

  --- The sessions that are kept, not archived and not live, newest first, by id, with their first prompt: siblings of
  --- the meta session (the root lane), each of which wakes as its page opens.
  --- Those of project `p` alone (less its meta session), where it is given.
  local function asleep(p?: integer): {Sessions.Summary}
    local out: mut {Sessions.Summary} = {}
    local id = root.view.session
    if id == 0 then return out end
    local meta = if p ~= nil then meta_of(p) else id end
    for _, one in ipairs(listed()) do
      if one.id ~= id and one.id ~= meta and live(one.id) == nil and one.archived ~= true and
          (p == nil or (one.project or HOME) == p) then
        out[#out + 1] = one
      end
    end
    return out
  end

  --- As [`lane_of`], but a session that is asleep (a server that started again under an open page) is started again
  --- first, so its open page goes on.
  local function lane_for(req: Web.Request): Lane?
    local lane = lane_of(req)
    if lane ~= nil then return lane end
    local wake = options.wake
    if wake == nil then return nil end
    local n = id_of(named_session(req))
    if n == nil then return nil end
    -- A server that just started knows its sessions once the meta session names itself: a page that comes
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
    if kept_too ~= false then keep_event(kept, ev) end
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

  --- The answer to a command or setting that did not come from the page (`what` names it).
  local function not_from_page(what: string): Web.Response
    return Web.text(what .. " comes from the page\n", { status = 403 })
  end

  --- The page's time zone, from its agent_tz cookie (times.js sets it to the device's zone name): nil where it has
  --- none or names no zone the binary carries, which is UTC.
  local function zone_of(req: Web.Request): Time.Zone?
    local name = Cookies.parse(req:header("cookie"))["agent_tz"]
    if name == nil or name == "" or #name > 64 then return nil end
    local zone, _ = Time.zone(name)
    return zone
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

  --- Sends the page to `url`: a whole load for htmx (HX-Redirect), else a redirect. To a live or asleep session's
  --- page ("/" or "/s/<id>") it says which (X-Agent-Switch: its id, "" for "/"): the page goes there in place, with a
  --- new event stream (which wakes one asleep), and loads none of its files again.
  local function go_to(req: Web.Request, url: string): Web.Response
    local res, bad = Htmx.redirect_to(req, url)
    if res == nil then return ui_fail(tostring(bad)) end
    if url == "/" then
      Web.set_header(res, "x-agent-switch", "")
    else
      local n = id_of(url:match("^/s/(%d+)$") or "")
      local switchable = n ~= nil and live(n) ~= nil
      if n ~= nil and not switchable then
        for _, one in ipairs(asleep()) do
          if one.id == n then switchable = true end
        end
      end
      if n ~= nil and switchable then Web.set_header(res, "x-agent-switch", tostring(n)) end
    end
    return res
  end

  --- To the page of the project `given` names (its id, or its name in any case): its meta session's, which starts
  --- where it has none. A name no project has makes one, unless `found_only` (a link, not a command).
  local function to_project(req: Web.Request, given: string, found_only?: boolean): Web.Response
    local wanted = given:match("^%s*(.-)%s*$") or ""
    if wanted == "" then return ui_fail("name a project: /projects lists them") end
    local p = 0
    for _, one in ipairs(projects()) do
      if p == 0 and (tostring(one.id) == wanted or one.name:lower() == wanted:lower()) then
        p = one.id
      end
    end
    if p == 0 then
      local make = options.library.new_project
      if found_only == true or make == nil then
        if Htmx.partial(req) then return ui_fail("no project " .. wanted) end
        return Web.text("no project " .. wanted .. "\n", { status = 404 })
      end
      local made, why = make(wanted)
      if made == nil then return ui_fail("the project: " .. why) end
      p = made
      projects_at = -1
      ran(req, "/project " .. wanted .. " (made project " .. tostring(made) .. ")")
    end
    local meta = meta_of(p)
    if meta == 0 then
      local found = options.found
      if found == nil then return ui_fail("this page starts no meta session") end
      local id, why = found(p)
      if id == nil then return ui_fail("the project's meta session: " .. why) end
      meta = id
      forget_list()
    end
    return go_to(req, url_of(meta))
  end

  --- A fork from a prompt: a new session that holds what came before the prompt, opened live. `given`
  --- names the prompt: "turn <n>", the nth message from the person this run of the request's live session
  --- showed (View's data-turn), or "<session> seq <n>", the nth message of a kept session (data-seq).
  local function fork_from(req: Web.Request, given: string): Web.Response
    local fork, wake = options.library.fork, options.wake
    if fork == nil or wake == nil then return ui_fail("this page forks no session") end
    if root.view.session == 0 then return ui_fail("the meta session has not started") end
    local session, seq_text = given:match("^(%d+) seq (%d+)$")
    local turn = given:match("^turn (%d+)$")
    local lane = lane_of(req) or root
    local id = if session ~= nil then id_of(session) elseif turn ~= nil then lane.view.session else nil end
    if id == nil or id == 0 then return ui_fail("name the prompt to fork from") end
    local loaded, why = options.library.load(id)
    if loaded == nil then return ui_fail(why) end
    local at: integer? = if seq_text ~= nil then id_of(seq_text) else nil end
    if turn ~= nil then
      -- The run showed the last of the session's messages from the person: count back from them.
      local from_person: mut {integer} = {}
      for i, one in ipairs(loaded.messages) do
        local m = Json.object_of(one)
        local blocks = if m ~= nil then Json.array_of(m["content"]) else nil end
        local first = if blocks ~= nil then Json.object_of(blocks[1]) else nil end
        if m ~= nil and m["role"] == "user" and not (first ~= nil and first["type"] == "tool_result") then
          from_person[#from_person + 1] = i
        end
      end
      local back = lane.view.prompts - (id_of(turn) or 0)
      at = if back >= 0 then from_person[#from_person - back] else nil end
    end
    if at == nil or at < 1 or at > #loaded.messages then
      return ui_fail("that prompt is not in session #" .. tostring(id))
    end
    local made, fork_why = fork(id, at - 1, if lane.view.session == id and lane.view.model ~= "" then lane.view.model else loaded.model end, 0)
    if made == nil then return ui_fail("the fork: " .. fork_why) end
    local rename = options.library.rename
    if rename ~= nil then local _, _ = rename(made, "fork of #" .. tostring(id)) end
    local ok, wake_why = wake(made, 0)
    if not ok then
      return ui_fail("session #" .. tostring(made) .. " did not start: " .. wake_why)
    end
    return go_to(req, "/s/" .. tostring(made))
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
    if store ~= nil then
      if kind == "prompt" then lane.sent_at = Clock.monotonic_ns() end
      Events.note(store, "cmd", kind, nil, lane.view.session, { images = if images ~= nil and #images > 0 then #images else Json.null end })
    end
    local line = if text == nil then Json.encode({ type = kind })
      elseif images ~= nil and #images > 0 then Json.encode({ type = kind, text = text, images = Json.array(images) })
      else Json.encode({ type = kind, text = text }) end
    if kind == "resume" and lane.view.busy then return ui_fail("a turn is on") end
    local ok, trouble = lane.send(assert(line))
    if not ok then return ui_fail("the session: " .. trouble) end
    -- The rpc tells no start of a resumed turn: the view hears of it here, so a failed turn's cell says Retrying.
    if kind == "resume" then ui_feed(lane, '{"type":"retry"}') end
    return Web.empty(204)
  end

  --- What a function prints, added to the end of the log.
  --- /connect's settings: the secret each service keeps, and what it is called.
  local CONNECT: {string: {string}} = {
    github = { "GITHUB_TOKEN", "GitHub", "token" },
    openrouter = { "OPENROUTER_API_KEY", "OpenRouter", "key" },
    anthropic = { "ANTHROPIC_API_KEY", "Anthropic", "key" },
    ["anthropic-admin"] = { "ANTHROPIC_ADMIN_KEY", "Anthropic admin", "key" },
  }

  --- A function's result as the log shows it, kept with the lane's events so a page that loads afresh shows it too.
  --- No secret is kept or shown: the saved ones (/connect's) are cut out of it, whatever made it.
  local function fn_html(req: Web.Request, name: string, body: string): string
    local value = options.library.value
    if value ~= nil then
      for _, spec in pairs(CONNECT) do
        local secret = value(spec[1]!)
        if secret ~= nil and #secret >= 8 then
          local at = body:find(secret, 1, true)
          while at ~= nil do
            body = body:sub(1, at - 1) .. "(a secret)" .. body:sub(at + #secret)
            at = body:find(secret, at, true)
          end
        end
      end
    end
    -- The lane's view keeps the run of function rows: the newest open, the ones before it folded.
    local lane = lane_of(req)
    local html = if lane ~= nil then View.fn_add(lane.view, name, body) else View.fn(name, body) end
    if lane ~= nil and lane.ran_req == req then lane.view.shown[lane.ran_call] = true end
    if lane ~= nil then
      -- Kept, not sent to the other pages open on the lane: the page that asked shows the answer itself.
      if #lane.kept.events >= Serve.KEPT or lane.kept.total + #html > Serve.KEPT_BYTES then
        lane.kept, lane.cut, lane.cut_open = new_kept(), lane.saved, lane.view.open
      end
      keep_event(lane.kept, { event = "log", data = html })
    end
    return html
  end

  local function to_log(req: Web.Request, name: string, body: string): Web.Response
    local res = ui_html(fn_html(req, name, body))
    local ok, _ = Htmx.apply(res, { retarget = "#log", reswap = "beforeend" })
    if not ok then return ui_fail("the log") end
    return res
  end

  --- What /connect prints with no token: where each service stands, or one service's, with what connects it.
  --- `saved` names the service whose secret was just saved: its row says new sessions use it.
  local function connections(only?: string, saved?: string): string?, string
    local set, why = options.library.settings()
    if set == nil then return nil, "the settings: " .. why end
    local rows: mut {View.Connection} = {}
    for _, name in ipairs({ "github", "openrouter", "anthropic", "anthropic-admin" }) do
      if only == nil or only == name then
        local spec = CONNECT[name]!
        local setting, label = spec[1]!, spec[2]!
        local has = set[setting] == true
        local row: View.Connection = { name = label, connected = has,
          state = if has then "connected (a " .. spec[3]! .. " is saved)" else "not connected" end,
          action = if has then View.cmd("/connect " .. name .. " off") .. " forgets it." else nil end }
        if name == "github" then
          local sign_in = options.library.github
          local st = if sign_in ~= nil then sign_in.state() else nil end
          if st ~= nil and st.state == "in" then
            row.connected, row.state = true, "signed in as " .. (st.login or "?")
            row.action = if has then "A saved token is used first; " .. View.cmd("/connect github off") .. " forgets it." else nil end
          elseif not has then
            row.action = "Run " .. View.cmd("/connect github") .. " to sign in, or " .. View.cmd("/connect github <token>") .. " to save a token."
          end
        elseif name == "openrouter" and not has then
          row.action = '<a href="/ui/openrouter/start">Sign in with OpenRouter</a>, or run ' .. View.cmd("/connect openrouter <key>") .. "."
        elseif name == "anthropic" and not has then
          row.action = View.out_link("https://console.anthropic.com/settings/keys", "Get a key") .. ", then run " ..
            View.cmd("/connect anthropic <key>") .. "."
        elseif name == "anthropic-admin" and not has then
          row.state = "not connected: the agent reads no organization cost"
          row.action = View.out_link("https://console.anthropic.com/settings/admin-keys", "Get an Admin API key") ..
            ", then run " .. View.cmd("/connect anthropic-admin <key>") .. "."
        end
        if has and saved == name then
          row.action = "New sessions use it. " .. (row.action or "")
        end
        rows[#rows + 1] = row
      end
    end
    local note = ""
    if note == "" and options.started ~= nil and not options.started() then
      note = "The session starts once an API key is set: /connect anthropic <key>."
    end
    return View.connections(rows, note), ""
  end

  --- /connect [service [token | off]]. A token is kept, never printed, and never told to the model: the log and
  --- the next prompt say only that one was saved.
  local function connect(req: Web.Request, given: string): Web.Response
    local service, tail = given:match("^%s*(%S+)%s*(.-)%s*$")
    local rest = tail or ""
    if service == nil or service == "" then
      ran(req, "/connect")
      local html, why = connections()
      if html == nil then return ui_fail(why) end
      return to_log(req, "connect", html)
    end
    service = service:lower()
    local spec = CONNECT[service]
    if spec == nil then
      return ui_fail("/connect knows github, openrouter, anthropic and anthropic-admin, not " .. service)
    end
    local setting, secret = spec[1]!, spec[3]!
    local changed = options.changed
    if rest == "off" then
      ran(req, "/connect " .. service .. " off")
      local ok, why = options.library.set(setting, nil)
      if not ok then return ui_fail(why) end
      local sign_in = options.library.github
      if service == "github" and sign_in ~= nil then
        local out_ok, out_why = sign_in.logout()
        if not out_ok then return ui_fail(out_why) end
      end
      if changed ~= nil then changed() end
      local html, hwhy = connections(service)
      if html == nil then return ui_fail(hwhy) end
      return to_log(req, "connect " .. service, html)
    end
    if rest == Serve.SECRET then
      -- The page puts the secret here from the line as it posts; it never did.
      return ui_fail("type the " .. secret .. " in the line, then pick its row")
    end
    if rest ~= "" then
      if #rest > Settings.MAX_VALUE or rest:find("%s") ~= nil then
        return ui_fail("a " .. secret .. " is one word, with a limit in bytes of " .. tostring(Settings.MAX_VALUE))
      end
      ran(req, "/connect " .. service .. " (a " .. secret .. " was saved)")
      local ok, why = options.library.set(setting, rest)
      if not ok then return ui_fail(why) end
      if changed ~= nil then changed() end
      local html, hwhy = connections(service, service)
      if html == nil then return ui_fail(hwhy) end
      return to_log(req, "connect " .. service, html)
    end
    ran(req, "/connect " .. service)
    if service == "github" then
      local sign_in = options.library.github
      local set, _ = options.library.settings()
      if sign_in ~= nil and (set == nil or set[setting] ~= true) then
        local st = sign_in.state()
        -- Not signed in: start the sign-in at once, so the code is in the log.
        if st.state == "out" then
          local started, why = sign_in.start()
          if started == nil then return ui_fail(why) end
          st = started
        end
        return to_log(req, "connect github", View.github(st))
      end
    end
    local html, why = connections(service)
    if html == nil then return ui_fail(why) end
    return to_log(req, "connect " .. service, html)
  end

  --- /branch-prefix [prefix]: the allowed namespace for branches this agent pushes.
  local function branch_prefix(req: Web.Request, given: string): Web.Response
    local value = options.library.value
    if given == "" then
      ran(req, "/branch-prefix")
      local prefix = if value ~= nil then value("COSMIC_AGENT_BRANCH_PREFIX") else nil end
      return to_log(req, "branch-prefix", "<p>Branches the agent pushes start with " ..
          View.cmd(prefix or "agent/") .. ". /branch-prefix &lt;prefix/&gt; sets it.</p>")
    end
    local prefix = given:match("^%s*(.-)%s*$") or ""
    if prefix:sub(-1) ~= "/" or prefix:find("^[%w._/-]+$") == nil or prefix:find("..", 1, true) ~= nil or
        prefix:find("//", 1, true) ~= nil or prefix:find("^[-/.]") ~= nil or prefix:find("/[.]") ~= nil then
      return ui_fail("/branch-prefix takes a branch prefix ending with /, for example /branch-prefix cosmic-agent/")
    end
    ran(req, "/branch-prefix " .. prefix)
    local ok, why = options.library.set("COSMIC_AGENT_BRANCH_PREFIX", prefix)
    if not ok then return ui_fail(why) end
    local changed = options.changed
    if changed ~= nil then changed() end
    return to_log(req, "branch-prefix", "<p>Branches the agent pushes now start with " .. View.cmd(prefix) ..
        ". New sessions use it; restart existing sessions to pick it up.</p>")
  end

  --- /context [tokens]: the session length to aim for, shown or set.
  local function context_target(req: Web.Request, given: string): Web.Response
    local value = options.library.value
    if given == "" then
      ran(req, "/context")
      local now = Usage.target(if value ~= nil then value("CONTEXT_TARGET") else nil end)
      return to_log(req, "context", '<p>The session length to aim for is ' .. plural.count(now, "token") .. '. /context &lt;tokens&gt; sets it.</p>')
    end
    local n = math.tointeger(tonumber((given:gsub("[,_]", ""))))
    if n == nil or n <= 0 then
      return ui_fail("/context takes a number of tokens: /context 250000")
    end
    ran(req, "/context " .. tostring(n))
    local ok, why = options.library.set("CONTEXT_TARGET", tostring(n))
    if not ok then return ui_fail(why) end
    local changed = options.changed
    if changed ~= nil then changed() end
    return to_log(req, "context", "<p>The session length to aim for is now " .. plural.count(n, "token") .. ".</p>")
  end

  --- /model --default [name] and /effort --default [value]: the default of new sessions, shown, set or (as `reset`)
  --- cleared. It is the AGENT_MODEL or AGENT_EFFORT setting; a flag still wins, and the session open is not changed.
  local function saved_default(req: Web.Request, cmd: string, rest: string): Web.Response
    local setting = if cmd == "model" then "AGENT_MODEL" else "AGENT_EFFORT" end
    local value = options.library.value
    local said = "/" .. cmd .. " --default"
    if rest ~= "" then said = said .. " " .. rest end
    if rest == "" then
      ran(req, said)
      local now = if value ~= nil then value(setting) else nil end
      -- Only a value that would be taken is shown, so what is printed has no markup.
      if now ~= nil then
        local fit, _ = Config.default(cmd, now)
        if not fit then now = nil end
      end
      local shown = if now ~= nil then now else "not set" end
      return to_log(req, cmd, "<p>The default " .. cmd .. " is " .. shown ..
          ". " .. said .. " &lt;" .. cmd .. "&gt; sets it; reset clears it.</p>")
    end
    local wanted: string? = rest
    if rest == "reset" then
      wanted = nil
    else
      local ok, why = Config.default(cmd, rest)
      if not ok then return ui_fail(why) end
    end
    ran(req, said)
    local ok, why = options.library.set(setting, wanted)
    if not ok then return ui_fail(why) end
    local changed = options.changed
    if changed ~= nil then changed() end
    local starts = "start with the built-in " .. cmd
    if wanted ~= nil then starts = "start with " .. cmd .. " " .. wanted end
    return to_log(req, cmd, "<p>New sessions " .. starts .. ", unless a flag says otherwise.</p>")
  end

  local function ui_github(st: Serve.GithubState?, why?: string): Web.Response
    local sign_in = options.library.github
    if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
    local shown = st or sign_in.state()
    return ui_html(View.github(shown, if st == nil then why else nil end))
  end

  --- A kept session as the page shows it, read only, by its id as the URL gives it.
  local function past_view(given: string): string?, string
    local id = id_of(given)
    if id == nil then return nil, "a session's id is a number" end
    local loaded, why = options.library.load(id)
    if loaded == nil then return nil, why end
    remember_pictures(loaded.messages)
    local html: mut {Json.Value} = {}
    for i, m in ipairs(loaded.messages) do
      html[i] = message_html(m) or ""
    end
    -- Its own effort, where its config keeps one, for the composer bar on its page.
    local effort = ""
    local lookup = options.library.config
    if lookup ~= nil then
      local config, _ = lookup(id)
      if config ~= nil then effort = config.effort or "" end
    end
    local shown_page = View.past(id, loaded.model, loaded.messages, html, options.wake ~= nil and live(id) == nil, effort, loaded.ats)
    -- Its bar names its ref ("web/2"), not its unique id.
    local one = summary(id)
    if one ~= nil and one.ref ~= nil then
      shown_page = (shown_page:gsub('<span class="sid">' .. tostring(id) .. "</span>", '<span class="sid ref" data-id="' .. tostring(id) .. '">' .. View.escape(one.ref) .. "</span>", 1))
    end
    return Serve.link_sessions(shown_page, known, root.view.session, refs), ""
  end

  history_html = function(id: integer): string
    local loaded, _ = options.library.load(id)
    if loaded == nil or #loaded.messages == 0 then return "" end
    remember_pictures(loaded.messages)
    local html: mut {Json.Value} = {}
    for i, m in ipairs(loaded.messages) do
      html[i] = message_html(m) or ""
    end
    return View.history(id, loaded.messages, html, loaded.ats)
  end

  --- What a page that loads afresh is given ahead of its lane's kept events: the session's saved messages up to
  --- where those start (the session's start in this server, or where they last went past their limits), then the header
  --- and the totals as they are now. The messages come from the bottom up: first the last of them (at most [`Serve.TAIL`]),
  --- which the page draws at its end, then the earlier ones, each event at most half [`Serve.MAX_EVENT`], put above
  --- what the log has. So the page shows its end first and never scrolls there.
  local function snapshot(lane: Lane): {Sse.Event}
    local out: mut {Sse.Event} = {}
    local id = lane.view.session
    if id <= 0 then return out end
    -- "Context cleared" is the log's first line: alone, it is the log; with messages, it goes above them.
    local intro = if lane.intro ~= "" then Serve.link_sessions(lane.intro, known, root.view.session, refs) else "" end
    local loaded, _ = options.library.load(id)
    local messages: {Json.Value} = if loaded ~= nil then loaded.messages else {} end
    local upto = lane.cut
    local slice: mut {Json.Value} = {}
    for i, m in ipairs(messages) do
      if i <= upto then slice[#slice + 1] = m end
    end
    if intro ~= "" and (#slice == 0 or not intro:find('^<div id="log" hx%-swap%-oob="innerHTML">')) then
      out[#out + 1] = { event = "log", data = intro }
    end
    if #slice > 0 then
      remember_pictures(slice)
      local html: mut {Json.Value} = {}
      for i, m in ipairs(slice) do
        html[i] = message_html(m) or ""
      end
      local open = if lane.cut_open ~= 0 then lane.cut_open else nil end
      local parts: mut {string} = {}
      local note = lane.intro:match('^<div id="log" hx%-swap%-oob="innerHTML">(.*)</div>$')
      if note ~= nil then parts[1] = note end
      for _, part in ipairs(View.history_parts(id, slice, html, open, if loaded ~= nil then loaded.ats else nil end, read_of(id))) do
        parts[#parts + 1] = part
      end
      -- From the end: each event takes parts while they fit its limit (at least one part).
      local last, limit, bottom = #parts, Serve.TAIL, true
      while last >= 1 do
        local first, size = last, #parts[last]!
        while first > 1 and size + #parts[first - 1]! <= limit do
          first = first - 1
          size = size + #parts[first]!
        end
        local data = Serve.link_sessions(table.concat(parts, "", first, last), known, root.view.session, refs)
        if #data > Serve.MAX_EVENT then
          data = '<div class="note">(a part of ' .. tostring(#data // 1024) .. ' KiB was too long to show)</div>'
        end
        -- The bottom goes into the empty log; what came before it goes above.
        if not bottom then data = '<div id="log" hx-swap-oob="afterbegin">' .. data .. "</div>" end
        out[#out + 1] = { event = "log", data = data }
        last, limit, bottom = first - 1, Serve.MAX_EVENT // 2, false
      end
    end
    local now: Sse.Event = { event = "log", data = header_html(lane) .. View.meta(lane.view) }
    out[#out + 1] = now
    return out
  end

  --- Every session as the list and detail views show it: the live ones, then the asleep ones, then the archived ones.
  --- Those of project `p` alone, where it is given.
  local function session_rows(archived_too: boolean, here: integer, p?: integer): {View.Row}
    local out: mut {View.Row} = {}
    local all, _ = options.library.list()
    local list: mut {Sessions.Summary} = {}
    for _, one in ipairs(all or {}) do
      if p == nil or (one.project or HOME) == p then list[#list + 1] = one end
    end
    local by: mut {integer: Sessions.Summary} = {}
    for _, one in ipairs(all or {}) do
      by[one.id] = one
    end
    local seen: mut {integer: boolean} = {}
    local can_archive = options.library.archive ~= nil
    for _, lane in ipairs(lanes) do
      local id = lane.view.session
      local k = by[id]
      if id > 0 and (p == nil or (if k ~= nil then k.project or HOME else project_of(id) end) == p) then
        seen[id] = true
        out[#out + 1] = { id = id, title = called(lane.name, if k ~= nil then k.first else "" end), kind = "live", state = state_of(lane),
          started = if k ~= nil then k.started else "" end, model = lane.view.model, messages = if k ~= nil then k.messages else 0 end,
          cost = if k ~= nil then k.cost else 0 end, context = if k ~= nil then k.context else 0 end, first = if k ~= nil then k.first else "" end,
          parent = if k ~= nil then k.parent else nil end, can_continue = false, can_archive = false, here = id == here,
          number = if k ~= nil then k.number else nil end, ref = if k ~= nil then k.ref else nil end,
          url = url_of(id), unread = k ~= nil and (k.last or 0) > read_of(id) }
      end
    end
    for _, one in ipairs(list) do
      if seen[one.id] == nil and (archived_too or one.archived ~= true) then
        local kind = if one.archived == true then "archived" elseif one.id ~= root.view.session then "asleep" else "" end
        out[#out + 1] = { id = one.id, title = called(one.name, one.first), kind = kind, state = "", started = one.started, model = one.model,
          messages = one.messages, cost = one.cost, context = one.context, first = one.first, parent = one.parent,
          can_continue = options.wake ~= nil, can_archive = can_archive, here = false,
          unread = (one.last or 0) > read_of(one.id), number = one.number, ref = one.ref }
      end
    end
    return out
  end

  --- The session a request's page shows: the id of its URL (`/s/<id>`, as htmx's HX-Current-URL names it), else
  --- its live session's.
  local function viewing(req: Web.Request, lane: Lane): integer
    local current = req:header("hx-current-url") or ""
    local id = current:match("^https?://[^/]+/s/(%d+)") or current:match("^/s/(%d+)")
    local n = if id ~= nil then math.tointeger(tonumber(id)) else nil end
    return n or lane.view.session
  end

  --- What the palette offers now ([`build.agent_palette`]), from what this request's page and the server hold.
  --- The project of the session a request's page shows.
  local function request_project(req: Web.Request): integer
    return project_of(viewing(req, lane_of(req) or root))
  end

  local function palette_input(req: Web.Request, q: string, lane: Lane, theme: string): Palette.Input
    -- The page's project alone: its meta session first, then its other live sessions.
    local p = project_of(viewing(req, lane))
    local meta = meta_of(p)
    local live_rows: mut {Palette.Live} = {}
    local working = 0
    for _, one in ipairs(lanes) do
      local id = one.view.session
      if id > 0 and project_of(id) == p then
        local k = summary(id)
        local row: Palette.Live = { id = id, name = one.name, task = one.task, state = state_of(one),
          number = if k ~= nil then k.number else nil end, ref = if k ~= nil then k.ref else nil end }
        if id == meta then table.insert(live_rows, 1, row) else live_rows[#live_rows + 1] = row end
        if id ~= meta and one.view.busy and not one.ended then working = working + 1 end
      end
    end
    local sessions: mut {Sessions.Summary} = {}
    for _, one in ipairs(listed()) do
      if (one.project or HOME) == p then sessions[#sessions + 1] = one end
    end
    local shown_projects: mut {Palette.Project} = {}
    for _, one in ipairs(projects()) do
      shown_projects[#shown_projects + 1] = { id = one.id, name = one.name, sessions = one.sessions, here = one.id == p }
    end
    local settings = settings_set()
    return {
      q = q, theme = theme, reveal = Cookies.parse(req:header("cookie"))["agent_reveal"],
      times = Cookies.parse(req:header("cookie"))["agent_times"], keys = keys_value(), clock = prefs_of(req).clock, view = lane.view, can_sleep = lane ~= root and not lane.ended and lane.close ~= nil,
      can_restart = options.restart ~= nil,
      live = live_rows, working = working, asleep = asleep(p), sessions = sessions, shown = viewing(req, lane),
      root = meta, models = options.library.models, projects = shown_projects, can_project = options.library.new_project ~= nil,
      keyed = settings["OPENROUTER_API_KEY"] == true,
      can_wake = options.wake ~= nil, can_archive = options.library.archive ~= nil,
      can_rename = options.library.rename ~= nil, can_spawn = options.spawn ~= nil, events = store ~= nil,
    }
  end
  local function palette_items(req: Web.Request, q: string, lane: Lane, theme: string): {View.Item}
    return Palette.items(palette_input(req, q, lane, theme))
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
    Web.get("/events", function(req: Web.Request): Web.Response
      local after = Sse.last_event_id(req)
      -- A page that loads fresh is given all that is kept, and joins the hub
      -- in the same step, so that nothing is between.
      local initial: {Sse.Event} = {}
      if after == nil then
        local copy: mut {Sse.Event} = {}
        for i, ev in ipairs(kept.events) do
          copy[i] = ev
        end
        initial = copy
      end
      local sub, why = hub:subscribe({ TOPIC }, { after = after })
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 1000, initial = initial })
    end),
    Web.post("/command", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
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
      local lane = lane_for(req)
      if lane == nil then return Web.text("no such live session\n", { status = 404 }) end
      -- Each connection is a page of its own: its id comes first (into <span id="page">), the page sends it back
      -- as x-agent-page, and its own topic reaches it alone ([`page_publish`]).
      local page_id = random_text():sub(1, 16):gsub("[^%w]", "x")
      remember_page(page_id, lane)
      local initial: mut {Sse.Event} = { { event = "log", data = '<span id="page" hidden data-page="' .. page_id .. '" hx-swap-oob="true"></span>' ..
          opened_span() } }
      -- An id past the lane's last is a server's that ran before this one (or a lane's that ended): the page
      -- starts again from what is kept, or it would skip this server's first events.
      local last = if after ~= nil then math.tointeger(tonumber(after)) else nil end
      if last ~= nil and last > lane.seq then after = nil end
      if after == nil then
        initial[#initial + 1] = { event = "log", data = View.clear() }
        for _, ev in ipairs(snapshot(lane)) do
          initial[#initial + 1] = ev
        end
        for _, ev in ipairs(lane.kept.events) do
          initial[#initial + 1] = ev
        end
      end
      local sub, why = hub:subscribe({ lane.topic, "page:" .. page_id }, { after = after })
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 1000, initial = initial })
    end),
    Web.post("/ui/send", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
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
      if #lane.ran > 0 then
        local lines: mut {string} = {}
        for _, call in ipairs(lane.ran) do
          lines[#lines + 1] = "[you ran " .. call .. "]"
        end
        text = table.concat(lines, "\n") .. "\n" .. text
        lane.ran = {}
      end
      -- When and where the reader sent it, so the session knows their local time: a last line the log does not show.
      local sent = Serve.sent_line(Clock.now_ns(), zone_of(req), prefs_of(req).tz)
      if sent ~= "" then text = text .. "\n\n" .. sent end
      return ui_send(lane, if lane.view.busy then "steer" else "prompt" end, text, images)
    end),
    -- A picture for the composer: its bytes as the body, its type from its first bytes. The answer is its sha, which the page makes a chip of.
    Web.post("/ui/image", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a picture") end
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
        local id = id_of(given)
        if id ~= nil then
          local loaded, _ = options.library.load(id)
          if loaded ~= nil then remember_pictures(loaded.messages) end
          held = pictures[sha]
        end
      end
      if held == nil then return Web.text("no such picture\n", { status = 404 }) end
      return Web.text(held.data, { headers = { ["content-type"] = held.media, ["cache-control"] = "private, max-age=86400, immutable" } })
    end),
    -- What the page read of a session: the newest stamp it has shown, in view, while visible (times.js). Every
    -- other page of that session drops its "New" line, since the reader has seen what follows it.
    Web.post("/ui/read", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a read") end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local id = id_of(Url.query_first(form, "session") or "")
      local at = math.tointeger(tonumber(Url.query_first(form, "at") or ""))
      local now = Clock.now_ns() // 1000000000
      if id == nil or id <= 0 or at == nil or at <= 0 then
        return Web.text("name a session and a time\n", { status = 400 })
      end
      if at > now then at = now end
      if at > read_of(id) then
        reads[tostring(id)] = at
        keep_object("ui_read", reads)
        forget_list()
      end
      local from = req:header("x-agent-page") or ""
      for one, lane in pairs(pages) do
        if one ~= from and lane.view.session == id then
          -- Into <span id="read">, which every page has (an oob swap that finds no target reloads the page).
          page_publish(one, { event = "log", data = '<span id="read" hidden hx-swap-oob="true" data-at="' .. tostring(at) .. '"></span>' })
        end
      end
      return Web.empty(204)
    end),
    -- A box or a group the reader opened or shut by hand (key as [`View.opened`] says), drawn so from then on.
    Web.post("/ui/open", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("an open") end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local key = Url.query_first(form, "key") or ""
      local open = Url.query_first(form, "open")
      if #key > 200 or key:match("^g?:?t%-[%w_%-]+:?%a*$") == nil or (open ~= "1" and open ~= "0") then
        return Web.text("name a box and open 1 or 0\n", { status = 400 })
      end
      for i, one in ipairs(open_order) do
        if one == key then
          table.remove(open_order, i)
          break
        end
      end
      open_order[#open_order + 1] = key
      local by = View.opened
      by[key] = open == "1"
      while #open_order > OPENED do
        local gone = table.remove(open_order, 1)
        if gone ~= nil then by[gone] = nil end
      end
      local object: mut {string: Json.Value} = {}
      for k, v in pairs(by) do
        object[k] = v
      end
      keep_object("ui_open", { order = Json.array(open_order), open = object })
      -- The reader's other pages open or shut it too.
      local from = req:header("x-agent-page") or ""
      local span = opened_span()
      for one, _ in pairs(pages) do
        if one ~= from then page_publish(one, { event = "log", data = span }) end
      end
      return Web.empty(204)
    end),
    Web.post("/ui/stop", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "abort")
    end),
    Web.post("/ui/resume", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "resume")
    end),
    Web.post("/ui/do", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      forget_list()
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
      if cmd == "reveal" then
        -- A reply's words one by one ("on"), or whole blocks ("off"); reveal.js reads the cookie as the page loads.
        if given ~= "on" and given ~= "off" then
          return ui_fail("reveal is on or off, not " .. given)
        end
        local res = ui_html("")
        local ok, trouble = Cookies.set(res, "agent_reveal", given, { secure = secure, same_site = "Strict", path = "/", max_age = 400 * 86400, http_only = false })
        if not ok then return ui_fail(tostring(trouble)) end
        local applied, bad = Htmx.apply(res, { trigger = { { name = "reveal", detail = { mode = if given == "on" then "words" else "off" end } } } })
        if applied == nil then return ui_fail(tostring(bad)) end
        return applied
      end
      if cmd == "clock" then
        -- How times are written: "12", "24", or "auto" (the locale's own); times.js reads <html data-clock>.
        if given ~= "12" and given ~= "24" and given ~= "auto" then
          return ui_fail("clock is 12, 24 or auto, not " .. given)
        end
        local res = ui_html("")
        local value = if given == "auto" then "" else given end
        local ok, trouble = Cookies.set(res, "agent_clock", value, { secure = secure, same_site = "Strict", path = "/",
          max_age = if value == "" then 0 else 400 * 86400 end, http_only = false })
        if not ok then return ui_fail(tostring(trouble)) end
        local applied, bad = Htmx.apply(res, { trigger = { { name = "clock", detail = { clock = value } } } })
        if applied == nil then return ui_fail(tostring(bad)) end
        return applied
      end
      if cmd == "times" then
        -- Every message's time shown ("on"), or only on hover and on the marked prompt ("off"); times.js reads the cookie.
        if given ~= "on" and given ~= "off" then
          return ui_fail("times is on or off, not " .. given)
        end
        local res = ui_html("")
        local ok, trouble = Cookies.set(res, "agent_times", given, { secure = secure, same_site = "Strict", path = "/", max_age = 400 * 86400, http_only = false })
        if not ok then return ui_fail(tostring(trouble)) end
        local applied, bad = Htmx.apply(res, { trigger = { { name = "times", detail = { on = given == "on" } } } })
        if applied == nil then return ui_fail(tostring(bad)) end
        return applied
      end
      if cmd == "keys" then
        -- "/keys up C-k ArrowUp" binds an action's keys ("/keys up" alone gives back its defaults), "/keys reset [up]"
        -- gives back one or all. They are the AGENT_KEYS setting (settings.db), so every browser has them; the page
        -- gets the new table now.
        local over: mut {string: {string}} = {}
        for k, list in pairs(Keys.parse(keys_value())) do
          over[k] = list
        end
        local name, found_rest = given:match("^(%S+)%s*(.-)%s*$")
        local rest = found_rest or ""
        if name == "reset" then
          if rest == "" then
            over = {}
          elseif Keys.find(rest) ~= nil then
            over[rest] = nil
          else
            return ui_fail("no action " .. rest)
          end
        elseif name ~= nil and Keys.find(name) ~= nil then
          local keys: mut {string} = {}
          for spec in rest:gmatch("%S+") do
            if not Keys.valid(spec) then return ui_fail("not a key: " .. spec) end
            keys[#keys + 1] = spec
          end
          if #keys == 0 then over[name] = nil else over[name] = keys end
        else
          return ui_fail("no action " .. tostring(name))
        end
        local value = Keys.format(over)
        local ok, trouble = options.library.set("AGENT_KEYS", if value == "" then nil else value end)
        if not ok then return ui_fail("the key bindings: " .. trouble) end
        local res = ui_html("")
        local merged = Keys.merged(value)
        local detail: mut {string: Json.Value} = {}
        for k, list in pairs(merged) do
          local l: mut {Json.Value} = {}
          for i, s in ipairs(list) do
            l[i] = s
          end
          detail[k] = l
        end
        local applied, bad = Htmx.apply(res, { trigger = { { name = "keys", detail = detail } } })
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
      if cmd == "fork" then return fork_from(req, given) end
      if cmd == "approve" or cmd == "deny" then
        local decide = options.decide
        if decide == nil then return ui_fail("this page answers no proposal") end
        local n = id_of(given)
        if n == nil then return ui_fail("name a proposal") end
        local ok, why = decide(n, cmd == "approve")
        if not ok then return ui_fail(why) end
        return Web.empty(204)
      end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      if cmd == "stop" then return ui_send(lane, "abort") end
      if cmd == "clear" then
        if lane.view.busy then return ui_fail("wait for the turn to end to clear the context") end
        if lane.view.session == 0 then return ui_fail("the session has not started") end
        return ui_send(lane, "clear")
      end
      if cmd == "resume" then return ui_send(lane, "resume") end
      local default_of = given:match("^%-%-default%s*(.-)%s*$")
      if (cmd == "model" or cmd == "effort") and default_of ~= nil then
        return saved_default(req, cmd, default_of)
      end
      if cmd == "model" then
        if given:match("^%s*$") then return ui_fail("name a model") end
        if lane.view.busy then return ui_fail("wait for the turn to end to change the model") end
        ran(req, "/model " .. given)
        return ui_send(lane, "model", given)
      end
      if cmd == "effort" then
        if lane.view.busy then return ui_fail("wait for the turn to end to change the effort") end
        ran(req, "/effort " .. given)
        return ui_send(lane, "effort", given)
      end
      if cmd == "continue" or cmd == "archive" or cmd == "unarchive" then
        local n = id_of(given)
        if n == nil or n == root.view.session or n == meta_of(project_of(n)) then
          return ui_fail("a project's meta session is always there: name another session")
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
          -- The page goes to its project's meta session, which an archived session's page is no longer worth showing over.
          return go_to(req, if cmd == "archive" then url_of(meta_of(project_of(n))) else "/s/" .. given end)
        end
        -- Continue: an archived session comes back, and its process starts.
        if found.archived == true and archive ~= nil then local _, _ = archive(n, false) end
        local wake = options.wake
        if wake == nil then return ui_fail("this page continues no session") end
        if live(n) == nil then
          local ok, why = wake(n, found.parent or 0)
          if not ok then return ui_fail("session #" .. given .. " did not start: " .. why) end
        end
        return go_to(req, "/s/" .. given)
      end
      if cmd == "restart" then
        -- The person's own ask: no proposal. The server ends its turns, then starts again; the page reconnects.
        local restart = options.restart
        if restart == nil then
          return ui_fail("this server has nothing to start it again (no --restart-file)")
        end
        local tool = given:match("^%s*(.-)%s*$") or ""
        if tool ~= "" and tool:sub(1, 1) ~= "/" then
          return ui_fail("/restart takes the absolute path of a tool, or nothing")
        end
        ran(req, "/restart" .. (if tool ~= "" then " " .. tool else "" end))
        local note, why = restart(if tool ~= "" then tool else nil end)
        if note == nil then return ui_fail(why) end
        return to_log(req, "restart", "<p>" .. Html.raw(Html.escape(note)) .. "; the page reconnects.</p>")
      end
      if cmd == "stop-children" then
        -- The other sessions of the page's project.
        local p = request_project(req)
        local meta = meta_of(p)
        for _, one in ipairs(lanes) do
          local id = one.view.session
          if id ~= meta and project_of(id) == p and one.view.busy and not one.ended then
            local _, _ = one.send('{"type":"abort"}')
          end
        end
        return Web.empty(204)
      end
      if cmd == "sleep" then
        local close = lane.close
        if lane == root or close == nil then return ui_fail("the meta session never sleeps") end
        if lane.view.busy then return ui_fail("stop its turn first") end
        local meta = meta_of(project_of(lane.view.session))
        close()
        return go_to(req, if meta > 0 and meta ~= lane.view.session then url_of(meta) else "/" end)
      end
      if cmd == "tutorial" then
        local spawn = options.spawn
        if spawn == nil then return ui_fail("this page starts no session") end
        local meta = meta_of(request_project(req))
        if meta == 0 then return ui_fail("the meta session has not started") end
        local id, why = spawn(Tutorial.BEGIN, meta, { role = Tutorial.NAME })
        if id == nil then return ui_fail("the tutorial: " .. why) end
        local rename = options.library.rename
        if rename ~= nil then
          local _, _ = rename(id, Tutorial.NAME)
          local open = live(id)
          if open ~= nil then
            open.name = Tutorial.NAME
            header(open)
          end
        end
        return go_to(req, "/s/" .. tostring(id))
      end
      if cmd == "connect" then return connect(req, given) end
      if cmd == "project" then return to_project(req, given) end
      if cmd == "context" then return context_target(req, given) end
      if cmd == "branch-prefix" then return branch_prefix(req, given) end
      if cmd == "child" then
        local spawn = options.spawn
        if spawn == nil then return ui_fail("this page starts no session") end
        local meta = meta_of(request_project(req))
        if meta == 0 then return ui_fail("the meta session has not started") end
        local task = given:match("^%s*(.-)%s*$") or ""
        local id, why = spawn(task, meta)
        if id == nil then return ui_fail("the new session: " .. why) end
        ran(req, "/new " .. task .. " (started #" .. tostring(id) .. ")")
        return go_to(req, "/s/" .. tostring(id))
      end
      return ui_fail("not a command: " .. cmd)
    end),
    -- A function's result, for the page to add to its log: `/sessions`, `/settings`, `/events`.
    Web.get("/ui/fn/:name", function(req: Web.Request): Web.Response
      local name = req.params["name"] or ""
      if name == "sessions" or name == "events" or name == "projects" then ran(req, "/" .. name) end
      if name == "sessions" then
        -- The page's project's sessions; /projects lists the others.
        local p = request_project(req)
        local list = View.fn_sessions(session_rows(false, (lane_of(req) or root).view.session, p), Clock.now_ns() // 1000000000, zone_of(req))
        if #projects() > 1 then
          list = '<div class="dim">' .. View.escape(project_name(p)) .. " · /projects for the others</div>" .. list
        end
        return ui_html(fn_html(req, name, list))
      elseif name == "projects" then
        local p = request_project(req)
        local shown: mut {View.Project} = {}
        for _, one in ipairs(projects()) do
          shown[#shown + 1] = { id = one.id, key = one.key, name = one.name, sessions = one.sessions, here = one.id == p }
        end
        return ui_html(fn_html(req, name, View.fn_projects(shown)))
      elseif name == "events" then
        if store == nil then return ui_fail("this server keeps no events") end
        return ui_html(fn_html(req, name, Events.html(Events.summary(store))))
      end
      return ui_fail("not a function: /" .. name)
    end),
    -- The line's rows ([`build.agent_line`]): `text` is what follows the composer's "/".
    Web.get("/ui/line", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local text = if query ~= nil then Url.query_first(query, "text") or "" else "" end
      local lane = lane_of(req) or root
      local input = palette_input(req, "", lane, theme_of(req))
      local rows = Line.items(input, text)
      if #rows.items == 0 then return ui_html("") end
      return ui_html(View.palette(rows.items, rows.query))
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
      return ui_html(View.sessions(session_rows(archived_too, (lane_of(req) or root).view.session, request_project(req)), archived_too,
        Clock.now_ns() // 1000000000, zone_of(req)))
    end),
    Web.get("/list", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local archived_too = query ~= nil and Url.query_first(query, "archived") == "1"
      local html = View.sessions(session_rows(archived_too, root.view.session), archived_too, Clock.now_ns() // 1000000000, zone_of(req))
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
    end),
    Web.get("/ui/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, (lane_of(req) or root).view.session)) do
        if r.id == n then return ui_html(View.info(r)) end
      end
      return ui_fail("no such session")
    end),
    Web.get("/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, root.view.session)) do
        if r.id == n then
          local html = View.info(r)
          if Htmx.partial(req) then return ui_html(html) end
          return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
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
    -- Ctrl+1 to Ctrl+9 on the page, within the project of the session it shows (its path in `at`): slot 1 is the
    -- project's meta session, and slot n the (n-1)th lowest-numbered of its other sessions not archived. A slot with
    -- no session is a 204, so the page stays where it is; so is the slot of the session the page already shows, so
    -- Ctrl+1 on the meta session neither reloads nor scrolls.
    Web.get("/slot/:n", function(req: Web.Request): Web.Response
      local n = id_of(req.params["n"])
      if n == nil or n < 1 then return Web.empty(204) end
      local query, _ = req:query()
      local at = if query ~= nil then Url.query_first(query, "at") else nil end
      local shown = id_of((at or ""):match("^/s/(%d+)$")) or root.view.session
      local p = project_of(shown)
      local meta = meta_of(p)
      if n == 1 then
        if meta == 0 or at == url_of(meta) or at == "/s/" .. tostring(meta) then
          return Web.empty(204)
        end
        return Web.redirect(url_of(meta))
      end
      local ids: mut {integer} = {}
      for _, id in ipairs(Serve.slots(meta, session_rows(false, meta, p))) do
        ids[#ids + 1] = id
      end
      local id = ids[n - 1]
      if id == nil or at == "/s/" .. tostring(id) then return Web.empty(204) end
      ran(req, "/go " .. tostring(id))
      return Web.redirect("/s/" .. tostring(id))
    end),
    -- The session before or after the one the page shows (its path in `at`), in Ctrl+1..9's order, wrapping round:
    -- the keys that step through the project's sessions. One session alone is a 204.
    Web.get("/step/:way", function(req: Web.Request): Web.Response
      local way = req.params["way"]
      if way ~= "before" and way ~= "after" then return Web.empty(404) end
      local query, _ = req:query()
      local at = if query ~= nil then Url.query_first(query, "at") else nil end
      local shown = id_of((at or ""):match("^/s/(%d+)$")) or root.view.session
      local p = project_of(shown)
      local meta = meta_of(p)
      local ids: mut {integer} = {}
      if meta > 0 then ids[1] = meta end
      for _, id in ipairs(Serve.slots(meta, session_rows(false, meta, p))) do
        ids[#ids + 1] = id
      end
      if #ids < 2 then return Web.empty(204) end
      local here = 1
      for i, id in ipairs(ids) do
        if id == shown then here = i end
      end
      local to = if way == "after" then here % #ids + 1 else (here - 2) % #ids + 1 end
      local id = ids[to]!
      ran(req, "/go " .. tostring(id))
      return Web.redirect(url_of(id))
    end),
    Web.get("/ui/go/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local target = if given == tostring(root.view.session) then "/" else "/s/" .. given end
      ran(req, "/go " .. given)
      return go_to(req, target)
    end),
    -- A project's page: its meta session's, started where it has none yet. `id` is the project's id or its name.
    Web.get("/p/:id", function(req: Web.Request): Web.Response
      return to_project(req, req.params["id"] or "", true)
    end),
    -- A session's own URL: a live child's page, or a kept session's, the whole page with it shown, or for htmx the
    -- kept view alone.
    Web.get("/s/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      if given == tostring(root.view.session) then return Web.redirect("/") end
      local n = id_of(given)
      local wake = options.wake
      if n ~= nil and wake ~= nil and live(n) == nil and not Htmx.partial(req) then
        -- An asleep session starts again as its page opens.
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
        return page(files, "index.html", "text/html; charset=utf-8", nil, n, prefs_of(req))
      end
      local html, why = past_view(given)
      if html == nil then
        -- No such session (an old link, a store made afresh): the whole page still, its line and its keys, with
        -- why and the way back; a 404, so a script still sees it is not there.
        local list = View.fn_sessions(session_rows(false, root.view.session), Clock.now_ns() // 1000000000, zone_of(req))
        local shown = Serve.link_sessions(View.missing(given, why, list), known, root.view.session, refs)
        if Htmx.partial(req) then return ui_html(shown) end
        return page(files, "index.html", "text/html; charset=utf-8", shown, nil, prefs_of(req), 404)
      end
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
    end),
    -- The page's events, in batches: on the cookie and the Origin alone, as a beacon (sent as the page is hidden)
    -- carries no header of the page's.
    Web.post("/events/batch", function(req: Web.Request): Web.Response
      local from = req:header("origin")
      if from == nil or not (from == origin or from == origin_name or from == public) then
        return not_from_page("an event")
      end
      if store == nil then return Web.empty(204) end
      local body, _ = req:text()
      if body == nil then return Web.text("no body\n", { status = 400 }) end
      local _, why = Events.ingest(store, body)
      if why ~= "" then
        return Web.text(why .. "\n", { status = if #body > Events.MAX_BODY then 413 else 400 end })
      end
      return Web.empty(204)
    end),
    -- What the events say: the timings, what is used most, the latest trouble.
    Web.get("/events/view", function(req: Web.Request): Web.Response
      if store == nil then return Web.text("this server keeps no events\n", { status = 404 }) end
      local html = Events.html(Events.summary(store))
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
    end),
    -- The latest events as JSON (`?n=` how many, at most 1000; `?kind=` one kind), for a script.
    Web.get("/events/recent.json", function(req: Web.Request): Web.Response
      if store == nil then return Web.text("this server keeps no events\n", { status = 404 }) end
      local query, _ = req:query()
      local n = if query ~= nil then math.tointeger(tonumber(Url.query_first(query, "n") or "")) else nil end
      local kind = if query ~= nil then Url.query_first(query, "kind") else nil end
      return Web.text(Events.json(Events.recent(store, n or 200, kind)),
        { headers = { ["content-type"] = "application/json", ["cache-control"] = "no-store" } })
    end),
    Web.get("/ui/balance", function(_req: Web.Request): Web.Response
      -- The composer bar's short form: empty where it is not known (no key, no network), so the bar shows nothing.
      local read = options.library.usage
      local info: Usage.Info? = nil
      if read ~= nil then
        local got, _ = read()
        info = got
      end
      local value = options.library.value
      local target = Usage.target(if value ~= nil then value("CONTEXT_TARGET") else nil end)
      local budget = if info ~= nil then Usage.percent(info) else nil end
      local left = if info ~= nil then Usage.short(info) else "" end
      -- Nothing but data: the page's script writes the indicators from it and from the header's meta.
      return ui_html('<i id="bal" data-target="' .. tostring(target) .. '" data-budget="' .. (if budget ~= nil then tostring(budget) else "" end) ..
          '" data-left="' .. View.escape(left) .. '"></i>')
    end),
    Web.get("/ui/openrouter/start", function(_req: Web.Request): Web.Response
      -- A sign-in: the browser goes to OpenRouter, which sends it back to /openrouter/callback with a code.
      local verifier, why = OpenrouterAuth.verifier()
      if verifier == nil then
        return Web.text("OpenRouter: " .. tostring(why) .. "\n", { status = 500 })
      end
      local text, ebad = Json.encode({ verifier = verifier, ["until"] = Clock.now_ns() // Clock.seconds(1) + 600 })
      if text == nil then
        return Web.text("OpenRouter: " .. tostring(ebad) .. "\n", { status = 500 })
      end
      local ok, hold_why = openrouter_hold(text)
      if not ok then
        return Web.text("OpenRouter: the sign-in is not kept: " .. hold_why .. "\n", { status = 500 })
      end
      return Web.redirect(OpenrouterAuth.url((public or origin_name) .. "/openrouter/callback", verifier), { status = 302 })
    end),
    Web.get("/openrouter/callback", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local code = if query ~= nil then Url.query_first(query, "code") else nil end
      local waits = openrouter_held()
      local _, _ = openrouter_hold(nil)
      local object = if waits ~= nil then Json.decode_object(waits) else nil end
      local verifier = if object ~= nil then Json.string_of(object["verifier"]) else nil end
      local ends = if object ~= nil then Json.integer_of(object["until"]) else nil end
      -- A code this server did not ask for (or one that came late) is not traded: the verifier is what proves it.
      if verifier == nil or ends == nil or Clock.now_ns() // Clock.seconds(1) > ends then
        return Web.text("no OpenRouter sign-in waits here: start one again with /connect openrouter\n", { status = 400 })
      end
      if code == nil or code == "" then
        return Web.text("OpenRouter sent no code\n", { status = 400 })
      end
      local key, why = OpenrouterAuth.exchange(code, verifier, { timeout_ns = Clock.seconds(30) })
      if key == nil then return Web.text(tostring(why) .. "\n", { status = 502 }) end
      local ok, set_why = options.library.set("OPENROUTER_API_KEY", key)
      if not ok then
        return Web.text("the key is not kept: " .. set_why .. "\n", { status = 500 })
      end
      local changed = options.changed
      if changed ~= nil then changed() end
      return Web.redirect("/")
    end),
    Web.post("/ui/github/start", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-in") end
      local sign_in = options.library.github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local st, why = sign_in.start()
      return ui_github(st, why)
    end),
    Web.post("/ui/github/poll", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-in") end
      local sign_in = options.library.github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local st, why = sign_in.poll()
      if st ~= nil and st.state == "in" then
        local changed = options.changed
        if changed ~= nil then changed() end
      end
      return ui_github(st, why)
    end),
    Web.post("/ui/github/check", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub check") end
      local sign_in = options.library.github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      return ui_github(sign_in.state(true))
    end),
    Web.post("/ui/github/logout", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-out") end
      local sign_in = options.library.github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local ok, why = sign_in.logout()
      return ui_github(nil, if ok then "Signed out." else why end)
    end),
  }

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
      return page(files, name, kind, nil, nil, prefs_of(req), nil, want)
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
    kept = function(): integer return #kept.events end,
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
    meta_of = function(id: integer): integer return meta_of(project_of(id)) end,
    feed_of = function(id: integer, line: string)
      local lane = if id == root.view.session then root else live(id) end
      ui_feed(lane or root, line)
    end,
    busy_of = function(id: integer): boolean
      local lane = live(id)
      return lane ~= nil and lane.view.busy and not lane.ended
    end,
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
  local restarting = false
  -- Set at each stop: every task that would wait on `over` ends at it, since the server returns only
  -- once they all have, and `over` is set only by the child's end or after that return.
  local stopping = false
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

  --- Passes a `spawn` or `tell` line of any session of the tree to [`on_asked`], in a task of its own.
  local function hand_on(line: string)
    if line:find('"spawn"', 1, true) == nil and line:find('"tell"', 1, true) == nil then return end
    local kind = kind_of(line)
    if kind == "spawn" or kind == "tell" then Poll.spawn(function() on_asked(line) end) end
  end

  --- Gives each line of `running`'s standard output to `each` until it ends, then waits for it: how it ended,
  --- in words for the page, its result, and why the read was cut ("" where it was not). A line past the most
  --- the read holds ends it with the rest unread, and a child left writing to a pipe nobody reads never ends:
  --- such a child is stopped first. `done`, where given, is called as the output ends, before the wait.
  local function read_out(running: Child.Handle, each: function(line: string), done?: function()): string, Child.Result?, string
    local lines = Stream.lines(assert(running.stdout_stream), Serve.MAX_EVENT * 4)
    for line in lines:each() do
      each(line)
    end
    if done ~= nil then done() end
    local cut = lines:failure()
    if cut ~= "" then local _, _ = running:stop() end
    local result = running:wait()
    local ended = if result ~= nil then ("the rpc process ended, code " .. tostring(result.code)) else "the rpc process ended" end
    return (if cut ~= "" then ("its output stopped: " .. cut .. "; " .. ended) else ended end), result, cut
  end

  --- The pump of the child's lines to `built`, until it ends; then the server goes too.
  local function pump(running: Child.Handle, at: Net.Server, built: Serve.Built)
    local why, result, cut = read_out(running, function(line: string)
      built.feed(line)
      if line:find('"end"', 1, true) ~= nil and kind_of(line) == "end" then busy = false end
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

  -- The child sessions the page started, each its own rpc child: they end with the server.
  local children: mut {Child.Handle} = {}

  --- The send of each live child session, by its id: where a `tell` of the root goes.
  local tells: mut {integer: function(line: string): boolean, string} = {}
  --- What ends the process of each live child session, by its id: the session sleeps.
  local sleepers: mut {integer: function()} = {}
  -- Set once the root's send is made, below: where a child's report goes.
  local report: function(text: string) = function(_text: string) end

  --- The pump of a session's lines to its lane, until it ends; the server stays.
  local function child_pump(running: Child.Handle, lane: Serve.Feed)
    local why, _, _ = read_out(running, function(line: string)
      lane.feed(line)
      hand_on(line)
    end, function() tells[lane.session()] = nil end)
    Events.note(setup.events, "rpc", "child_exit", nil, lane.session(), { why = why })
    lane.finish(why)
  end

  -- A server that starts again (deploy/neo/dev-reload.sh) leaves its sessions asleep: each starts again when a
  -- session tells it something or its page opens, so no idle session holds memory.
  --- Starts a sibling of meta session `parent` (0: the first) with `task` as its first prompt ("" for none): a new one,
  --- in that meta session's project, or session `id` where given (one a session made, or one that ended), under its
  --- own project's meta session. A session whose config's role is the meta session's is one: a new one is made in
  --- `project`. Its id, or nil and why.
  local function start_child(task: string, parent: integer, id?: integer, with?: Config.Settings, project?: integer): integer?, string
    local built = made
    local child_command = setup.child
    if built == nil or over then return nil, "the server is stopping" end
    if child_command == nil then return nil, "this server starts no child session" end
    -- The config kept for the session, and what this start adds, hold in place of the root's flags.
    local config: Config.Settings = {}
    local lookup = setup.library.config
    if id ~= nil and lookup ~= nil then
      local kept, kept_why = lookup(id)
      if kept == nil then return nil, kept_why end
      config = kept
    end
    if with ~= nil then config = Config.merge(config, with) end
    local words: mut {string} = {}
    for _, word in ipairs(child_command) do
      if id == nil or word ~= "--new" then words[#words + 1] = word end
    end
    local argv: mut {string} = {}
    for _, word in ipairs(Config.apply(words, config)) do
      argv[#argv + 1] = word
    end
    if id ~= nil then
      argv[#argv + 1] = "--session"
      argv[#argv + 1] = tostring(id)
    end
    if config.role == META_ROLE then
      -- A project's meta session: it starts, tells and configures its project's sessions.
      argv[#argv + 1] = "--children"
      if id == nil and project ~= nil then
        argv[#argv + 1] = "--project"
        argv[#argv + 1] = tostring(project)
      end
    else
      -- A sibling of its project's meta session: it may start sessions, tell them things, and name itself, and asks
      -- the meta session for a config.
      local under = if id ~= nil then built.meta_of(id) else parent end
      if under == 0 then under = built.root() end
      if under ~= 0 then
        argv[#argv + 1] = "--root"
        argv[#argv + 1] = tostring(under)
      end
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
    local function sleep()
      local stdin = running.stdin_stream
      if stdin ~= nil then local _, _ = stdin:close() end
    end
    local lane = built.lane(send, parent, task, sleep)
    Poll.spawn(function()
      child_pump(running, lane)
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
    Events.note(setup.events, "rpc", "child_start", waited / 1e6, lane.session(), { woke = id ~= nil })
    tells[lane.session()] = send
    sleepers[lane.session()] = sleep
    -- What a start asked is kept with the session, so the next start holds it too.
    local keep = setup.library.set_config
    if with ~= nil and keep ~= nil then
      local kept, kept_why = keep(lane.session(), config)
      if not kept then
        say("serve: the config of #" .. tostring(lane.session()) .. " was not kept: " .. kept_why)
      end
    end
    if task ~= "" then
      local ok, trouble = send(assert(Json.encode({ type = "prompt", text = task })))
      if not ok then return nil, "its first prompt: " .. trouble end
    end
    return lane.session(), ""
  end

  local function spawn(task: string, parent: integer, with?: Config.Settings): integer?, string
    return start_child(task, parent, nil, with)
  end

  --- Changes child session `id`'s config by `diff`: what it changed, as [`Config.describe`] says, and why not. A model
  --- or effort change goes to the live session as a command; a change to a held field ends its process and starts it
  --- again (the caller sees that the turn is over), which runs under the new flags.
  local function reconfigure(id: integer, diff: Config.Settings): {string}?, string
    local lookup, keep = setup.library.config, setup.library.set_config
    if lookup == nil or keep == nil then return nil, "this server keeps no config" end
    local was, was_why = lookup(id)
    if was == nil then return nil, was_why end
    local want = Config.merge(was, diff)
    local ok, bad = Config.check(want)
    if not ok then return nil, bad end
    local lines = Config.describe(was, diff)
    local stored, stored_why = keep(id, want)
    if not stored then return nil, stored_why end
    local send = tells[id]
    if send == nil then return lines, "" end
    if Config.restarts(was, diff) then
      local sleep = sleepers[id]
      if sleep ~= nil then sleep() end
      local waited = 0
      while tells[id] ~= nil and waited < Serve.START_NS do
        local _, _ = Clock.sleep(DRAIN_STEP_NS)
        waited = waited + DRAIN_STEP_NS
      end
      if tells[id] ~= nil then return nil, "its process did not end" end
      local owner = made
      local parent = if owner ~= nil then owner.root() else 0 end
      local _, why = start_child("", parent, id)
      if why ~= "" then return nil, why end
      return lines, ""
    end
    local model, effort = diff.model, diff.effort
    if model ~= nil and model ~= was.model then
      local _, _ = send(assert(Json.encode({ type = "model", text = model })))
    end
    if effort ~= nil and effort ~= was.effort then
      local _, _ = send(assert(Json.encode({ type = "effort", text = effort })))
    end
    return lines, ""
  end

  --- Keeps `tool` as a release under [`Serve.Setup.releases`] and points `live` at it, `previous` at what `live` was:
  --- the release's name (its digest's first 12 digits), or nil and why. The tool must answer `--version`.
  local function install_release(tool: string): string?, string
    local dir = setup.releases
    if dir == nil then
      return nil, "this server keeps no releases (serve --releases): it restarts on the tool it runs"
    end
    local ran, ran_why = Child.run({ tool, "--version" }, { timeout_ns = Clock.seconds(30), stdout = "capture" })
    if ran == nil then return nil, tool .. " did not run: " .. tostring(ran_why) end
    local said = ran.stdout or ""
    local digest = said:match("^cosmic%s+(%x+)")
    if ran.code ~= 0 or digest == nil then
      return nil, tool .. " --version said no digest (code " .. tostring(ran.code) .. "): " .. said:sub(1, 200)
    end
    local id = digest:sub(1, 12)
    local home = dir .. "/" .. id
    local dir_made, dir_why = Fs.mkdirs(home, tonumber("700", 8))
    if dir_made == nil then return nil, tostring(dir_why) end
    -- A release of this digest is the same tool, and may be the one running now, which a write over it would
    -- refuse (text file busy): it is kept as it is. A new one is written beside it and renamed in, so `live` never
    -- names half a file.
    local there, _ = Fs.status(home .. "/cosmic")
    if there == nil or not there.exists then
      local body, read_why = Fs.read(tool)
      if body == nil then return nil, tostring(read_why) end
      local wrote, write_why = Fs.write(home .. "/cosmic.new", body, tonumber("700", 8))
      if wrote == nil then return nil, tostring(write_why) end
      local moved, move_why = Fs.rename(home .. "/cosmic.new", home .. "/cosmic")
      if moved == nil then return nil, tostring(move_why) end
    end
    -- Each link changes by a rename, so the supervisor never reads one half made.
    local function point(name: string, target: string): boolean, string
      local staged = dir .. "/" .. name .. ".new"
      local _, _ = Fs.remove(staged)
      local linked, link_why = Fs.symlink(target, staged)
      if linked == nil then return false, tostring(link_why) end
      local moved, move_why = Fs.rename(staged, dir .. "/" .. name)
      if moved == nil then return false, tostring(move_why) end
      return true, ""
    end
    local was, _ = Fs.readlink(dir .. "/live")
    if was ~= nil and was ~= home .. "/cosmic" then
      local ok, why = point("previous", was)
      if not ok then return nil, "the previous link: " .. why end
    end
    local ok, why = point("live", home .. "/cosmic")
    if not ok then return nil, "the live link: " .. why end
    return id, ""
  end
  --- Leaves the restart request for the watcher ([`Serve.Setup.restart_file`]), which ends the turns, then the server,
  --- on `tool` where given: a note of what it did, or nil and why.
  local function request_restart(tool?: string): string?, string
    local path = setup.restart_file
    if path == nil then
      return nil, "this server was started without --restart-file: nothing would start it again"
    end
    local note = "the server restarts once the turns end"
    if tool ~= nil and tool ~= "" then
      local id, why = install_release(tool)
      if id == nil then return nil, why end
      note = "release " .. id .. " is live; " .. note
    end
    local ok, why = Fs.write(path, "")
    if not ok then return nil, "the restart file: " .. tostring(why) end
    return note, ""
  end
  local decide: function(id: integer, approve: boolean): boolean, string = function(_id: integer, _approve: boolean): boolean, string
    return false, "this server keeps no proposal"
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
    local kind = kind_of(line)
    if kind == "prompt" or kind == "steer" or kind == "follow_up" or kind == "resume" then
      busy = true
    end
    return true, ""
  end

  --- What a `spawn` or `tell` event of a session of the tree asks: a child of the root started, or a prompt sent
  --- to the root or a child, which begins "[from #<ref>]" ("[from #web/2]") to name the session that sent it.
  local function asked(line: string)
    local object, _ = Json.decode_object(line)
    if object == nil then return end
    local kind, given, sender = object["type"], object["id"], object["from"]
    local said = if object["task"] ~= nil then object["task"] else object["text"] end
    local id = if given is number then math.tointeger(given) else nil end
    local from = if sender is number then math.tointeger(sender) else nil end
    if id == nil or not (said is string) then return end
    local text = said
    -- The sender by its ref ("[from #web/2]"); "#" keeps the message's kind `from` (sessions.db's messages.kind).
    local from_ref = object["from_ref"]
    local sender_name = if from_ref is string and from_ref ~= "" then from_ref elseif from ~= nil then tostring(from) else "?" end
    if kind == "tell" and from ~= nil then text = "[from #" .. sender_name .. "] " .. said end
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

  --- Answers proposal `id`: see [`Serve.Options`] `decide`. The root is told, and the card in its log answers.
  decide = function(id: integer, approve: boolean): boolean, string
    local get, resolve = setup.library.proposal, setup.library.resolve
    local owner = made
    if get == nil or resolve == nil or owner == nil then
      return false, "this server keeps no proposal"
    end
    local one, one_why = get(id)
    if one == nil then return false, one_why end
    if one.status ~= "pending" then
      return false, "proposal " .. tostring(id) .. " is " .. one.status
    end
    local diff, diff_why = Config.decode(one.config)
    if diff == nil then return false, diff_why end
    local status, note = "denied", ""
    if approve then
      status = "approved"
      local target = one.target
      if one.kind == "change" and target ~= nil then
        local lookup = setup.library.config
        local was: Config.Settings = {}
        if lookup ~= nil then
          local kept, _ = lookup(target)
          if kept ~= nil then was = kept end
        end
        if Config.restarts(was, diff) and owner.busy_of(target) then
          return false, "session #" .. tostring(target) .. " is working: approve once its turn ends"
        end
        local lines, why = reconfigure(target, diff)
        if lines == nil then
          status, note = "failed", why
        else
          note = table.concat(lines, "; ")
        end
      elseif one.kind == "restart" then
        -- The request is left now; the watcher ends the turns first, and this answer's own with them.
        local done, why = request_restart(one.task)
        if done ~= nil then note = done else status, note = "failed", why end
      elseif one.kind == "project" then
        -- A project, and its meta session, which starts at once so its page is there.
        local make = setup.library.new_project
        local p, why: integer?, string = nil, "this server makes no project"
        if make ~= nil then p, why = make(one.task) end
        if p == nil then
          status, note = "failed", why
        else
          local meta, meta_why = start_child("", 0, nil, { role = META_ROLE }, p)
          note = "made project " .. tostring(p) ..
            (if meta ~= nil then ", its meta session #" .. tostring(meta) else "; its meta session did not start: " .. meta_why end)
        end
      else
        -- In the project of the meta session that asked.
        local started, why = start_child(one.task, one.session, nil, diff)
        if started == nil then
          status, note = "failed", why
        else
          note = "started #" .. tostring(started)
        end
      end
    end
    local done, done_why = resolve(id, status, note)
    if not done then return false, done_why end
    -- The meta session that asked is told, and the card in its log answers: the root's, or another project's.
    local line = Json.encode({ type = "proposal", id = id, status = status, note = note })
    local answer = "[proposal #" .. tostring(id) .. "] " .. status .. (if note ~= "" then ": " .. note else "" end)
    local asker = tells[one.session]
    if one.session ~= owner.root() and asker ~= nil then
      if line ~= nil then owner.feed_of(one.session, line) end
      local _, _ = asker(assert(Json.encode({ type = "prompt", text = answer })))
    elseif one.session ~= owner.root() then
      -- Another project's meta session that went to sleep since it asked: it starts again with the answer as its first
      -- prompt, as a `tell` to it would, not the root's (whose log has no such card).
      local _, why = start_child(answer, 0, one.session)
      if why ~= "" then
        say("serve: the answer to proposal #" .. tostring(id) .. " did not reach #" .. tostring(one.session) .. ": " .. why)
      end
    else
      if line ~= nil then owner.feed(line) end
      report(answer)
    end
    return true, ""
  end

  local built = Serve.build{
    spawn = if setup.child ~= nil then spawn else nil end,
    found = if setup.child ~= nil then function(project: integer): integer?, string
      return start_child("", 0, nil, { role = META_ROLE }, project)
    end else nil end,
    wake = if setup.child ~= nil then function(id: integer, parent: integer): boolean, string
      local _, why = start_child("", parent, id)
      if why ~= "" then return false, why end
      return true, ""
    end else nil end,
    reconfigure = if setup.child ~= nil then reconfigure else nil end,
    restart = if setup.restart_file ~= nil then request_restart else nil end,
    decide = if setup.child ~= nil then function(id: integer, approve: boolean): boolean, string return decide(id, approve) end else nil end,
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
                for _, one in ipairs(children) do
                  local stdin = one.stdin_stream
                  if stdin ~= nil then local _, _ = stdin:close() end
                end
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
  for _, one in ipairs(children) do
    local stdin = one.stdin_stream
    if stdin ~= nil then local _, _ = stdin:close() end
    local _, _ = one:close()
  end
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
