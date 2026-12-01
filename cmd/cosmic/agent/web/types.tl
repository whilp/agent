--- The types `cosmic agent serve` is built from and gives back: what [`cmd.cosmic.agent.web.serve`] takes (its options,
--- the kept sessions it reads, the setup of its process) and the page it builds. Apart, so the modules serve is made of
--- can name them without requiring serve.

local type View = require("cmd.cosmic.agent.web.view")
local type Assets = require("cosmic.web.assets")
local type Children = require("cmd.cosmic.agent.web.children")
local type Config = require("cosmic.agent.config")
local type Events = require("cmd.cosmic.agent.web.events")
local type Failure = require("cosmic.failure")
local type Json = require("cosmic.json")
local type Sessions = require("cosmic.agent.sessions")
local type Tailscale = require("cosmic.tailscale")
local type Budget = require("cosmic.agent.budget")
local type Web = require("cosmic.web")

local record Types
  --- The GitHub sign-in by the device flow ([`cosmic.github_device`]): the token is kept in settings.db and never
  --- reaches the page.
  record GithubSignIn
    --- Where things stand; `fresh` asks GitHub again in place of a recent answer.
    state: function(fresh?: boolean): View.GithubState
    --- Starts a sign-in: a code to show, or nil and why.
    start: function(): View.GithubState?, string
    --- Asks GitHub once whether the code was entered (no more often than it allows): where things stand, or nil
    --- and why (the code expired, say).
    poll: function(): View.GithubState?, string
    --- Signs out, or ends a sign-in that waits: true, or false and why.
    logout: function(): boolean, string
  end

  record Options
    --- The secret of the URL that `serve` prints: its holder may log in.
    token: string
    --- The most of a fresh page's first part of history ([`Stream.TAIL`] where nil).
    tail?: integer
    --- Passes one JSON line to the rpc child's standard input: true, or
    --- false and why not (the child has ended).
    send: function(line: string): boolean, string
    --- The port the page is served at, which its Origin names.
    port: integer
    --- The kept sessions the page may show.
    library: Types.Library
    --- The origin the browser opens when it is not this machine's
    --- loopback, as [`Serve.origin`] gives it.
    origin?: string
    --- Whether the session runs.
    started?: function(): boolean
    --- Called after the page sets a setting.
    changed?: function()
    --- The tailnet logins whose requests are signed in with no token, as [`Web.tailnet`]
    --- finds them in the headers tailscaled's Serve sets on a request at its socket: the one
    --- serve filed (`--reach tailnet`), or `socket` ([`cmd.cosmic.agent.web.access`]).
    logins?: {string}
    --- The Unix socket a Serve configuration filed outside serve passes requests to
    --- (a Tailscale Service's); it comes with `logins`. Only the daemon and this user
    --- may reach it, or anyone could send the headers.
    socket?: string
    --- The value of the sign-in cookie. Kept from run to run (in settings.db, as
    --- `Settings.secret`), a page stays signed in when the server starts again;
    --- nil makes a new one, which signs every page out.
    sid?: string
    --- Where the page's files are read from (`FILES`); nil for [`Serve.assets`]. A source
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
    --- Asks for this server to start again, on `tool` where given: a tool's absolute path, kept as a release
    --- ([`Types.Setup.releases`]) for the supervisor (`--restart-file`) to start; or "overlay", the checkout's changed
    --- `.tl` files over the running tool, which the server starts again on itself, in place ([`Types.Setup.reexec`]).
    --- The server lets its turns end first, and the page reconnects. A note of what it did, or nil and why. Nil where
    --- nothing would start it again.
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
    --- Where the page's events and the server's own are kept ([`cmd.cosmic.agent.web.events`]); nil for none.
    events?: Events.Store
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
    --- Lets go of what the library keeps of its reads, so the next reads the store afresh. Nil where it keeps none.
    forget?: function()
    load: function(id: integer): Sessions.Loaded?, string
    --- Which settings ([`cosmic.agent.settings`]) are set, by name: never their values.
    settings: function(): {string: boolean}?, string
    --- Sets a setting, or lets it go with no value: true, or false and why.
    set: function(name: string, value?: string): boolean, string
    --- The GitHub sign-in; nil where the page offers none.
    github?: Types.GithubSignIn
    --- The secret `name` the server keeps for itself (in settings.db, never listed or shown): nil where none.
    --- Nil where the server keeps such secrets in memory only.
    held?: function(name: string): string?
    --- Keeps the secret `name` as `value`, or lets it go where nil: true, or false and why.
    hold?: function(name: string, value?: string): boolean, string
    --- The OpenRouter models a session may use, as [`OpenRouter.models`] gives them; nil where none are offered.
    models?: function(): {Json.Value}?, string
    --- What OpenRouter says of the key's budget and the account's credits ([`cmd.cosmic.agent.web.usage`]), or nil and why;
    --- the library keeps an answer for a short while. Nil where the page shows none.
    usage?: function(): Budget.Reading?, string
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
    --- As [`Types.Options`] `tail`.
    tail?: integer
    --- `cosmic agent rpc ...`, run as the child that holds the session.
    command: {string}
    --- `cosmic agent rpc ... --new`, run for each session but the meta session, with `--root <meta id>` after it.
    --- Nil where the page starts none.
    child?: {string}
    port: integer
    --- Writes a line to the person.
    say: function(line: string)
    library: Types.Library
    --- As in [`Types.Options`].
    origin?: string
    --- Whether the session has what it needs to start: a credential. Until it has, serve waits,
    --- and the page asks for the key.
    ready: function(): boolean
    --- A Unix socket to serve at, not the port of 127.0.0.1. It is made 0600, so only
    --- this user and root (tailscaled) reach it.
    socket?: string
    --- As in [`Types.Options`].
    logins?: {string}
    --- Files tailscaled's Serve for the node's name, to a private socket, beside the port
    --- (`--reach tailnet`): it comes with `origin` and `logins`.
    tailnet?: boolean
    --- The secret of the printed URL, kept from run to run (settings.db); nil makes a new one each run.
    token?: string
    --- Keeps the origin the URL is printed at, so `serve --url` can print it again.
    printed?: function(origin: string)
    --- As in [`Types.Options`].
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
    --- Compiles the checkout's changed `.tl` files over the running tool's modules (`cosmic --overlay`), as a check
    --- before a restart onto them: a note of what changed, or nil and why it does not compile. Nil where the server
    --- cannot start again on them.
    overlay?: function(): string?, string
    --- Replaces this process, once the server has stopped, with the same server started again: on the checkout's
    --- changes ([`overlay`]) where `overlay`. It keeps the pid, so a supervisor sees no exit, and needs none. Returns
    --- only where the exec failed: why. Nil where the server cannot start itself again.
    reexec?: function(overlay: boolean): string
    --- Opens the login URL in a browser, where no page has come back [`Serve.OPEN_WAIT_NS`]
    --- after the server is up: so a restart under a page that is open opens no other.
    open?: function(url: string)
    --- As in [`Types.Options`].
    events?: Events.Store
  end

  --- A built page.
  record Built
    app: Web.App
    --- Takes one line of the child's standard output.
    feed: function(line: string)
    --- Tells the page that the child ended, and with what text.
    finish: function(why: string)
    --- How many pages are reading the events now, of any live session.
    watchers: function(): integer
    --- What the page's files are now ([`Page.version`]): "" where they never change (no directory).
    version: function(): string
    --- Tells every open page that its files changed (an SSE "reload"), so it loads them again.
    files_changed: function()
    --- Adds a live session but the meta session, whose commands go to `send`: what takes its lines. `parent` is not
    --- used, `task` is what it was asked first; `close` ends its process, which puts it to sleep.
    lane: function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Children.Feed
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
end

return Types
