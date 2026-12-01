--- `cosmic agent serve`: the page over the sessions, its own root session's rpc.

local AgentGithub = require("cosmic.agent.github")
local Auth = require("cosmic.agent.auth")
local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Config = require("cosmic.agent.config")
local Events = require("cmd.cosmic.agent.web.events")
local Failure = require("cosmic.failure")
local Env = require("cosmic.env")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local Github = require("cosmic.github")
local GithubDevice = require("cosmic.github_device")
local Library = require("cmd.cosmic.agent.web.library")
local Meta = require("cmd.cosmic.agent.meta")
local Proc = require("cosmic.proc")
local Rand = require("cosmic.rand")
local type Serve = require("cmd.cosmic.agent.web.serve")
local Sessions = require("cosmic.agent.sessions")
local Settings = require("cosmic.agent.settings")
local Sqlite = require("cosmic.sqlite")
local Supervise = require("cmd.cosmic.agent.supervise")
local sys = require("cosmic.sys")
local Verb = require("cmd.cosmic.help.agent")

local record ServeCli
end

local type Run = Base.Run
local REFUSED = Base.REFUSED
local cwd = Base.cwd
local store = Base.store
local settings_path = Base.settings_path
local env_of = Base.env_of
local SIGNED_IN_TOKEN = Base.SIGNED_IN_TOKEN
local SIGNED_IN_LOGIN = Base.SIGNED_IN_LOGIN
local github_user = Base.github_user

--- `serve`: the page of one rpc session ([`cmd.cosmic.agent.web.serve`]). The session is
--- the `rpc` of this command line without `--port`, run as a child, so it is held
--- to the sandbox the line names, as any rpc is.
--- The options of `serve` alone, which its rpc child is not given.
local SERVE_ONLY <const>: {string: boolean} = { ["--port"] = true, ["--origin"] = true, ["--socket"] = true, ["--login"] = true, ["--open"] = true, ["--bind"] = true, ["--assets"] = true, ["--restart-file"] = true, ["--releases"] = true,
  ["--manager"] = true, ["--reach"] = true, ["--url"] = true, ["--new-token"] = true, ["--supervise"] = true,
  ["--tailscaled"] = true, ["--user"] = true }

--- Of [`SERVE_ONLY`], the options that take no value.
local SERVE_BARE <const>: {string: boolean} = { ["--open"] = true, ["--manager"] = true, ["--url"] = true, ["--new-token"] = true,
  ["--supervise"] = true }

--- A new secret: 24 random bytes as base64url.
local function new_secret(): string
  return Codec.base64url(assert(Rand.entropy(24)))
end

--- `serve --url`: the sign-in URL of the server at `port`, from settings.db; with `fresh`, a new token and cookie
--- first, which sign every page out once serve starts again.
local function print_url(r: Run, port: integer, fresh: boolean): integer
  local Access = require("cmd.cosmic.agent.web.access")
  local path, why = settings_path(r)
  if path == nil then
    r.complain("serve: --url: " .. why)
    return REFUSED
  end
  local db, open_why = Settings.open(path)
  if db == nil then
    r.complain("serve: --url: " .. open_why)
    return REFUSED
  end
  local p = tostring(port)
  if fresh then
    local ok, keep_why = Settings.keep(db, "serve-token:" .. p, new_secret())
    if ok then ok, keep_why = Settings.keep(db, "serve-sid:" .. p, new_secret()) end
    if not ok then
      local _, _ = db:close()
      r.complain("serve: --new-token: " .. keep_why)
      return REFUSED
    end
  end
  local token, _ = Settings.kept(db, "serve-token:" .. p)
  local origin, _ = Settings.kept(db, "serve-origin:" .. p)
  local _, _ = db:close()
  if token == nil then
    r.complain("serve: no server at port " .. p .. " has kept a token yet: start serve first")
    return REFUSED
  end
  r.io.out(Access.url(origin, port, token))
  if fresh then r.complain("serve: a new token; pages sign out when serve starts again") end
  return 0
end

--- What the root of `serve --manager` is held to, whatever flags it was given: a sandbox that reads alone, no
--- network, no programs, no code of its own to load, no more paths or targets than the working directory.
local MANAGER: Config.Settings = { sandbox = "read", network = false, commands = false, modules = "none", connect = {}, grants = {} }

function ServeCli.serve(r: Run, got: Flags.Parsed, argv: {string}): integer
  if #got.words > 0 then
    r.complain("serve: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "serve" }))
    return REFUSED
  end
  local port = got.integers["--port"] or 8765
  local origin: string? = nil
  local given = got.values["--origin"]
  if given ~= nil then
    local normal, why = Serve.origin(given)
    if normal == nil then
      r.complain("serve: --origin: " .. why)
      return REFUSED
    end
    origin = normal
  end
  if got.set["--url"] == true then return print_url(r, port, got.set["--new-token"] == true) end
  if got.set["--supervise"] == true then
    -- serve's own line, less --supervise; with a restart file, which a supervised serve exits by to be started again.
    local args: mut {string} = {}
    for _, word in ipairs(argv) do
      if word ~= "--supervise" then args[#args + 1] = word end
    end
    if got.values["--restart-file"] == nil then
      local kept, _ = settings_path(r)
      local releases = got.values["--releases"]
      local at = if releases ~= nil then releases else if kept ~= nil then Fs.dirname(kept) else nil end end
      if at == nil then
        r.complain("serve: --supervise needs --restart-file, or --releases to keep one in")
        return REFUSED
      end
      args[#args + 1] = "--restart-file"
      args[#args + 1] = at .. "/reload"
    end
    -- --user uid[:gid]: serve runs as that user, the supervisor as root.
    local run_as = got.values["--user"]
    local user, group: integer?, integer? = nil, nil
    if run_as ~= nil then
      local u, g = run_as:match("^(%d+):?(%d*)$")
      user = math.tointeger(tonumber(u or ""))
      group = math.tointeger(tonumber(if g ~= nil and g ~= "" then g else u or "" end))
      if user == nil or group == nil or user < 1 or group < 1 then
        r.complain("serve: --user is uid or uid:gid, each 1 or more, not " .. run_as)
        return REFUSED
      end
    end
    -- What serve writes in, made the user's: its HOME, the socket's directory, the restart file's.
    local own: mut {string} = {}
    local home = Env.get("HOME")
    if home ~= nil and home ~= "" and home ~= "/" then own[#own + 1] = home end
    local socket = got.values["--socket"]
    if socket ~= nil then own[#own + 1] = Fs.dirname(socket) end
    local restart_file = got.values["--restart-file"]
    if restart_file ~= nil then own[#own + 1] = Fs.dirname(restart_file) end
    return Supervise.main({ args = args, releases = got.values["--releases"], tailscaled = got.values["--tailscaled"],
      user = user, group = group, own = own, say = r.complain })
  end
  if got.set["--new-token"] == true then
    r.complain("serve: --new-token goes with --url")
    return REFUSED
  end
  -- How the page is reached, and who signs in with no token ([`cmd.cosmic.agent.web.access`]).
  local Access = require("cmd.cosmic.agent.web.access")
  local plan, plan_why = Access.plan({ reach = got.values["--reach"], origin = origin, bind = got.values["--bind"],
    socket = got.values["--socket"], login = got.values["--login"] }, Access.probe)
  if plan == nil then
    r.complain("serve: " .. plan_why)
    return REFUSED
  end
  if plan.note ~= "" then r.complain(plan.note) end
  origin = plan.origin
  local program, missing = Proc.executable()
  if program == nil then
    r.complain("serve: this program: " .. tostring(missing))
    return REFUSED
  end
  local command: mut {string} = { program, "agent", "rpc" }
  local i = 3
  while i <= #argv do
    local word = argv[i] or ""
    i = i + 1
    local name = word:match("^(%-%-[%w-]+)=") or word
    if name == word and SERVE_ONLY[word] == true then
      if SERVE_BARE[word] ~= true then i = i + 1 end
    elseif SERVE_ONLY[name] ~= true then
      command[#command + 1] = word
    end
  end
  -- A child session's command: the root's, less what names the session it goes on with; serve adds --parent.
  local child: mut {string} = {}
  local j = 1
  while j <= #command do
    local word = command[j] or ""
    j = j + 1
    local name = word:match("^(%-%-[%w-]+)=") or word
    if name == word and (word == "--session" or word == "--parent") then
      j = j + 1
    elseif name ~= "--session" and name ~= "--parent" and name ~= "--continue" and name ~= "--fork" and name ~= "--new" then
      child[#child + 1] = word
    end
  end
  child[#child + 1] = "--new"
  -- A session manager's root is held tight: it reads (the sandbox read, no network, no programs, no code of its own
  -- but Host's) and manages the other sessions; the children keep the flags above, which the user gave.
  if got.set["--manager"] == true then
    local tight: mut {string} = {}
    for _, word in ipairs(Config.apply(command, MANAGER)) do
      tight[#tight + 1] = word
    end
    command = tight
  end
  -- The first session is the directory's meta session ([`cmd.cosmic.agent.meta`]): the one its role marks, else the
  -- newest (the root of a serve before sessions were siblings), else a new one, which its role marks.
  local here_db, here_why = store(r)
  if here_db == nil then
    r.complain("serve: " .. here_why)
    return REFUSED
  end
  local meta, meta_why = Sessions.meta(here_db, cwd(r))
  if meta == nil and meta_why == "" then meta, meta_why = Sessions.latest(here_db, cwd(r)) end
  local _, _ = here_db:close()
  if meta == nil and meta_why ~= "" then
    r.complain("serve: " .. meta_why)
    return REFUSED
  end
  local first: mut {string} = {}
  local k = 1
  while k <= #command do
    local word = command[k] or ""
    k = k + 1
    local name = word:match("^(%-%-[%w-]+)=") or word
    if name == word and (word == "--session" or word == "--role") then
      k = k + 1
    elseif name ~= "--session" and name ~= "--continue" and name ~= "--fork" and name ~= "--new" and name ~= "--role" then
      first[#first + 1] = word
    end
  end
  if meta ~= nil then
    first[#first + 1] = "--session"
    first[#first + 1] = tostring(meta)
  else
    first[#first + 1] = "--new"
  end
  first[#first + 1] = "--role"
  first[#first + 1] = Meta.NAME
  command = first
  -- The meta session's snippets start, message and configure the other sessions, its siblings.
  command[#command + 1] = "--children"
  local here = cwd(r)
  local Page = require("cmd.cosmic.agent.web.serve")
  -- A GitHub sign-in that waits for its code to be entered: the device code stays here, never on the page.
  local gh_pending: GithubDevice.Code? = nil
  local pending_until, polled_at = 0, 0
  local function kept_login(): string?
    local path, _ = settings_path(r)
    if path == nil or Fs.status(path) == nil then return nil end
    local db, _ = Settings.open(path)
    if db == nil then return nil end
    local name, _ = Settings.kept(db, SIGNED_IN_LOGIN)
    local user, _ = Settings.kept(db, SIGNED_IN_TOKEN)
    local _, _ = db:close()
    if user == nil then return nil end
    return name or "?"
  end
  -- Whether the App reaches the checkout's origin, asked of GitHub at most once a minute unless asked afresh.
  local reach_kept: Serve.GithubState? = nil
  local reach_at = 0
  local device_opts: GithubDevice.Options = { timeout_ns = Clock.seconds(30) }
  local function with_reach(st: Serve.GithubState, fresh: boolean): Serve.GithubState
    local kept = reach_kept
    local repo_name, reach, fix, why_not: string?, string?, string?, string? = nil, nil, nil, nil
    if not fresh and kept ~= nil and Clock.monotonic_ns() - reach_at < Clock.minutes(1) then
      repo_name, reach, fix, why_not = kept.repo, kept.reach, kept.fix, kept.why
    else
      local checkout, _ = Git.open(here)
      local url = if checkout ~= nil then checkout:remote_url("origin") else nil end
      local remote = if url ~= nil then Github.repository(url) else nil end
      if remote == nil then return st end
      repo_name = remote.owner .. "/" .. remote.name
      local source = github_user(r, env_of(r))
      local token: string? = nil
      local token_why: Failure? = nil
      if source ~= nil then token, token_why = source() end
      if token == nil then
        reach, why_not = "unknown", if token_why ~= nil then tostring(token_why) else "not signed in" end
      else
        local found, found_why = GithubDevice.reach(token, remote.owner, remote.name, st.install or AgentGithub.INSTALL,
          device_opts)
        if found == nil then
          reach, why_not = "unknown", tostring(found_why)
        else
          reach, fix = found.state, found.fix
        end
      end
      reach_kept, reach_at = { state = st.state, repo = repo_name, reach = reach, fix = fix, why = why_not }, Clock.monotonic_ns()
    end
    return { state = st.state, login = st.login, install = st.install, repo = repo_name, reach = reach, fix = fix, why = why_not }
  end
  -- Why the last sign-in ended without a token, shown until the next one starts.
  local gh_failed = ""
  -- Asks GitHub once whether the waiting sign-in's code was entered (no more often than it allows), and keeps the
  -- token where it was. It runs from the page's poll and from any look at the state (/connect), so a sign-in
  -- finishes even where the page lost its poll (a reload, an emptied log). False and why where it ended.
  local function poll_once(): boolean, string
    local code = gh_pending
    local client = AgentGithub.client_id(env_of(r))
    if code == nil or client == nil then return true, "" end
    local now = Clock.monotonic_ns()
    if now >= pending_until then
      gh_pending, gh_failed = nil, "the code expired: run /connect github again"
      return false, gh_failed
    end
    -- The page asks every `interval` seconds; a second page open at once must not make GitHub slow us down.
    if now - polled_at < Clock.seconds(code.interval) then return true, "" end
    polled_at = now
    local polled, why = GithubDevice.poll(client, code.device_code, device_opts)
    if polled == nil then
      gh_pending, gh_failed = nil, tostring(why)
      return false, gh_failed
    end
    if polled.interval ~= nil then code.interval = polled.interval end
    local token = polled.token
    if token == nil then return true, "" end
    gh_pending = nil
    -- The token is kept first: a failed look-up of who it is must not lose it.
    local path, path_why = settings_path(r)
    if path == nil then
      gh_failed = path_why
      return false, path_why
    end
    local db, open_why = Settings.open(path)
    if db == nil then
      gh_failed = open_why
      return false, open_why
    end
    local kept, put_why = Settings.keep(db, SIGNED_IN_TOKEN, GithubDevice.encode(token))
    local who, _ = GithubDevice.login(token.token, device_opts)
    if kept then kept, put_why = Settings.keep(db, SIGNED_IN_LOGIN, who or "?") end
    local _, _ = db:close()
    if not kept then
      gh_failed = "the GitHub token is not kept: " .. put_why
      return false, gh_failed
    end
    gh_failed = ""
    return true, ""
  end
  local function github_state(fresh?: boolean): Serve.GithubState
    if gh_pending ~= nil then local _, _ = poll_once() end
    local who = kept_login()
    if who ~= nil then
      local own = (env_of(r)("GITHUB_CLIENT_ID") or "") == ""
      local st: Serve.GithubState = { state = "in", login = who, install = if own then AgentGithub.INSTALL else nil end }
      -- Only the App cosmic ships has an install page this knows: another's reach is not asked.
      if own then return with_reach(st, fresh == true) end
      return st
    end
    local code = gh_pending
    if code ~= nil and Clock.monotonic_ns() < pending_until then
      return { state = "waiting", code = code.user_code, uri = code.verification_uri, interval = code.interval }
    end
    gh_pending = nil
    if AgentGithub.client_id(env_of(r)) == nil then return { state = "none" } end
    return { state = "out", why = if gh_failed ~= "" then gh_failed else nil end }
  end
  local github: Serve.GithubSignIn = {
    state = github_state,
    start = function(): Serve.GithubState?, string
      local client = AgentGithub.client_id(env_of(r))
      if client == nil then return nil, "no GitHub App to sign in with: set GITHUB_CLIENT_ID" end
      local code, why = GithubDevice.start(client, device_opts)
      if code == nil then return nil, tostring(why) end
      gh_pending, pending_until, polled_at, gh_failed = code, Clock.monotonic_ns() + Clock.seconds(code.expires_in), 0, ""
      return github_state(), ""
    end,
    poll = function(): Serve.GithubState?, string
      local ok, why = poll_once()
      if not ok then return nil, why end
      return github_state(true), ""
    end,
    logout = function(): boolean, string
      gh_pending = nil
      local path, why = settings_path(r)
      if path == nil then return false, why end
      local db, open_why = Settings.open(path)
      if db == nil then return false, open_why end
      local ok, gone_why = Settings.keep(db, SIGNED_IN_TOKEN, nil)
      if ok then ok, gone_why = Settings.keep(db, SIGNED_IN_LOGIN, nil) end
      local _, _ = db:close()
      if not ok then return false, gone_why end
      return true, ""
    end,
  }
  local library = Library.new{
    sessions = function(): Sqlite.Handle?, string return store(r) end,
    settings = function(): string?, string return settings_path(r) end,
    here = here,
    env = function(): function(name: string): string? return env_of(r) end,
    github = github,
  }
  -- The cookie's value and the URL's token are kept, so a page stays signed in from run to run, and the printed URL
  -- stays the same: one of each per port, as the cookie is.
  local sid, token: string?, string? = nil, nil
  local kept_path, _ = settings_path(r)
  if kept_path ~= nil then
    local db, _ = Settings.open(kept_path)
    if db ~= nil then
      local made, why = Settings.secret(db, "serve-sid:" .. tostring(port), new_secret)
      if made == nil then r.complain("serve: the sign-in is new each run: " .. why) end
      sid = made
      local kept_token, token_why = Settings.secret(db, "serve-token:" .. tostring(port), new_secret)
      if kept_token == nil then
        r.complain("serve: the URL's token is new each run: " .. token_why)
      end
      token = kept_token
      local _, _ = db:close()
    end
  end
  -- Where the URL was printed, so `serve --url` prints it again.
  local function printed(at: string)
    if kept_path == nil then return end
    local db, _ = Settings.open(kept_path)
    if db == nil then return end
    local _, _ = Settings.keep(db, "serve-origin:" .. tostring(port), at)
    local _, _ = db:close()
  end
  local open: function(url: string)? = nil
  if got.set["--open"] == true then
    local names, _ = sys.uname()
    local opener = if names ~= nil and names.sysname == "Darwin" then "open" else "xdg-open" end
    open = function(url: string)
      -- The URL holds the token: it goes to the opener's argv, never to the log.
      local ran, why = Child.run({ opener, url }, { timeout_ns = 10 * 1000 * 1000 * 1000 })
      if ran == nil then
        r.complain("serve: " .. opener .. ": " .. tostring(why))
      elseif ran.code ~= 0 then
        r.complain("serve: " .. opener .. " ended, code " .. tostring(ran.code))
      end
    end
  end
  -- The page's events and the server's own, in a file of their own beside settings.db ([`cmd.cosmic.agent.web.events`]).
  local events: Events.Store? = nil
  if kept_path ~= nil then
    local opened, why = Events.open(Fs.dirname(kept_path) .. "/events.db", r.complain)
    if opened == nil then r.complain("serve: no events are kept: " .. why) end
    events = opened
  end
  -- A restart onto the checkout's changes, with no rebuild (`cosmic --overlay`): the snapshots are kept beside
  -- settings.db, and the server starts itself again on them, in place, keeping its pid.
  local overlay_dir: string? = if kept_path ~= nil then Fs.dirname(kept_path) .. "/overlay" else nil end
  local self_path, _ = Proc.executable()
  local check_overlay: (function(): string?, string)? = nil
  local reexec: (function(overlay: boolean): string)? = nil
  if self_path ~= nil then
    local tool = self_path
    reexec = function(overlay: boolean): string
      local again: mut {string} = { tool }
      if overlay and overlay_dir ~= nil then
        again[#again + 1] = "--overlay"
        again[#again + 1] = overlay_dir
      end
      for _, word in ipairs(argv) do
        again[#again + 1] = word
      end
      -- A snapshot this process was started on is not handed on: the new one names its own, or none.
      local env = Env.all()
      env["COSMIC_OVERLAY"] = ""
      env["COSMIC_OVERLAY_PID"] = ""
      return tostring(Proc.exec(again, { env = env }))
    end
    if overlay_dir ~= nil then
      local into = overlay_dir
      check_overlay = function(): string?, string
        -- The check `cosmic --overlay <dir>` makes with no command: it compiles the changed files, and refuses an
        -- error the change brings in, so the server stops only for a change that loads.
        local ran, why = Child.run({ tool, "--overlay", into }, { timeout_ns = Clock.seconds(300), stdout = "capture",
          stderr = "stdout" })
        if ran == nil then return nil, "cosmic --overlay did not run: " .. tostring(why) end
        local said = (ran.stdout or ""):gsub("%s+$", "")
        if ran.code ~= 0 then return nil, "the checkout's changes do not load: " .. said end
        if said:find("overlay: 0 changed", 1, true) ~= nil then
          return nil, "the checkout has no .tl change from the tool that runs"
        end
        return (said:match("overlay: [^\n]*") or said), ""
      end
    end
  end
  local base = r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com"
  return Page.main{
    overlay = check_overlay, reexec = reexec,
    events = events,
    command = command, child = child, port = port, say = r.complain, library = library, origin = origin,
    socket = plan.socket, logins = plan.logins, tailnet = plan.tailnet, token = token, printed = printed, sid = sid,
    open = open, bind = plan.bind, assets = got.values["--assets"],
    restart_file = got.values["--restart-file"],
    releases = got.values["--releases"],
    ready = function(): boolean
      local env = env_of(r)
      local own, _ = Auth.from(env, base)
      local other, _ = Auth.openrouter(env)
      return own ~= nil or other ~= nil
    end,
  }
end

return ServeCli
