--- What the subcommands of `cosmic agent` share: the run's io and kit, its exit codes, and where it reads its
--- settings, accounts, sandbox and backend.

local Agent = require("cosmic.agent")
local AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Anthropic = require("cosmic.agent.anthropic")
local Auth = require("cosmic.agent.auth")
local Budget = require("cosmic.agent.budget")
local Clock = require("cosmic.clock")
local Config = require("cosmic.agent.config")
local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Grant = require("cosmic.relay.grant")
local Hash = require("cosmic.hash")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Models = require("cosmic.agent.models")
local OpenRouter = require("cosmic.agent.openrouter")
local Policy = require("cosmic.agent.policy")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Provider = require("cosmic.agent.provider")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Settings = require("cosmic.agent.settings")
local Signal = require("cosmic.signal")
local Sqlite = require("cosmic.sqlite")
local sys = require("cosmic.sys")
local Worker = require("cosmic.agent.worker")
local type SnippetWorker = require("cmd.cosmic.agent.worker")

local record Base
  --- What the verb takes from the build, which the subcommands may not import: the formatter and the checker.
  record Kit
    --- A run call's code laid out as `cosmic fix` lays out a Teal file, or nil where the formatter refuses it.
    format: function(code: string): string?
    --- The snippet checker `cosmic agent worker` checks the run tool's snippets with ([`build.check`]), made of its
    --- options: nil and why where it cannot be made.
    check: function(options: SnippetWorker.CheckerOptions): (SnippetWorker.Checker?, string)
  end

  --- A hold of the signals over one turn.
  record Hold
    --- The signal caught since the hold began, or 0.
    caught: function(): integer
    --- Ends the hold, without acting on what it caught.
    release: function()
  end

  --- Where `run` reads and writes: what a test stands in for.
  record Io
    --- Writes one line to standard output, adding its newline.
    out: function(line: string)
    --- Writes one complaint line, without its newline.
    err: function(line: string)
    --- The next line typed, `prompt` shown first where standard input
    --- is a terminal: nil at its end.
    read_line: function(prompt: string): string?
    --- Waits at most `ns` nanoseconds for a whole line, or the end, on
    --- standard input: whether one came, for [`read_line`] to take. Nil
    --- where nothing waits: [`read_line`] alone is used.
    wait?: function(ns: integer): boolean
    --- The time, as [`Clock.now_ns`] gives it; nil for that.
    now?: function(): integer
    --- All of standard input ([`Flags.read`] of "-"), or nil and why it could not be read.
    read_all: function(): string?, string
    --- The next whole line typed while the model works, without
    --- waiting: nil where none is whole yet.
    typed: function(): string?
    --- Holds SIGINT and SIGTERM while a turn runs ([`Signal.guard`]).
    hold: function(): Base.Hold
    --- Whether a person types into standard input.
    tty: function(): boolean
    --- The environment variable `name`.
    env: function(name: string): string?
    --- What opens the API's requests; nil for [`Http.open`].
    send?: Agent.Send
    --- What starts run's worker; nil for [`Worker.new`]'s `cosmic agent worker` of this program's own file.
    worker?: function(): Worker.Set
  end

  --- One run of the verb: its io, and what it read of the environment.
  record Run
    io: Base.Io
    complain: function(line: string)
    --- What the build gives it.
    kit: Base.Kit
    --- The variables Fs.data_dir and Fs.cache_dir read.
    environment: {string: string}
  end

  --- Where a run sends its conversation, and how it signs.
  record Backend
    provider: Provider
    --- The model, as the provider names it.
    model: string
    sign: Auth.Sign
    --- The API's root.
    base: string
  end

  --- A session and the descriptor of its lock ([`hold_session`]), or nil where none was held.
  type Opened = {session: Agent.Session, lock: integer?}

  OK: integer
  FAILED: integer
  REFUSED: integer
  UNDONE: integer
  standard: Base.Io
  SIGNED_IN_TOKEN: string
  SIGNED_IN_LOGIN: string
end

local type Run = Base.Run
local type Backend = Base.Backend

--- The exit codes: done, a turn that failed, a command line refused, a run that could not do what was asked.
Base.OK = 0
Base.FAILED = Flags.FAILED
Base.REFUSED = Flags.REFUSED
Base.UNDONE = Flags.UNDONE

--- Writes `text` to standard output, as given: false and why where the bytes did not all go.
function Base.put(text: string): boolean, string
  local wrote, why = Fs.put(Fs.stdout, text)
  if not wrote then return false, tostring(why) end
  return true, ""
end

--- Writes one complaint line to standard error, adding its newline.
local function err(line: string)
  local _, _ = Fs.put(Fs.stderr, line .. "\n")
end

--- What a run of the verb `name` complains through: `line` goes to `err` as `cosmic: <name>: <line>`.
function Base.complainer(name: string, to: function(line: string)): function(line: string)
  return function(line: string)
    to("cosmic: " .. name .. ": " .. line)
  end
end

-- What standard input holds past the last line read.
local pending = ""

local function read_line(prompt: string): string?
  if Proc.is_tty(Fs.stdin) then local _, _ = Fs.put(Fs.stdout, prompt) end
  while true do
    local nl = pending:find("\n", 1, true)
    if nl ~= nil then
      local line = pending:sub(1, nl - 1)
      pending = pending:sub(nl + 1)
      return line
    end
    local chunk, _ = Fs.take(Fs.stdin, 4096)
    if chunk == nil or chunk == "" then
      if pending == "" then return nil end
      local line = pending
      pending = ""
      return line
    end
    pending = pending .. chunk
  end
end

local function wait(ns: integer): boolean
  local deadline = Clock.now_ns() + ns
  while pending:find("\n", 1, true) == nil do
    local left = deadline - Clock.now_ns()
    if left <= 0 then return false end
    local ready, _ = Poll.readable(Fs.stdin, left)
    if not ready then return false end
    local chunk, _ = Fs.take(Fs.stdin, 4096)
    -- The end is for read_line to see.
    if chunk == nil or chunk == "" then return true end
    pending = pending .. chunk
  end
  return true
end

local function typed(): string?
  while pending:find("\n", 1, true) == nil do
    local ready, _ = Poll.readable(Fs.stdin, 0)
    if not ready then return nil end
    local chunk, _ = Fs.take(Fs.stdin, 4096)
    if chunk == nil or chunk == "" then return nil end
    pending = pending .. chunk
  end
  local nl = assert(pending:find("\n", 1, true))
  local line = pending:sub(1, nl - 1)
  pending = pending:sub(nl + 1)
  return line
end

local function hold(): Base.Hold
  local guard, _ = Signal.guard()
  return {
    caught = function(): integer return if guard ~= nil then guard:cancelled() else 0 end end,
    release = function()
      if guard == nil then return end
      -- Ctrl-C stops the turn alone; SIGTERM, delivered again as the guard
      -- closes, ends the run once the turn is kept.
      if guard:cancelled() == 2 then
        local _, _ = guard:release()
      else
        local _, _ = guard:close()
      end
    end,
  }
end

local function read_all(): string?, string
  local text, why = Flags.read("-")
  if text == nil then return nil, why end
  return text, ""
end

Base.standard = {
  out = function(line: string) local _, _ = Base.put(line .. "\n") end,
  err = err,
  read_line = read_line,
  wait = wait,
  read_all = read_all,
  typed = typed,
  hold = hold,
  tty = function(): boolean return Proc.is_tty(Fs.stdin) end,
  env = Env.get,
}

--- `n` tokens, short: 950, 12.3k, 1.2M.
function Base.tokens(n: integer): string
  if n < 1000 then return tostring(n) end
  if n < 1000000 then return string.format("%.1fk", n / 1000) end
  return string.format("%.1fM", n / 1000000)
end

--- The build that sends each request: the start of this binary's SHA-256,
--- as `cosmic --version` prints it whole; "" where it cannot be read.
function Base.build(): string
  local path, _ = Proc.executable()
  if path == nil then return "" end
  local digest, _ = Hash.hex_file("sha256", path)
  return if digest ~= nil then digest:sub(1, 12) else "" end
end

--- The working directory.
function Base.cwd(r: Run): string
  local here, _ = Fs.absolute(".")
  return here or r.io.env("PWD") or "."
end

--- The tool as a command line that starts it again names it (herdr's resume, a + menu entry): bare where PATH finds
--- it, so an update in place is what starts; else this executable's path.
function Base.tool_program(): string
  local on_path, _ = Proc.find("cosmic")
  if on_path ~= nil then return "cosmic" end
  return (Proc.executable()) or "cosmic"
end

--- The sessions database, or nil and why.
function Base.store(r: Run): Sqlite.Handle?, string
  local dir, why = Fs.data_dir("cosmic", { environment = r.environment })
  if dir == nil then return nil, "no data directory: " .. tostring(why) end
  return Sessions.open(dir .. "/agent/sessions.db")
end

--- The settings file ([`cosmic.agent.settings`]) beside sessions.db, or nil and why.
function Base.settings_path(r: Run): string?, string
  local dir, why = Fs.data_dir("cosmic", { environment = r.environment })
  if dir == nil then return nil, "no data directory: " .. tostring(why) end
  return dir .. "/agent/settings.db", ""
end

--- The environment, with the settings standing in for what it does not set.
function Base.env_of(r: Run): function(name: string): string?
  local path, _ = Base.settings_path(r)
  if path == nil then return r.io.env end
  return Settings.env(path, r.io.env)
end

--- What serves a snippet's budget and provider.get ([`Tools.Context`] `accounts`): the provider's API read over HTTP
--- with the credentials `r`'s settings hold ([`cosmic.agent.budget`]), none of which the snippet sees.
function Base.accounts_for(r: Run): function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  local function get(url: string, headers: {string: string}): Budget.Reply?, string
    local reply, bad = Http.request("GET", url, { timeout_ns = Clock.seconds(20), headers = headers })
    if reply == nil then return nil, tostring(bad) end
    return { status = reply.status, body = reply.body }, ""
  end
  return function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local provider = args["provider"]
    if not (provider is string) then
      return nil, Failure.new(name .. ": the call names no provider")
    end
    if name == "provider.get" then
      local path = args["path"]
      if not (path is string) then
        return nil, Failure.new("provider.get: the call names no path")
      end
      local value, why = Budget.fetch(provider, path, Base.env_of(r), get)
      if value == nil then return nil, Failure.new(why) end
      return value
    end
    local by: mut {string} = {}
    for _, v in ipairs(Json.array_of(args["by"]) or {}) do
      if v is string then by[#by + 1] = v end
    end
    local bucket = args["bucket"]
    local ask: Budget.Ask = { since = Json.integer_of(args["since"]), before = Json.integer_of(args["before"]),
      by = by, bucket = if bucket is string then bucket else nil end }
    local reading, why = Budget.read(provider, Base.env_of(r), get, ask)
    if reading == nil then return nil, Failure.new(why) end
    local value, bad = Json.to_value(reading)
    if value == nil then return nil, Failure.new("budget: " .. tostring(bad)) end
    return value
  end
end

--- Where the signed-in GitHub user's token is kept: the secret of settings.db that [`AgentGithub.user`] reads and
--- writes. Nil where there is no data directory.
Base.SIGNED_IN_TOKEN = "github-user"
Base.SIGNED_IN_LOGIN = "github-login"

local function github_saved(r: Run): AgentGithub.Saved?
  local path, _ = Base.settings_path(r)
  if path == nil then return nil end
  return {
    read = function(): string?
      if Fs.status(path) == nil then return nil end
      local db, _ = Settings.open(path)
      if db == nil then return nil end
      local text, _ = Settings.kept(db, Base.SIGNED_IN_TOKEN)
      local _, _ = db:close()
      return text
    end,
    write = function(text?: string): boolean, string
      local db, why = Settings.open(path)
      if db == nil then return false, why end
      local ok, put_why = Settings.keep(db, Base.SIGNED_IN_TOKEN, text)
      local _, _ = db:close()
      if not ok then return false, put_why end
      return true, ""
    end,
  }
end

--- The signed-in GitHub user's token, for [`AgentGithub.from`]: nil where none is signed in.
function Base.github_user(r: Run, env: function(string): string?): AgentGithub.Source?
  local saved = github_saved(r)
  if saved == nil then return nil end
  return AgentGithub.user(saved, AgentGithub.client_id(env) or "", { timeout_ns = Clock.seconds(30) })
end

--- What `--modules` lets snippets load code from ([`Worker.Options`] `modules`): nil where it is not given, {} for
--- `none`.
function Base.modules_of(got: Flags.Parsed): {string}?, string
  local given = got.values["--modules"]
  if given == nil then return nil, "" end
  local out: mut {string} = {}
  local none = false
  for word in given:gmatch("[^,]+") do
    local trimmed = word:match("^%s*(.-)%s*$") or ""
    if trimmed == "none" then
      none = true
    elseif trimmed ~= "" then
      if trimmed ~= "cosmic" then
        local status, _ = Fs.status(trimmed)
        if status == nil or not status.is_dir then
          return nil, "--modules: " .. trimmed .. " is no directory; each word is cosmic, a directory, or none alone"
        end
      end
      out[#out + 1] = trimmed
    end
  end
  if none and #out > 0 then
    return nil, "--modules: none loads no code, so it stands alone; drop it, or the other words"
  end
  return out, ""
end

--- The commands' kept home, under the agent's cache, which [`Fs.cache_dir`]
--- makes and holds to its owner; nil where there is none.
function Base.sandbox_home(r: Run): string?
  local dir, _ = Fs.cache_dir("agent", { environment = r.environment })
  if dir == nil then return nil end
  return dir .. "/home"
end

--- The MCP config read by default: `$XDG_CONFIG_HOME/cosmic/mcp.json`, else `$HOME/.config/cosmic/mcp.json`.
function Base.mcp_config(r: Run): string
  local base = r.io.env("XDG_CONFIG_HOME") or ""
  if base:sub(1, 1) ~= "/" then base = (r.io.env("HOME") or "") .. "/.config" end
  return base .. "/cosmic/mcp.json"
end

--- The MCP servers `got` names: those of `--mcp`'s file, else of the default config where it is there, else none;
--- or nil and why.
function Base.mcp_servers(r: Run, got: Flags.Parsed): {AgentMcp.Server}?, string
  local given = got.values["--mcp"]
  local path = given or Base.mcp_config(r)
  if given == nil then
    local status, _ = Fs.status(path)
    if status == nil or not status.exists then return {}, "" end
  end
  local servers, why = AgentMcp.load(path)
  if servers == nil then
    return nil, (if given ~= nil then "--mcp: " else "" end) .. tostring(why)
  end
  return servers, ""
end

--- What the tools may not reach, which no PATH entry and no grant may give: cosmic's data and cache directories, and
--- the directories of the MCP config, the default and `named`.
local function kept_out(r: Run, named?: string): {string}
  local out: mut {string} = {}
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment, make = false })
  if data ~= nil then out[#out + 1] = data end
  local cache, _ = Fs.cache_dir("agent", { environment = r.environment, make = false })
  if cache ~= nil then out[#out + 1] = Fs.dirname(cache) end
  -- The MCP config, the default and the one --mcp names, where each lies and where its links lead: a tool that wrote
  -- it would choose what the next session starts, and with what rights.
  local configs: mut {string} = { Base.mcp_config(r) }
  if named ~= nil then configs[#configs + 1] = named end
  for _, config in ipairs(configs) do
    local absolute = if config:sub(1, 1) == "/" then config else Base.cwd(r) .. "/" .. config end
    out[#out + 1] = Fs.dirname(absolute)
    local real, _ = Fs.absolute(absolute)
    if real ~= nil then out[#out + 1] = Fs.dirname(real) end
  end
  return out
end

--- The policy the options of `got` ask for in `here`: nil and "" for
--- --sandbox off, or nil and why.
function Base.policy_of(r: Run, got: Flags.Parsed, here: string): Sandbox.Policy?, string
  local grants: mut {Sandbox.Path} = {}
  for _, given_grant in ipairs(got.all["--grant"] or {}) do
    local path, letters = given_grant:match("^(.-):(%a+)$")
    if letters ~= nil and letters:match("^[rwxc]+$") == nil then
      return nil, "--grant " .. given_grant .. ": the letters are of rwxc"
    end
    local named = path or given_grant
    local home = r.io.env("HOME") or ""
    if named == "~" or named:sub(1, 2) == "~/" then named = home .. named:sub(2) end
    local real, real_why = Fs.absolute(if named:sub(1, 1) == "/" then named else here .. "/" .. named end)
    if real == nil then return nil, "--grant " .. given_grant .. ": " .. tostring(real_why) end
    grants[#grants + 1] = { path = real, letters = letters or "r" }
  end
  local connect: mut {string} = {}
  for _, target in ipairs(got.all["--connect"] or {}) do
    local parsed, parse_why = Grant.parse(target)
    if parsed == nil then return nil, "--connect " .. target .. ": " .. tostring(parse_why) end
    connect[#connect + 1] = parsed.text
  end
  if got.values["--sandbox"] == "off" and (#grants > 0 or #connect > 0 or got.set["--network"] == true) then
    return nil, "--network, --connect and --grant hold a sandbox, which --sandbox off has none of"
  end
  local executable, _ = Proc.executable()
  return Policy.of(here, { mode = got.values["--sandbox"] or "write", home = Base.sandbox_home(r),
    path = r.io.env("PATH"), user_home = r.io.env("HOME"), kept_out = kept_out(r, got.values["--mcp"]),
    network = got.set["--network"] == true, connect = connect, grants = grants,
    cert_file = r.io.env("SSL_CERT_FILE"), executable = executable })
end

-- What each unit of --budget's time is, in seconds.
local SECONDS_OF <const>: {string: number} = { [""] = 1, s = 1, m = 60, h = 3600 }

--- The budget `text` names, as `--budget` takes it: limits joined by
--- commas, each tokens=N, cost=USD, turns=N or time=N (seconds, or with
--- s, m or h), such as `cost=0.50,time=10m`. Nil and why where it names
--- none, one twice, or a value not a positive number.
function Base.budget_of(text: string): Agent.Budget?, string
  local most_tokens, turns: integer?, integer? = nil, nil
  local cost, seconds: number?, number? = nil, nil
  local named: mut {string: boolean} = {}
  local usage = "--budget takes limits joined by commas: tokens=N, cost=USD, turns=N, time=N[s|m|h]"
  for part in text:gmatch("[^,]+") do
    local key, value = part:match("^%s*(%a+)=(.-)%s*$")
    if key == nil or value == nil then return nil, usage .. "; not one: " .. part end
    if named[key] == true then return nil, "--budget names " .. key .. " twice" end
    named[key] = true
    if key == "tokens" or key == "turns" then
      local n = if value:match("^[1-9]%d*$") then math.tointeger(tonumber(value)) else nil end
      if n == nil then
        return nil, "--budget " .. key .. " takes a positive whole number: " .. value
      end
      if key == "tokens" then most_tokens = n else turns = n end
    elseif key == "cost" then
      local n = if value:match("^%d*%.?%d+$") then tonumber(value) else nil end
      if n == nil or n <= 0 then
        return nil, "--budget cost takes a positive number of USD: " .. value
      end
      cost = n
    elseif key == "time" then
      local amount, unit = value:match("^(%d*%.?%d+)([smh]?)$")
      local n = if amount ~= nil then tonumber(amount) else nil end
      local per = if unit ~= nil then SECONDS_OF[unit] else nil end
      if n == nil or per == nil or n <= 0 then
        return nil, "--budget time takes a positive number of seconds, or of s, m or h: " .. value
      end
      seconds = n * per
    else
      return nil, usage .. "; not a limit: " .. key
    end
  end
  if next(named) == nil then return nil, usage end
  return { tokens = most_tokens, cost = cost, turns = turns, seconds = seconds }, ""
end

--- Holds session `id` for this run, so no other run appends to it at once: the lock's descriptor, or nil where
--- another run holds it (why is "" then), or nil and why. The lock ends when the descriptor closes, or the run.
function Base.hold_session(r: Run, id: integer): integer?, string
  local dir, why = Fs.data_dir("cosmic", { environment = r.environment })
  if dir == nil then return nil, "no data directory: " .. tostring(why) end
  local path = dir .. "/agent/held-" .. tostring(id) .. ".lock"
  local fd, open_why = sys.open(path, sys.O_RDWR | sys.O_CREAT, 0x180)
  if fd == nil then return nil, path .. ": " .. tostring(open_why) end
  local locked, lock_why, errno = sys.flock(fd, "exclusive", 0)
  if locked then return fd, "" end
  local _, _ = sys.close(fd)
  -- A wait of 0 ms on a held lock ends in ETIMEDOUT.
  if sys.errno_name(errno) == "ETIMEDOUT" then return nil, "" end
  return nil, path .. ": " .. tostring(lock_why)
end

--- The backend the model `name` names: opus, sonnet or haiku is the latest of each ([`Agent.MODELS`]), a name with a
--- slash is OpenRouter's (openai/gpt-5) as it is, and a Claude API name (claude-opus-5-5) is as it is. Nil and why
--- where the name is no model, or the credential it needs is unset.
function Base.backend_for(r: Run, name: string): Backend?, string
  local env = Base.env_of(r)
  if Auth.routed(name) then
    if name:match("^[%w._:/-]+$") == nil then
      return nil, "--model " .. name .. " is not an OpenRouter model: name it vendor/name, such as anthropic/claude-haiku-4.5"
    end
    local sign, why = OpenRouter.sign(env)
    if sign == nil then return nil, why end
    return { provider = OpenRouter.provider, model = name, sign = sign, base = OpenRouter.base_url(env) }, ""
  end
  local model: string? = nil
  if name:match("^claude%-") ~= nil and name:match("^[%w._:-]+$") ~= nil then
    model = name
  else
    model = if name == "opus" then Agent.MODELS.opus elseif name == "sonnet" then Agent.MODELS.sonnet
      elseif name == "haiku" then Agent.MODELS.haiku else nil end
  end
  if model == nil then
    return nil, "--model takes opus, sonnet or haiku, not " .. name ..
      " (or a claude-... name, or an OpenRouter model, vendor/name)"
  end
  local base = r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com"
  local sign, why = Auth.from(env, base)
  if sign == nil then return nil, why end
  return { provider = Anthropic.provider, model = model, sign = sign, base = base }, ""
end

--- The model that names sessions where only an OpenRouter key is set.
local NAMER_MODEL <const> = "anthropic/claude-haiku-4.5"

--- What names a session, whatever the session's own backend: COSMIC_AGENT_NAMER_MODEL (a setting or the
--- environment; a model [`backend_for`] takes) where set, else Haiku on the Messages API where an Anthropic
--- credential is, else [`NAMER_MODEL`] on OpenRouter where its key is, else none: the session stays unnamed.
--- A model named and not to be had gives none, never the session's own dearer model.
function Base.namer_for(r: Run): Agent.Namer?
  local set = Base.env_of(r)("COSMIC_AGENT_NAMER_MODEL")
  local wanted = if set ~= nil and set ~= "" then set else "haiku" end
  local chosen, _ = Base.backend_for(r, wanted)
  if chosen == nil and wanted == "haiku" then
    local other, _ = Base.backend_for(r, NAMER_MODEL)
    chosen = other
  end
  if chosen == nil then return nil end
  return { provider = chosen.provider, model = chosen.model, sign = chosen.sign, base_url = chosen.base }
end

--- The effort saved as the default (/effort --default), nil where none is or it is not one.
function Base.saved_effort(r: Run): string?
  local saved = Base.env_of(r)("AGENT_EFFORT")
  if saved == nil then return nil end
  local ok, _ = Config.default("effort", saved)
  if not ok then return nil end
  return saved
end

--- The backend `got` names: --model, else `kept` (the model a session used last), else the default. A model named
--- maker/model goes to OpenRouter by itself; --provider (or COSMIC_AGENT_PROVIDER) says it where no model is named.
--- With only an OpenRouter key, a run that names no model goes to OpenRouter. Nil and why where it cannot be had.
function Base.backend(r: Run, got: Flags.Parsed, kept?: string): Backend?, string
  local asked = got.values["--model"]
  -- Flag, then the session's last model, then the saved default (/model --default); a bad saved one is ignored.
  local saved = Base.env_of(r)("AGENT_MODEL")
  if saved ~= nil then
    local ok, _ = Config.default("model", saved)
    if not ok then saved = nil end
  end
  local name = asked or kept or saved
  local named = got.values["--provider"] or r.io.env("COSMIC_AGENT_PROVIDER")
  if named == "" then named = nil end
  if named ~= nil and named ~= "anthropic" and named ~= "openrouter" then
    return nil, "--provider is anthropic or openrouter"
  end
  if named == "openrouter" and name == nil then
    return nil, "--provider openrouter needs --model vendor/name, such as anthropic/claude-haiku-4.5 " ..
      "(the models are listed at https://openrouter.ai/models)"
  end
  if name ~= nil and named ~= nil and Auth.routed(name) ~= (named == "openrouter") then
    if named == "openrouter" then
      return nil, "--model " .. name .. " is not an OpenRouter model: name it vendor/name, such as anthropic/claude-haiku-4.5"
    end
    return nil, "--model " .. name .. " does not go with --provider anthropic: a name with a slash is OpenRouter's"
  end
  if name == nil then
    -- The page's default (Sol) where an OpenRouter key is set and no provider says otherwise; else cosmic.agent's.
    name = Agent.MODEL
    local own, _ = Auth.from(Base.env_of(r), r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com")
    local other, _ = OpenRouter.sign(Base.env_of(r))
    if other ~= nil and named ~= "anthropic" then
      name = Models.DEFAULT
    elseif named == "openrouter" or (named == nil and own == nil and other ~= nil) then
      name = Auth.OPENROUTER_MODEL
    end
  end
  return Base.backend_for(r, name)
end

return Base
