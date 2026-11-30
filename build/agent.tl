--- `cosmic agent`: a small coding agent, after pi. Claude, through the
--- Messages API, with one tool, run, which checks and runs snippets in
--- the cosmic environment: they read, write and edit files, run programs
--- where --commands lets them, and query what it has kept, held to a
--- sandbox. `cosmic agent worker` is the process that runs the snippets
--- ([`build.agent_worker`]); the agent starts it. [`cosmic.agent`] runs the loop; this reads the
--- command line, opens the sessions database and writes what the model
--- says.
---
--- `cosmic agent ask [prompt...]` runs one prompt to the end: the words
--- given, else all of standard input. `chat` takes a prompt a line, in
--- one conversation, until `/exit` or the end of standard input. `resume`
--- finishes the turn a run left unfinished. ask and chat go on with the
--- newest session here unless `--new`; `--fork` goes on in a copy of
--- one. `rpc` runs one session for
--- another program. `sessions` lists the newest sessions in the working
--- directory, `prompt` prints the system prompt the model reads (then the
--- working directory, which follows it past its cache mark), and
--- `policy` the sandbox the tools would run under (`policy clear-home`
--- empties the commands' kept home).
---
--- A snippet of the run tool may call MCP servers through the agent
--- ([`cosmic.agent.host`]): those of the config `--mcp` names, else of
--- `~/.config/cosmic/mcp.json` (`$XDG_CONFIG_HOME/cosmic/mcp.json`)
--- where it is there ([`cosmic.agent.mcp`] holds its form). Each server
--- runs sandboxed unless its config says not, starts at its first call,
--- and ends with the session. The tools cannot reach that directory, so
--- no tool chooses what a later session starts.
---
--- On Linux ask, chat, resume and rpc run the session itself held: the
--- agent starts itself again in a sandbox of its own (`cosmic docs
--- cosmic.agent.policy`'s Policy.session) that has what its tools and its
--- MCP servers are granted, its sessions and cache, the instructions
--- files and configs it reads, the API's host and the servers' at a
--- url, and nothing else. A terminal reaches it through a pty of its own
--- (as `cosmic sandbox` relays one), signals are passed on to it, and a
--- standard stream that is a file is copied through. With --sandbox off
--- it runs unheld, with your user's rights, as its tools do; with an MCP
--- server that runs unsandboxed too, and says so on standard error. A
--- host that cannot hold it (no user namespaces) refuses the session.
---
--- The turn's answer goes to standard output. Each tool call, and what
--- the model says on the way, go to standard error. `ask --json` and `rpc` print events instead, one JSON
--- object a line, each after what it tells of is kept (but a delta):
---
---     {"type":"session","id":7}            the session (rpc adds
---                                          "unfinished", true or false)
---     {"type":"message","message":{...}}   a message joined the
---                                          conversation, as the API
---                                          takes it: a prompt, a reply,
---                                          or tool results
---     {"type":"delta","text":"...","index":0}   a piece of the model's
---                                          words as they arrive, before
---                                          the message that holds them;
---                                          index is its content block.
---                                          A failed stream ends the turn
---                                          after its pieces: drop them
---     {"type":"tool","name":"run","input":{...}}   a tool call starts
---     {"type":"result","name":"run","is_error":false}   it ended
---     {"type":"request","request":{...}}   a request ended: its model,
---                                          status, ms, tokens and cost
---     {"type":"end","ok":true}             the turn ended; when ok is
---                                          false, "error" says why
---     {"type":"error","error":"..."}       a command was refused
---     {"type":"spawn","id":9,"task":"..."} rpc --children or --root: a
---                                          snippet made session 9 (Host.session_start);
---                                          the reader runs it (serve does)
---     {"type":"tell","id":9,"from":7,"text":"..."}  rpc --children or --root:
---                                          a prompt for session 9
---                                          (Host.session_send)
---     {"type":"name","id":7,"name":"..."}  rpc --children or --root: this
---                                          session named itself (Host.session_rename)
---
--- rpc reads commands, one JSON object a line, until standard input ends:
---
---     {"type":"prompt","text":"..."}       runs a turn
---     {"type":"steer","text":"..."}        during a turn: goes to the
---                                          model after the tool running,
---                                          and skips the calls after it
---     {"type":"follow_up","text":"..."}    during a turn: runs after it
---     {"type":"abort"}                     stops the turn at the next
---                                          step (SIGINT stops a tool or
---                                          a request at once)
---     {"type":"resume"}                    finishes an unfinished turn
---     {"type":"clear"}                     between turns: empties the
---                                          context ([`Sessions.clear`]);
---                                          answered by {"type":"cleared",
---                                          "id":7,"into":12}
---
--- Between turns, steer and follow_up run as prompts.
---
--- Like `cosmic json` it prints no summary: its standard output is the
--- model's words, or the events. Exit 0 is ok, 1 an ask or resume turn
--- that failed or a database it could not open (chat and rpc go on past a
--- failed turn, and say why on standard error or in its end event), 2 a command line it refuses or a session
--- it cannot start (no credential, no such session). Complaints go to
--- standard error as `cosmic: agent: ...`. Its `spec`
--- (build/verb_spec.tl) is `bare`.

local Agent = require("cosmic.agent")
local AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Anthropic = require("cosmic.agent.anthropic")
local Auth = require("cosmic.agent.auth")
local Audio = require("cosmic.agent.audio")
local Image = require("cosmic.agent.image")
local OpenRouter = require("cosmic.agent.openrouter")
local Provider = require("cosmic.agent.provider")
local Child = require("cosmic.child")
local Verb = require("cosmic.cli.agent")
local Budget = require("cosmic.agent.budget")
local Clock = require("cosmic.clock")
local GithubDevice = require("cosmic.github_device")
local Git = require("cosmic.git")
local Github = require("cosmic.github")
local Codec = require("cosmic.codec")
local Env = require("cosmic.env")
local Config = require("cosmic.agent.config")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Grant = require("cosmic.relay.grant")
local sys = require("cosmic.sys")
local Hash = require("cosmic.hash")
local Worker = require("cosmic.agent.worker")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Failure = require("cosmic.failure")
local Number = require("cosmic.number")
local String = require("cosmic.string")
local Poll = require("cosmic.poll")
local Policy = require("cosmic.agent.policy")
local Proc = require("cosmic.proc")
local Rand = require("cosmic.rand")
local Prompt = require("cosmic.agent.prompt")
local Tutorial = require("build.agent_tutorial")
local Meta = require("build.agent_meta")
local Models = require("build.agent_models")
local Name = require("build.agent_name")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local type Serve = require("build.agent_serve")
local Events = require("build.agent_events")
local Settings = require("cosmic.agent.settings")
local Usage = require("build.agent_usage")
local Show = require("cosmic.agent.show")
local Signal = require("cosmic.signal")
local Sqlite = require("cosmic.sqlite")
local Url = require("cosmic.url")
local TermRelay = require("build.term_relay")
local bare = require("build.bare")
local verb_spec = require("build.verb_spec")

--- The `cosmic agent` verb: `run` is what [`build/dispatch.tl`] calls.
local record verb
  --- The verb's registration: see build/verb_spec.tl.
  mut spec: verb_spec.Spec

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
    hold: function(): verb.Hold
    --- Whether a person types into standard input.
    tty: function(): boolean
    --- The environment variable `name`.
    env: function(name: string): string?
    --- What opens the API's requests; nil for [`Http.open`].
    send?: Agent.Send
    --- What starts run's worker; nil for [`Worker.new`]'s `cosmic agent worker` of this program's own file.
    worker?: function(): Worker.Set
  end
end

local subcommands = Verb.subcommands or {}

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

local function hold(): verb.Hold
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

local standard: verb.Io = {
  out = function(line: string) local _, _ = bare.out(line .. "\n") end,
  err = bare.err,
  read_line = read_line,
  wait = wait,
  read_all = read_all,
  typed = typed,
  hold = hold,
  tty = function(): boolean return Proc.is_tty(Fs.stdin) end,
  env = Env.get,
}

--- `n` tokens, short: 950, 12.3k, 1.2M.
local function tokens(n: integer): string
  if n < 1000 then return tostring(n) end
  if n < 1000000 then return string.format("%.1fk", n / 1000) end
  return string.format("%.1fM", n / 1000000)
end

--- The build that sends each request: the start of this binary's SHA-256,
--- as `cosmic --version` prints it whole; "" where it cannot be read.
local function build(): string
  local path, _ = Proc.executable()
  if path == nil then return "" end
  local digest, _ = Hash.hex_file("sha256", path)
  return if digest ~= nil then digest:sub(1, 12) else "" end
end

--- One run of the verb: its io, and what it read of the environment.
local record Run
  io: verb.Io
  complain: function(line: string)
  --- The variables Fs.data_dir and Fs.cache_dir read.
  environment: {string: string}
end

--- The working directory.
local function cwd(r: Run): string
  local here, _ = Fs.absolute(".")
  return here or r.io.env("PWD") or "."
end

--- The sessions database, or nil and why.
local function store(r: Run): Sqlite.Handle?, string
  local dir, why = Fs.data_dir("cosmic", { environment = r.environment })
  if dir == nil then return nil, "no data directory: " .. tostring(why) end
  return Sessions.open(dir .. "/agent/sessions.db")
end

--- The settings file ([`cosmic.agent.settings`]) beside sessions.db, or nil and why.
local function settings_path(r: Run): string?, string
  local dir, why = Fs.data_dir("cosmic", { environment = r.environment })
  if dir == nil then return nil, "no data directory: " .. tostring(why) end
  return dir .. "/agent/settings.db", ""
end

--- The environment, with the settings standing in for what it does not set.
local function env_of(r: Run): function(name: string): string?
  local path, _ = settings_path(r)
  if path == nil then return r.io.env end
  return Settings.env(path, r.io.env)
end

--- What serves a snippet's budget and provider.get ([`Tools.Context`] `accounts`): the provider's API read over HTTP
--- with the credentials `r`'s settings hold ([`cosmic.agent.budget`]), none of which the snippet sees.
local function accounts_for(r: Run): function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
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
      local value, why = Budget.fetch(provider, path, env_of(r), get)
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
    local reading, why = Budget.read(provider, env_of(r), get, ask)
    if reading == nil then return nil, Failure.new(why) end
    local value, bad = Json.to_value(reading)
    if value == nil then return nil, Failure.new("budget: " .. tostring(bad)) end
    return value
  end
end

--- Where the signed-in GitHub user's token is kept: the secret of settings.db that [`AgentGithub.user`] reads and
--- writes. Nil where there is no data directory.
local SIGNED_IN_TOKEN <const> = "github-user"
local SIGNED_IN_LOGIN <const> = "github-login"

local function github_saved(r: Run): AgentGithub.Saved?
  local path, _ = settings_path(r)
  if path == nil then return nil end
  return {
    read = function(): string?
      if Fs.status(path) == nil then return nil end
      local db, _ = Settings.open(path)
      if db == nil then return nil end
      local text, _ = Settings.kept(db, SIGNED_IN_TOKEN)
      local _, _ = db:close()
      return text
    end,
    write = function(text?: string): boolean, string
      local db, why = Settings.open(path)
      if db == nil then return false, why end
      local ok, put_why = Settings.keep(db, SIGNED_IN_TOKEN, text)
      local _, _ = db:close()
      if not ok then return false, put_why end
      return true, ""
    end,
  }
end

--- The signed-in GitHub user's token, for [`AgentGithub.from`]: nil where none is signed in.
local function github_user(r: Run, env: function(string): string?): AgentGithub.Source?
  local saved = github_saved(r)
  if saved == nil then return nil end
  return AgentGithub.user(saved, AgentGithub.client_id(env) or "", { timeout_ns = Clock.seconds(30) })
end

--- What `--modules` lets snippets load code from ([`Worker.Options`] `modules`): nil where it is not given, {} for
--- `none`.
local function modules_of(got: Flags.Parsed): {string}?, string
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
local function sandbox_home(r: Run): string?
  local dir, _ = Fs.cache_dir("agent", { environment = r.environment })
  if dir == nil then return nil end
  return dir .. "/home"
end

--- The MCP config read by default: `$XDG_CONFIG_HOME/cosmic/mcp.json`, else `$HOME/.config/cosmic/mcp.json`.
local function mcp_config(r: Run): string
  local base = r.io.env("XDG_CONFIG_HOME") or ""
  if base:sub(1, 1) ~= "/" then base = (r.io.env("HOME") or "") .. "/.config" end
  return base .. "/cosmic/mcp.json"
end

--- The MCP servers `got` names: those of `--mcp`'s file, else of the default config where it is there, else none;
--- or nil and why.
local function mcp_servers(r: Run, got: Flags.Parsed): {AgentMcp.Server}?, string
  local given = got.values["--mcp"]
  local path = given or mcp_config(r)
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
  local configs: mut {string} = { mcp_config(r) }
  if named ~= nil then configs[#configs + 1] = named end
  for _, config in ipairs(configs) do
    local absolute = if config:sub(1, 1) == "/" then config else cwd(r) .. "/" .. config end
    out[#out + 1] = Fs.dirname(absolute)
    local real, _ = Fs.absolute(absolute)
    if real ~= nil then out[#out + 1] = Fs.dirname(real) end
  end
  return out
end

--- The policy the options of `got` ask for in `here`: nil and "" for
--- --sandbox off, or nil and why.
local function policy_of(r: Run, got: Flags.Parsed, here: string): Sandbox.Policy?, string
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
  return Policy.of(here, { mode = got.values["--sandbox"] or "write", home = sandbox_home(r),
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
local function budget_of(text: string): Agent.Budget?, string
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
local function hold_session(r: Run, id: integer): integer?, string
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

--- A session and the descriptor of its lock ([`hold_session`]), or nil where none was held.
local type Opened = {session: Agent.Session, lock: integer?}

--- Where a run sends its conversation, and how it signs.
local record Backend
  provider: Provider
  --- The model, as the provider names it.
  model: string
  sign: Auth.Sign
  --- The API's root.
  base: string
end

--- The backend the model `name` names: opus, sonnet or haiku is the latest of each ([`Agent.MODELS`]), a name with a
--- slash is OpenRouter's (openai/gpt-5) as it is, and a Claude API name (claude-opus-5-5) is as it is. Nil and why
--- where the name is no model, or the credential it needs is unset.
local function backend_for(r: Run, name: string): Backend?, string
  local env = env_of(r)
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
local function namer_for(r: Run): Agent.Namer?
  local set = env_of(r)("COSMIC_AGENT_NAMER_MODEL")
  local wanted = if set ~= nil and set ~= "" then set else "haiku" end
  local chosen, _ = backend_for(r, wanted)
  if chosen == nil and wanted == "haiku" then
    local other, _ = backend_for(r, NAMER_MODEL)
    chosen = other
  end
  if chosen == nil then return nil end
  return { provider = chosen.provider, model = chosen.model, sign = chosen.sign, base_url = chosen.base }
end

--- The effort saved as the default (/effort --default), nil where none is or it is not one.
local function saved_effort(r: Run): string?
  local saved = env_of(r)("AGENT_EFFORT")
  if saved == nil then return nil end
  local ok, _ = Config.default("effort", saved)
  if not ok then return nil end
  return saved
end

--- The backend `got` names: --model, else `kept` (the model a session used last), else the default. A model named
--- maker/model goes to OpenRouter by itself; --provider (or COSMIC_AGENT_PROVIDER) says it where no model is named.
--- With only an OpenRouter key, a run that names no model goes to OpenRouter. Nil and why where it cannot be had.
local function backend(r: Run, got: Flags.Parsed, kept?: string): Backend?, string
  local asked = got.values["--model"]
  -- Flag, then the session's last model, then the saved default (/model --default); a bad saved one is ignored.
  local saved = env_of(r)("AGENT_MODEL")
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
    local own, _ = Auth.from(env_of(r), r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com")
    local other, _ = OpenRouter.sign(env_of(r))
    if other ~= nil and named ~= "anthropic" then
      name = Models.DEFAULT
    elseif named == "openrouter" or (named == nil and own == nil and other ~= nil) then
      name = Auth.OPENROUTER_MODEL
    end
  end
  return backend_for(r, name)
end

--- A run call's code as `cosmic fix` lays out a Teal file, its strings of several lines written as long strings
--- ([`build.fix.long_strings`]); nil where the formatter refuses it. The session lays out
--- each snippet with it before keeping, showing and running it ([`Agent.Options`] `layout`). The fix module is
--- required at the first call, so a turn with no run call never loads it.
local function laid_out(code: string): string?
  local laid = require("build.fix").format_snippet(code, "run.tl").text
  if laid == nil then return nil end
  return (laid:gsub("\n+$", ""))
end

--- The session the options of `got` name, kept in `db`, or nil and why.
--- Where `newest`, no session named is the newest in the directory; where `by_default`, the newest is gone on with
--- unless --new, and a fresh one starts where there is none, or another run holds it.
local function session(r: Run, got: Flags.Parsed, db: Sqlite.Handle, newest: boolean,
                       by_default: boolean): Opened?, string
  local budget: Agent.Budget? = nil
  local limits = got.values["--budget"]
  if limits ~= nil then
    local b, budget_why = budget_of(limits)
    if b == nil then return nil, budget_why end
    budget = b
  end
  local genv = env_of(r)
  local forge, forge_why = AgentGithub.from(genv, nil, nil, github_user(r, genv))
  if forge == nil then return nil, tostring(forge_why) end
  local github = if forge ~= false then forge else nil end
  local here = cwd(r)
  local fresh, fork = got.set["--new"] == true, got.set["--fork"] == true
  if fresh and (newest or fork or got.set["--continue"] == true or got.values["--session"] ~= nil) then
    return nil, "--new starts a session, so it takes no --continue, --session or --fork, and resume none"
  end
  local parent: integer? = nil
  local named = got.values["--parent"]
  if named ~= nil then
    if not fresh then return nil, "--parent names the parent of a new session: it takes --new" end
    local n, _ = Number.integer(named)
    if n == nil then return nil, "--parent takes a session's id" end
    parent = n
  end
  -- A new session's project: the one named, else the meta session's under --root, else the first.
  local project: integer? = nil
  local named_project = got.values["--project"]
  if named_project ~= nil then
    if not fresh then return nil, "--project names the project of a new session: it takes --new" end
    local found, find_why = Sessions.find_project(db, named_project)
    if found == nil then
      return nil, if find_why ~= "" then find_why else "no project " .. named_project end
    end
    project = found
  else
    local under = got.values["--root"]
    local n = if under ~= nil then Number.integer(under) else nil end
    if fresh and n ~= nil then
      local of, _ = Sessions.project(db, n)
      project = of
    end
  end
  -- Only the default goes past a session another run holds; a session asked for by name or flag is refused.
  local asked = got.values["--session"] ~= nil or got.set["--continue"] == true or newest or fork
  local id: integer? = nil
  local given = got.values["--session"]
  if given ~= nil then
    local n, _ = Number.integer(given)
    if n == nil then return nil, "--session takes a session's id" end
    id = n
  elseif got.set["--continue"] == true or newest or fork or (by_default and not fresh) then
    local latest, why = Sessions.latest(db, here)
    if latest == nil and why ~= "" then return nil, why end
    -- Going on is the default, so a directory with no session yet starts one.
    if latest == nil and asked then return nil, "no session in " .. here .. " to go on with" end
    id = latest
  end
  local lock: integer? = nil
  local passed: integer? = nil
  -- A fork holds the other session while it copies it, so it never copies a turn another run is in.
  if id ~= nil then
    local fd, hold_why = hold_session(r, id)
    if fd == nil and hold_why ~= "" then return nil, hold_why end
    if fd == nil and asked then
      return nil, "session " .. tostring(id) .. " is in use by another run"
    end
    if fd == nil then passed, id = id, nil end
    lock = fd
  end
  local function refused(why: string): (nil, string)
    local open_lock = lock
    if open_lock ~= nil then local _, _ = sys.close(open_lock) end
    return nil, why
  end
  local held: {Json.Value} = {}
  local kept_model: string? = nil
  local restarts, ended = 0, true
  local forked: integer? = nil
  if id ~= nil then
    local loaded, why = Sessions.load(db, id)
    if loaded == nil then return refused(why) end
    held, restarts, ended = loaded.messages, loaded.restarts, loaded.ended
    -- A session goes on with the model it used last, unless one is named.
    kept_model = loaded.model
    if fork then forked, id, restarts = id, nil, 0 end
  end
  local chosen, chosen_why = backend(r, got, kept_model)
  if chosen == nil then return refused(chosen_why) end
  local model, sign, base = chosen.model, chosen.sign, chosen.base
  -- The policy and the MCP servers before a new session's row, so a refused one leaves none.
  local policy, policy_why = policy_of(r, got, here)
  if policy == nil and policy_why ~= "" then return refused(policy_why) end
  local servers, servers_why = mcp_servers(r, got)
  if servers == nil then return refused(servers_why) end
  local commands = got.set["--commands"] == true
  local modules, modules_why = modules_of(got)
  if modules == nil and modules_why ~= "" then return refused(modules_why) end
  local now = Clock.now_ns() // Clock.seconds(1)
  if id == nil then
    -- A fork copies all the other session kept; this run goes on in the copy, and the other is left as it was.
    local started: integer? = nil
    local why = ""
    if forked ~= nil then
      started, why = Sessions.fork(db, forked, here, model, now)
    else
      started, why = Sessions.start(db, here, model, now, parent, project)
    end
    if started == nil then return refused(why) end
    id = started
    -- Done copying, so the other session is let go.
    if forked ~= nil and lock ~= nil then
      local _, _ = sys.close(lock)
      lock = nil
    end
    local fd, hold_why = hold_session(r, started)
    if fd == nil then
      return refused(if hold_why ~= "" then hold_why else "session " .. tostring(started) ..
          " is in use by another run" end)
    end
    lock = fd
    if forked ~= nil then
      r.io.err("cosmic: agent: session " .. tostring(started) .. ", forked from session " .. tostring(forked))
    elseif passed ~= nil then
      r.io.err("cosmic: agent: session " .. tostring(passed) .. " is in use by another run; started session " ..
          tostring(started))
    end
  elseif #held > 0 then
    local unfinished = if not ended then ", and first finishes the turn it left unfinished" else "" end
    r.io.err("cosmic: agent: going on with session " .. tostring(id) .. " (" .. String.counted(#held, "message") ..
        ", " .. model .. unfinished .. "); --new starts a fresh one")
  end
  local root_arg = got.values["--root"]
  local root_id: integer? = nil
  if root_arg ~= nil then
    root_id = Number.integer(root_arg)
  end
  -- A role's brief follows the system prompt, so the model knows the job it was started for.
  local role, role_brief = got.values["--role"], ""
  if role ~= nil then
    if role ~= Tutorial.NAME and role ~= Meta.NAME then
      return refused("--role: no role " .. role .. "; the roles: " .. Tutorial.NAME .. ", " .. Meta.NAME)
    end
    role_brief = "\n\n" .. (if role == Meta.NAME then Meta.BRIEF else Tutorial.BRIEF end)
    -- The meta session is found by its role ([`Sessions.meta`]), so its config keeps it.
    if role == Meta.NAME then
      local kept, kept_why = Sessions.config(db, id)
      if kept == nil then return refused(kept_why) end
      if kept.role ~= Meta.NAME then
        kept.role = Meta.NAME
        local ok, set_why = Sessions.set_config(db, id, kept)
        if not ok then return refused(set_why) end
      end
    end
  end
  -- The prompt names the meta session by its ref ("web/1").
  local root_ref: string? = nil
  if root_id ~= nil then
    local found, _ = Sessions.ref(db, root_id)
    root_ref = found
  end
  local s = Agent.new({ model = model, effort = got.values["--effort"] or saved_effort(r), sign = sign, base_url = base,
    provider = chosen.provider, namer = namer_for(r), cwd = here, send = r.io.send, system = Prompt.build(here, Prompt.contexts(here),
      { commands = commands, loads = modules, github = if github ~= nil then github.prefix else nil end,
        children = got.set["--children"] == true or root_arg ~= nil, root = root_id,
        root_ref = root_ref }) .. role_brief,
    sandbox = if policy == nil then nil else { policy } end, commands = commands, modules = modules,
    worker = if r.io.worker ~= nil then r.io.worker() else Worker.new() end, layout = laid_out,
    mcp = AgentMcp.new(servers, here), github = github, accounts = accounts_for(r), build = build(), messages = held, db = db, id = id, restarts = restarts, ended = ended, budget = budget })
  if budget ~= nil and budget.cost ~= nil and not chosen.provider.reports_cost and Agent.cost(model, {}) == nil then
    s:close()
    return refused("--budget cost: no price is known for " .. model .. ", so its cost cannot be counted")
  end
  local settled, settle_why = s:settle()
  if not settled then
    s:close()
    return refused(settle_why)
  end
  return { session = s, lock = lock }, ""
end

--- Runs `go` with a session from `got`: its exit status.
-- The cache keeps a request's prefix 5 minutes from when it was sent: a
-- warm request goes out at 4.5, while the user is idle for at most
-- `--keep-warm` minutes (60 unless given). Each costs 0.05x of the
-- conversation's input price, where a miss writes it all again at
-- 1.25x: an hour of them costs about half of one miss.
local WARM_EVERY <const> = Clock.seconds(270)
local WARM_FOR <const> = 60

--- How long `got` says to keep the cache warm while idle, in
--- nanoseconds (0 for not at all): nil and why for a value not a
--- whole number of minutes.
local function warm_for(got: Flags.Parsed): integer?, string
  local given = got.values["--keep-warm"]
  if given == nil then return Clock.minutes(WARM_FOR), "" end
  if not given:match("^%d+$") then
    return nil, "--keep-warm takes whole minutes, such as 60, or 0 for never: " .. given
  end
  return Clock.minutes(assert(math.tointeger(tonumber(given)))), ""
end

--- The next line `r` reads, `prompt` shown first, keeping `s`'s cache
--- warm while it waits, for at most `keep` nanoseconds: nil at the
--- input's end. Each warm request is told to `on`.
local function next_line(r: Run, s: Agent.Session, name: string, prompt: string, keep: integer,
                         on?: function(event: Agent.Event)): string?
  local waits = r.io.wait
  local sent = s.sent_ns
  if waits == nil or sent == nil or keep <= 0 then return r.io.read_line(prompt) end
  local clock = r.io.now or Clock.now_ns
  local idle = clock()
  -- When the next warm request is due, on `clock`: the last request was
  -- sent `Clock.now_ns() - sent` ago.
  local due = idle + WARM_EVERY - (Clock.now_ns() - sent)
  local shown = r.io.tty()
  if shown then local _, _ = bare.out(prompt) end
  while true do
    local now = clock()
    if now - idle >= keep then break end
    if due > now then
      if waits(math.min(due, idle + keep) - now) then break end
    else
      local before = s.on
      s.on = on
      local ok, why = s:warm()
      s.on = before
      if not ok then
        r.complain(name .. ": keeping the cache warm: " .. why)
        -- The complaint took the prompt's line.
        if shown then local _, _ = bare.out(prompt) end
        break
      end
      due = clock() + WARM_EVERY
    end
  end
  return r.io.read_line("")
end

local function with_session(r: Run, name: string, got: Flags.Parsed, go: function(s: Agent.Session): integer,
                            newest?: boolean): integer
  local db, why = store(r)
  if db == nil then
    r.complain(name .. ": " .. why)
    return bare.failed
  end
  -- ask and chat go on with the newest session here unless told not to.
  local opened, session_why = session(r, got, db, newest == true, name == "ask" or name == "chat")
  local code = bare.refused
  if opened == nil then
    r.complain(name .. ": " .. session_why)
  else
    code = go(opened.session)
    opened.session:close()
    local lock = opened.lock
    if lock ~= nil then local _, _ = sys.close(lock) end
  end
  local _, _ = db:close()
  return code
end

--- Prints `event` as a line of JSON.
local function emit(r: Run, event: Json.Value)
  local text, why = Json.encode(event)
  r.io.out(text or assert(Json.encode({ type = "error", error = tostring(why) })))
end

--- The end event, which leaves "error" out when the turn went well.
local function emit_end(r: Run, ok: boolean, trouble: string)
  if ok then
    emit(r, { type = "end", ok = true })
  else
    emit(r, { type = "end", ok = false, error = trouble })
  end
end

--- What a turn does: an agent's `prompt` or `resume`.
local type Go = function(Agent.Session): (boolean, string)

--- Runs `go` on `s` with `on` hearing its events, the signals held:
--- Ctrl-C stops the turn. `poll` reads what is typed meanwhile into
--- `steers`, and says whether the user stopped the turn. The agent's
--- `on`, `steering` and `stopping` are as they were after.
local function turn(r: Run, s: Agent.Session, on: function(event: Agent.Event), go: Go, poll?: function(): boolean,
                    steers?: mut {string}): boolean, string
  local held_signals = r.io.hold()
  local held: mut {string} = steers or {}
  local was_on, was_steering, was_stopping = s.on, s.steering, s.stopping
  s.on = on
  s.steering = function(): {string}
    if poll ~= nil then poll() end
    local out: mut {string} = {}
    for i, t in ipairs(held) do
      out[i] = t
    end
    for i = #held, 1, -1 do
      table.remove(held, i)
    end
    return out
  end
  s.stopping = function(): boolean
    local asked = poll ~= nil and poll()
    return asked or held_signals.caught() ~= 0
  end
  local ok, why = go(s)
  s.on, s.steering, s.stopping = was_on, was_steering, was_stopping
  local lost = s.on_failed
  if lost ~= nil then
    r.io.err("cosmic: agent: an event could not be shown: " .. lost)
    s.on_failed = nil
  end
  -- A signal but Ctrl-C ends the run as the hold ends: the worker and the MCP servers first.
  local caught = held_signals.caught()
  if caught ~= 0 and caught ~= 2 then s:close() end
  held_signals.release()
  if not ok then return false, why end
  return true, ""
end

--- The turn that resumes the unfinished one.
local function resuming(s: Agent.Session): boolean, string
  return s:resume()
end

local function prompting(text: string, images?: {Image.Picture}, audio?: {Audio.Clip}): Go
  return function(s: Agent.Session): boolean, string
    return s:prompt(text, images, audio)
  end
end

--- What the repeats of `flag` name, read as `open` reads a file and `parse` reads bytes from standard
--- input (`-`, once, and not where the prompt takes it, which `taken` says): the list, whether standard
--- input is taken now, and no code; or no list and the refusal's code.
local function load_inputs<T>(r: Run, got: Flags.Parsed, flag: string, wants: boolean, taken: boolean,
                              parse: function(string): T?, string, open: function(string): T?, string,
                              noun: string): {T}?, boolean, integer
  local found: mut {T} = {}
  for _, path in ipairs(got.all[flag] or {}) do
    local item: T? = nil
    local why = ""
    if path == "-" then
      -- Standard input is read once: the prompt, where it reads it, has it.
      if wants or taken then
        r.complain("ask: " .. flag .. " -: standard input is the prompt's or another file's; name a file")
        return nil, taken, bare.refused
      end
      if r.io.tty() then
        r.complain("ask: " .. flag .. " -: standard input is a terminal: pipe " .. noun .. " in, or name a file")
        return nil, taken, bare.refused
      end
      taken = true
      local bytes, bytes_why = r.io.read_all()
      if bytes == nil then
        r.complain("ask: " .. flag .. " -: " .. bytes_why)
        return nil, taken, bare.undone
      end
      item, why = parse(bytes)
      if item == nil then why = "standard input: " .. why end
    else
      item, why = open(path)
    end
    if item == nil then
      r.complain("ask: " .. flag .. " " .. why)
      return nil, taken, bare.refused
    end
    found[#found + 1] = item
  end
  return found, taken, 0
end

--- The pictures of a command's `images` (each `{media_type, data}`, the data base64), or nil and why.
local function pictures_of(given?: Json.Value): {Image.Picture}?, string
  if given == nil then return {}, "" end
  local list = Json.array_of(given)
  if list == nil then return nil, "images is a list" end
  local out: mut {Image.Picture} = {}
  for _, one in ipairs(list) do
    local item = Json.object_of(one)
    local data = if item ~= nil then Json.string_of(item["data"]) else nil end
    if data == nil or data == "" then
      return nil, "an image has base64 data"
    end
    if data:find("[^%w+/=]") ~= nil then return nil, "an image's data is base64" end
    local bytes = Codec.unbase64(data)
    if bytes == nil then return nil, "an image's data is base64" end
    local picture, why = Image.new(bytes)
    if picture == nil then return nil, why end
    out[#out + 1] = picture
  end
  local fits, fit_why = Image.check(out)
  if not fits then return nil, fit_why end
  return out, ""
end

local function ask(r: Run, got: Flags.Parsed): integer
  -- A word `-` stands for all of standard input, read once.
  local wants = #got.words == 0
  for _, word in ipairs(got.words) do
    if word == "-" then wants = true end
  end
  local input = ""
  if wants then
    -- A terminal would wait for an end of input it was never told to give.
    if r.io.tty() then
      r.complain("ask: standard input is a terminal: give the prompt as words, or pipe it in")
      return bare.refused
    end
    local read, read_why = r.io.read_all()
    if read == nil then
      r.complain("ask: " .. read_why)
      return bare.undone
    end
    input = read
    if input:match("^%s*$") then
      r.complain("ask: standard input is empty")
      return bare.refused
    end
  end
  local words: mut {string} = {}
  for _, word in ipairs(got.words) do
    words[#words + 1] = if word == "-" then input else word end
  end
  local text = if #got.words == 0 then input else table.concat(words, " ") end
  if text:match("^%s*$") then
    r.complain("ask: give a prompt, as words or on standard input; " .. Flags.usage(Verb, "cosmic agent", { "ask" }))
    return bare.refused
  end
  -- The images and clips are read before a session starts, so a bad file leaves none.
  local images, taken, refusal = load_inputs(r, got, "--image", wants, false, Image.new, Image.from_file, "an image")
  if images == nil then return refusal end
  local fits, fit_why = Image.check(images)
  if not fits then
    r.complain("ask: --image: " .. fit_why)
    return bare.refused
  end
  local clips, _, clips_refusal = load_inputs(r, got, "--audio", wants, taken, Audio.new, Audio.from_file, "a clip")
  if clips == nil then return clips_refusal end
  local sounds, sound_why = Audio.check(clips)
  if not sounds then
    r.complain("ask: --audio: " .. sound_why)
    return bare.refused
  end
  local json = got.set["--json"] == true
  local events = if json then Show.json(r.io.out) else Show.text(r.io.out, r.io.err) end
  return with_session(r, "ask", got, function(s: Agent.Session): integer
    if json then emit(r, { type = "session", id = s.id or 0 }) end
    -- Before the unfinished turn: that one is a paid request the audio's refusal should not follow.
    if #clips > 0 and not s.provider.takes_audio then
      r.complain("ask: --audio: the " .. s.provider.name .. " provider takes no audio: use --provider openrouter " ..
          "with a model that hears")
      return bare.refused
    end
    -- A turn the last run left unfinished is finished first.
    if s:unfinished() then
      local ok, trouble = turn(r, s, events, resuming)
      if json then emit_end(r, ok, trouble) end
      if not ok then
        r.complain("ask: the unfinished turn: " .. trouble)
        if s.stopped then return bare.failed end
      end
    end
    local ok, trouble = turn(r, s, events, prompting(text, images, clips))
    if json then emit_end(r, ok, trouble) end
    if not ok then
      -- A spent turn is over: resume finds nothing to finish, and a new prompt goes on.
      local next_step = if s.spent then
        "; go on with `cosmic agent ask --session " .. tostring(s.id or 0) .. " 'go on'` and a larger --budget" else
        "" end
      r.complain("ask: " .. trouble .. next_step)
      return bare.failed
    end
    return bare.ok
  end)
end

local function chat(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("chat: takes no words; type the prompts; " .. Flags.usage(Verb, "cosmic agent", { "chat" }))
    return bare.refused
  end
  local keep, keep_why = warm_for(got)
  if keep == nil then
    r.complain("chat: " .. keep_why)
    return bare.refused
  end
  local events = Show.text(r.io.out, r.io.err)
  return with_session(r, "chat", got, function(s: Agent.Session): integer
    local later: mut {string} = {}
    local steers: mut {string} = {}
    -- What a person types while the model works: /later waits for the turn to end.
    local function poll(): boolean
      if not r.io.tty() then return false end
      while true do
        local line = r.io.typed()
        if line == nil then return false end
        if line == "/exit" then
          later[#later + 1] = line
        elseif line:sub(1, 7) == "/later " then
          local rest = line:sub(8)
          later[#later + 1] = rest
        elseif not line:match("^%s*$") then
          steers[#steers + 1] = line
        end
      end
    end
    if s:unfinished() then
      local ok, trouble = turn(r, s, events, resuming, poll, steers)
      if not ok then r.complain("chat: the unfinished turn: " .. trouble) end
    end
    while true do
      local line = table.remove(steers, 1) or table.remove(later, 1) or next_line(r, s, "chat", "> ", keep)
      if line == nil or line == "/exit" then return bare.ok end
      if not line:match("^%s*$") then
        local ok, trouble = turn(r, s, events, prompting(line), poll, steers)
        if not ok then r.complain("chat: " .. trouble) end
      end
    end
  end)
end

local function resume(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("resume: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "resume" }))
    return bare.refused
  end
  return with_session(r, "resume", got, function(s: Agent.Session): integer
    if not s:unfinished() then
      r.complain("resume: session " .. tostring(s.id) .. " has no unfinished turn")
      return bare.ok
    end
    local ok, trouble = turn(r, s, Show.text(r.io.out, r.io.err), resuming)
    if not ok then
      r.complain("resume: " .. trouble)
      return bare.failed
    end
    return bare.ok
  end, true)
end

--- Points `s` at the model `name` names ([`backend_for`]) from its next request, at the API and with the credential
--- that model takes: true, or false and why, with `s` as it was.
local function switch(r: Run, s: Agent.Session, name: string): boolean, string
  local chosen, why = backend_for(r, name)
  if chosen == nil then return false, why end
  s.model, s.sign, s.base_url, s.provider = chosen.model, chosen.sign, chosen.base, chosen.provider
  s.effort = saved_effort(r) or Agent.effort(chosen.model)
  -- The last reply is the old API's: the next asks for no diagnosis against it.
  s.last_reply = ""
  return true, ""
end

--- Names session `s` where it is of a tree of sessions (serve's) and has no name yet: the session's namer ([`Agent.Namer`]) reads its
--- words ([`Agent.Session.title`]), and a `name` event tells the program that reads the events. Where the namer
--- fails, the session stays unnamed: it is no part of the turn.
local function name_session(r: Run, s: Agent.Session)
  local db, id = s.db, s.id
  if db == nil or id == nil or s.sessions == nil then return end
  local rows, _ = db:rows("SELECT name FROM sessions WHERE id = ?1", { { integer = id } })
  if rows == nil then return end
  local row = rows[1]
  if row == nil or not row:is_null(1) then return end
  -- The namer's answer where it is a short title; else the first prompt's first words; else none yet.
  local said, _ = s:title()
  local name: string? = nil
  if said ~= nil and Name.ok(said) then name = said:match("^%s*(.-)%s*$") end
  if name == nil then
    for _, m in ipairs(s.messages) do
      local message, _ = Json.to_object(m)
      local content = if message ~= nil and message["role"] == "user" then message["content"] else nil end
      if content is string then
        name = Name.from_prompt(content)
        break
      end
    end
  end
  if name == nil then return end
  local ok, _ = Sessions.rename(db, id, name)
  if ok then emit(r, { type = "name", id = id, name = name }) end
end

--- What serves session `s`'s session.start, session.send, session.rename and its config proposals under `rpc
--- --children` (the meta session: `root` nil) or `rpc --root <id>` (a sibling of it, whose meta session is `root`).
--- Sessions are siblings: a session it starts is made here, in sessions.db, the child of none, and the program that
--- reads the events (serve) runs it, told by a `spawn` event (`{"type":"spawn","id":9,"task":"..."}`); a prompt to
--- another session of the directory is a `tell` event (`{"type":"tell","id":9,"from":7,"text":"..."}`); a new name
--- is a `name` event (`{"type":"name","id":7,"name":"..."}`). Only the meta session proposes a config.
--- The session a call names: its ref (`"web/2"`) or its unique id; nil and why where it names none.
local function session_of(db: Sqlite.Handle, given?: Json.Value): integer?, string
  if given is number then
    local id = math.tointeger(given)
    if id == nil then return nil, "a session is named by its ref, web/2" end
    return id, ""
  end
  if given is string then return Sessions.find_ref(db, given) end
  return nil, "the call names no session (its ref, web/2)"
end

--- The ref of session `id` ("web/2"), or its id where it has none.
local function ref_of(db: Sqlite.Handle, id: integer): string
  local ref, _ = Sessions.ref(db, id)
  return ref or tostring(id)
end

local function children(r: Run, s: Agent.Session, root?: integer):
    function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  return function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local db, own = s.db, s.id
    if db == nil or own == nil then
      return nil, Failure.new(name .. ": this session is kept nowhere")
    end
    if name == "session.rename" then
      local given = args["name"]
      if not (given is string) then
        return nil, Failure.new("session.rename: the call has no name")
      end
      local ok, why = Sessions.rename(db, own, given)
      if not ok then return nil, Failure.new("session.rename: " .. why) end
      emit(r, { type = "name", id = own, name = (given:gsub("%s+", " "):match("^%s*(.-)%s*$") or "") })
      return true
    end
    if name == "serve.restart" then
      -- Any session of serve's may ask; the person decides, and serve restarts once its turns end.
      local reason, tool = args["reason"], args["tool"]
      local asked = if reason is string then reason else "" end
      -- A tool to restart on (the checkout's own, built): an absolute path to a file that is there now.
      local onto = ""
      if tool is string and tool ~= "" then
        if tool:sub(1, 1) ~= "/" then
          return nil, Failure.new("serve.restart: the tool is an absolute path")
        end
        local st, _ = Fs.status(tool)
        if st == nil or not st.exists then
          return nil, Failure.new("serve.restart: no tool at " .. tool)
        end
        onto = tool
      end
      local made, made_why = Sessions.propose(db, own, "restart", nil, onto, "{}", asked, Clock.now_ns() // Clock.seconds(1))
      if made == nil then return nil, Failure.new("serve.restart: " .. made_why) end
      emit(r, { type = "propose", id = made, kind = "restart", target = 0, task = onto, reason = asked,
        lines = Json.array({}), wider = Json.array({}) })
      return { id = made, status = "pending" }
    end
    if name == "project.propose" or name == "project.send" then
      -- A meta session's: the person makes a project, and one project's meta session tells another's.
      if root ~= nil then
        return nil, Failure.new(name .. ": only a meta session (" .. ref_of(db, root) .. ") asks for a project or tells one")
      end
      if name == "project.propose" then
        local given, reason = args["name"], args["reason"]
        if not (given is string) or given:match("^%s*$") ~= nil then
          return nil, Failure.new("project.propose: the call has no name")
        end
        local trimmed = given:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
        local same, _ = Sessions.find_project(db, trimmed)
        if same ~= nil then
          return nil, Failure.new("project.propose: there is a project " .. trimmed .. " already (" .. tostring(same) .. ")")
        end
        local asked = if reason is string then reason else "" end
        local made, made_why = Sessions.propose(db, own, "project", nil, trimmed, "{}", asked, Clock.now_ns() // Clock.seconds(1))
        if made == nil then return nil, Failure.new("project.propose: " .. made_why) end
        emit(r, { type = "propose", id = made, kind = "project", target = 0, task = trimmed, reason = asked,
          lines = Json.array({}), wider = Json.array({}) })
        return { id = made, status = "pending" }
      end
      local given, text = args["id"], args["text"]
      local p = if given is number then math.tointeger(given) else nil end
      if given is string then
        local found, _ = Sessions.find_project(db, given)
        p = found
      end
      if p == nil then
        return nil, Failure.new("project.send: the call names no project (its key or id)")
      end
      if not (text is string) or text:match("^%s*$") ~= nil then
        return nil, Failure.new("project.send: the call has no text")
      end
      local ours, _ = Sessions.project(db, own)
      if p == ours then
        return nil, Failure.new("project.send: that is this project: Host.session_send tells its sessions")
      end
      local meta, meta_why = Sessions.meta(db, s.cwd, p)
      if meta == nil then
        return nil, Failure.new("project.send: " .. (if meta_why ~= "" then meta_why else "project " .. tostring(p) .. " has no meta session" end))
      end
      emit(r, { type = "tell", id = meta, from = own, from_ref = ref_of(db, own), text = text })
      return { id = meta }
    end
    if name == "session.configure" or name == "session.propose" then
      -- Only the meta session asks: another tells it what it needs, and it asks the person.
      if root ~= nil then
        return nil, Failure.new(name .. ": only the meta session (" .. ref_of(db, root) .. ") asks for a config")
      end
      local reason = args["reason"]
      local asked = if reason is string then reason else "" end
      local object = Json.object_of(args["config"])
      local encoded, encode_why = Json.encode(object or {})
      if encoded == nil then return nil, Failure.new(name .. ": " .. tostring(encode_why)) end
      local diff, diff_why = Config.decode(encoded)
      if diff == nil then return nil, Failure.new(name .. ": " .. diff_why) end
      local text, text_why = Config.encode(diff)
      if text == nil then return nil, Failure.new(name .. ": " .. text_why) end
      local now = Clock.now_ns() // Clock.seconds(1)
      local target: integer? = nil
      local task = ""
      local was: Config.Settings = {}
      if name == "session.configure" then
        local named, named_why = session_of(db, args["id"])
        if named == nil then return nil, Failure.new("session.configure: " .. named_why) end
        target = named
        if target == own then return nil, Failure.new("session.configure: that is this session") end
        local theirs, _ = Sessions.project(db, target)
        local ours, _ = Sessions.project(db, own)
        if theirs ~= nil and theirs ~= ours then
          return nil, Failure.new("session.configure: " .. ref_of(db, named) .. " is in another project")
        end
        local kept, kept_why = Sessions.config(db, target)
        if kept == nil then return nil, Failure.new("session.configure: " .. kept_why) end
        was = kept
      else
        local given = args["task"]
        if not (given is string) or given:match("^%s*$") ~= nil then
          return nil, Failure.new("session.propose: the call has no task")
        end
        task = given
      end
      local made, made_why = Sessions.propose(db, own, if target ~= nil then "change" else "new" end, target, task, text, asked, now)
      if made == nil then return nil, Failure.new(name .. ": " .. made_why) end
      local lines: mut {Json.Value} = {}
      for _, line in ipairs(Config.describe(was, diff)) do
        lines[#lines + 1] = line
      end
      local wider: mut {Json.Value} = {}
      for _, line in ipairs(Config.widens(was, Config.merge(was, diff))) do
        wider[#wider + 1] = line
      end
      emit(r, { type = "propose", id = made, kind = if target ~= nil then "change" else "new" end, target = target or 0, task = task,
        reason = asked, lines = Json.array(lines), wider = Json.array(wider) })
      return { id = made, status = "pending" }
    end
    if name == "session.start" then
      local task = args["task"]
      if not (task is string) or task:match("^%s*$") ~= nil then
        return nil, Failure.new("session.start: the call has no task")
      end
      -- A sibling, in this session's project: no session is another's child.
      local own_project, _ = Sessions.project(db, own)
      local id, why = Sessions.start(db, s.cwd, s.model, Clock.now_ns() // Clock.seconds(1), nil, own_project)
      if id == nil then return nil, Failure.new("session.start: " .. why) end
      emit(r, { type = "spawn", id = id, task = task })
      return { id = id, ref = ref_of(db, id) }
    end
    local text = args["text"]
    local id, id_why = session_of(db, args["id"])
    if id == nil then return nil, Failure.new("session.send: " .. id_why) end
    if not (text is string) or text:match("^%s*$") ~= nil then
      return nil, Failure.new("session.send: the call has no text")
    end
    if id == own then return nil, Failure.new("session.send: that is this session") end
    -- A project's sessions talk among themselves alone.
    local rows, why = db:rows([[SELECT 1 FROM sessions WHERE id = ?1 AND cwd = ?2
      AND project = (SELECT project FROM sessions WHERE id = ?3)]], { { integer = id }, { text = s.cwd }, { integer = own } })
    if rows == nil then return nil, Failure.new("session.send: " .. tostring(why)) end
    if rows[1] == nil then
      return nil, Failure.new("session.send: no session " .. ref_of(db, id) .. " in this project")
    end
    emit(r, { type = "tell", id = id, from = own, from_ref = ref_of(db, own), text = text })
    return true
  end
end

local function rpc(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("rpc: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "rpc" }))
    return bare.refused
  end
  local keep, keep_why = warm_for(got)
  if keep == nil then
    r.complain("rpc: " .. keep_why)
    return bare.refused
  end
  local events = Show.json(r.io.out)
  return with_session(r, "rpc", got, function(s: Agent.Session): integer
    local queue: mut {{string: Json.Value}} = {}
    local steers: mut {string} = {}
    local stopping = false
    local function command(line: string): {string: Json.Value}?
      if line:match("^%s*$") then return nil end
      local c, bad = Json.decode_object(line)
      if c == nil then
        emit(r, { type = "error", error = "not a JSON object: " .. tostring(bad) })
      end
      return c
    end
    -- Commands that come while a turn runs: steer and abort act on it, the rest wait.
    local function poll(): boolean
      while true do
        local line = r.io.typed()
        if line == nil then return stopping end
        local c = command(line)
        local text = c and c["text"]
        if c ~= nil and c["type"] == "steer" and text is string and c["images"] == nil then
          steers[#steers + 1] = text
        elseif c ~= nil and c["type"] == "abort" then
          stopping = true
        elseif c ~= nil then
          queue[#queue + 1] = c
        end
      end
    end
    local tree_root = got.values["--root"]
    if tree_root ~= nil then
      local n, _ = Number.integer(tree_root)
      if n == nil then
        r.complain("rpc: --root takes a session's id")
        return bare.refused
      end
      s.sessions = children(r, s, n)
    elseif got.set["--children"] == true then
      s.sessions = children(r, s)
    end
    emit(r, { type = "session", id = s.id or 0, unfinished = s:unfinished(), model = s.model })
    -- A session of a tree is named once, after the first turn of this run that ends well, where it has no name.
    local named = false
    while true do
      local c = table.remove(queue, 1)
      if c == nil then
        local line = next_line(r, s, "rpc", "", keep, events)
        if line == nil then return bare.ok end
        c = command(line)
      end
      if c ~= nil then
        local kind, text = c["type"], c["text"]
        local go: Go? = nil
        local pictures, bad_images = pictures_of(c["images"])
        local said = if text is string then text else "" end
        if pictures == nil then
          emit(r, { type = "error", error = bad_images })
          kind = "refused"
        elseif (kind == "prompt" or kind == "steer" or kind == "follow_up") and
            (not said:match("^%s*$") or #pictures > 0) then
          -- Cosmic's prompt wants words: a prompt of pictures alone says so.
          go = prompting(if said:match("^%s*$") then "(image)" else said end, pictures)
        elseif kind == "resume" then
          go = resuming
        end
        if kind == "model" and text is string then
          -- Between turns: the next one goes to the model named.
          local ok, why = switch(r, s, text)
          if ok then
            emit(r, { type = "model", model = s.model })
          else
            emit(r, { type = "error", error = why })
          end
        elseif kind == "effort" and text is string then
          -- Between turns: how hard the next one thinks.
          local wanted = text:match("^%s*(%a+)%s*$") or ""
          local known: {string: boolean} = { low = true, medium = true, high = true, xhigh = true, max = true }
          if known[wanted] == true then
            s.effort = wanted
            emit(r, { type = "effort", effort = s.effort })
          else
            emit(r, { type = "error", error = "not an effort: low, medium, high, xhigh or max" })
          end
        elseif kind == "clear" then
          -- Between turns: the context starts again empty; what it held goes to a new archived session.
          local db, id = s.db, s.id
          if db == nil or id == nil then
            emit(r, { type = "error", error = "clear: this session is kept nowhere" })
          else
            local into, why = Sessions.clear(db, id, Clock.now_ns() // Clock.seconds(1))
            if into == nil then
              emit(r, { type = "error", error = "clear: " .. why })
            else
              while #s.messages > 0 do table.remove(s.messages) end
              s.restarts, s.ended, s.last_reply, s.sent_ns = 0, true, nil, nil
              emit(r, { type = "cleared", id = id, into = into })
            end
          end
        elseif kind == "refused" then
          -- Its images were refused above.
        elseif go == nil then
          emit(r, { type = "error", error = "not a command: prompt, steer, follow_up, model, effort (each with text), " ..
              "abort, resume or clear" })
        else
          stopping = false
          local ok, trouble = turn(r, s, events, go, poll, steers)
          emit_end(r, ok, trouble)
          if ok and not named then
            named = true
            name_session(r, s)
          end
          -- A steer that came too late for the turn is the next prompt.
          for i, t in ipairs(steers) do
            table.insert(queue, i, { type = "prompt", text = t })
          end
          for i = #steers, 1, -1 do
            table.remove(steers, i)
          end
        end
      end
    end
  end)
end

local function sessions(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("sessions: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "sessions" }))
    return bare.refused
  end
  local db, why = store(r)
  if db == nil then
    r.complain("sessions: " .. why)
    return bare.failed
  end
  local list, list_why = Sessions.list(db, cwd(r), 20)
  local _, _ = db:close()
  if list == nil then
    r.complain("sessions: " .. list_why)
    return bare.failed
  end
  if #list == 0 then
    r.io.err("sessions: none in " .. cwd(r))
    return bare.ok
  end
  r.io.out(string.format("%4s  %-19s  %-17s  %4s  %7s  %7s  %s", "id", "started", "model", "msgs", "context", "cost",
    "first prompt"))
  for _, e in ipairs(list) do
    r.io.out(string.format("%4d  %-19s  %-17s  %4d  %7s  %7s  %s", e.id, e.started, e.model, e.messages,
      tokens(e.context), string.format("$%.3f", e.cost),
      Show.brief(if e.name ~= nil then "[" .. e.name .. "] " .. e.first else e.first end)))
  end
  return bare.ok
end

--- `cosmic agent show`: a kept session as Markdown, the newest in this directory or the one `--session` names.
local function show(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("show: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "show" }))
    return bare.refused
  end
  local id: integer? = nil
  local given = got.values["--session"]
  if given ~= nil then
    local n, _ = Number.integer(given)
    if n == nil then
      r.complain("show: --session takes a session's id")
      return bare.refused
    end
    id = n
  end
  local db, why = store(r)
  if db == nil then
    r.complain("show: " .. why)
    return bare.failed
  end
  if id == nil then
    local latest, latest_why = Sessions.latest(db, cwd(r))
    if latest == nil then
      local _, _ = db:close()
      r.complain("show: " .. (if latest_why == "" then "no session in " .. cwd(r) else latest_why end))
      return bare.failed
    end
    id = latest
  end
  local history, read_why = Sessions.read(db, id)
  local _, _ = db:close()
  if history == nil then
    r.complain("show: " .. read_why)
    return bare.failed
  end
  r.io.out((Show.session(history, { most_lines = if got.set["--full"] == true then nil else 40 end }):gsub("\n$", "")))
  return bare.ok
end

local function prompt(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("prompt: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "prompt" }))
    return bare.refused
  end
  local here = cwd(r)
  local loads, loads_why = modules_of(got)
  if loads == nil and loads_why ~= "" then
    r.complain("prompt: " .. loads_why)
    return bare.refused
  end
  -- The system prompt, then the working directory that follows it.
  r.io.out(Prompt.build(here, Prompt.contexts(here), { commands = got.set["--commands"] == true,
    loads = loads }) .. "\n\n" ..
      Prompt.where(here))
  return bare.ok
end

--- Removes the commands' kept home, made writable first where a tool
--- left it read-only (go's module cache).
local function clear_home(r: Run): integer
  local home = sandbox_home(r)
  if home == nil then return bare.ok end
  local there, _ = Fs.status(home)
  if there == nil or not there.exists then return bare.ok end
  local chmod, _ = Proc.find("chmod")
  local _, _ = Child.run({ chmod or "/bin/chmod", "-R", "u+w", home }, { stdout = "null", stderr = "null",
    timeout_ns = Clock.seconds(60) })
  local removed, why = Fs.remove_tree(home)
  if not removed then
    r.complain("policy: " .. home .. ": " .. tostring(why))
    return bare.failed
  end
  r.io.out("removed " .. home)
  return bare.ok
end

local function policy(r: Run, got: Flags.Parsed): integer
  if got.words[1] == "clear-home" and #got.words == 1 then return clear_home(r) end
  if #got.words > 0 then
    r.complain("policy: takes no words but clear-home; " .. Flags.usage(Verb, "cosmic agent", { "policy" }))
    return bare.refused
  end
  local p, why = policy_of(r, got, cwd(r))
  if p == nil then
    if why ~= "" then
      r.complain("policy: " .. why)
      return bare.refused
    end
    r.io.out("--sandbox off: no sandbox; the tools have your user's rights")
    return bare.ok
  end
  local merged, merged_why = Sandbox.union(p)
  if merged == nil then
    r.complain("policy: " .. tostring(merged_why))
    return bare.failed
  end
  -- The grants below hold Host.bash; without --commands the worker runs no program, however much x they give.
  if got.set["--commands"] == true then
    r.io.out("programs: Host.bash runs those the grants below let it run (x)")
  elseif not Sandbox.on_macos() then
    r.io.out("programs: none run without --commands: the sandbox lets no file but cosmic's own run, " ..
        "whatever x the grants below give")
  else
    r.io.out("programs: none run by Host.bash without --commands, but on macOS a snippet may still run those the " ..
        "grants below let it run (x)")
  end
  for _, line in ipairs(Policy.describe(merged, sandbox_home(r))) do
    r.io.out(line)
  end
  return bare.ok
end

--- `cosmic agent worker`: the process the `run` tool sends its snippets to ([`build.agent_worker`]), required here
--- alone, since it brings the checker.
local function worker(r: Run, got: Flags.Parsed): integer
  local modules, why = modules_of(got)
  if modules == nil and why ~= "" then
    r.complain("worker: " .. why)
    return bare.refused
  end
  return require("build.agent_worker").main(modules)
end

--- The subcommands that run a session, which run held ([`held`]).
local SESSIONS <const>: {string: boolean} = { ask = true, chat = true, resume = true, rpc = true }

--- How often a held run looks for its child's end and a signal to pass on.
local HELD_POLL_NS <const> = 20 * 1000000

--- `url`'s host and port as a connect target, or nil where it names neither.
local function target_of(url: string): string?
  local parts, _ = Url.parse(url)
  if parts == nil or parts.host == "" then return nil end
  local port = parts.port or (if parts.scheme == "http" then 80 else 443 end)
  local host = if parts.host:find(":", 1, true) then "[" .. parts.host .. "]" else parts.host end
  return host .. ":" .. tostring(port)
end

--- The variables the relay of a `connect` sets for its program, which
--- the session reaches the network by.
local RELAY_SETS <const>: {string: boolean} = {
  ALL_PROXY = true, HTTPS_PROXY = true, HTTP_PROXY = true, NODE_USE_ENV_PROXY = true, NO_PROXY = true,
  all_proxy = true, http_proxy = true, https_proxy = true, no_proxy = true,
}

--- What holds a session: its policy, or why there is none and whether
--- the session then runs unheld rather than refused.
local record Holding
  policy?: Sandbox.Policy
  why: string
  unheld: boolean
end

--- The session's own policy ([`Policy.session`]) for `got` in `here`. It
--- runs unheld under --sandbox off, with an MCP server whose config runs
--- it unsandboxed, and where the run itself refuses its options (which it
--- then says why); it is refused where a part of the policy cannot be had.
local function session_policy(r: Run, got: Flags.Parsed, here: string): Holding
  local tools, _ = policy_of(r, got, here)
  if tools == nil then return { why = "", unheld = true } end
  local servers, _ = mcp_servers(r, got)
  if servers == nil then return { why = "", unheld = true } end
  local connect: mut {string} = {}
  local api = target_of(r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com")
  if api ~= nil then connect[#connect + 1] = api end
  -- A session may be pointed at an OpenRouter model between turns ([`switch`]).
  local via = target_of(OpenRouter.base_url(env_of(r)))
  if via ~= nil then connect[#connect + 1] = via end
  local genv = env_of(r)
  for _, target in ipairs(AgentGithub.reaches(genv, github_user(r, genv) ~= nil)) do
    connect[#connect + 1] = target
  end
  local held_servers: mut {Sandbox.Policy} = {}
  for _, server in ipairs(servers) do
    local url, server_policy = server.url, server.policy
    if url ~= nil then
      local reached = target_of(url)
      if reached ~= nil then connect[#connect + 1] = reached end
    elseif server_policy ~= nil then
      held_servers[#held_servers + 1] = server_policy
    else
      return { why = "the MCP server " .. server.name .. " runs unsandboxed, with the agent's rights", unheld = true }
    end
  end
  local keeps: mut {string} = {}
  local data, data_why = Fs.data_dir("cosmic", { environment = r.environment })
  if data == nil then
    return { why = "no data directory: " .. tostring(data_why), unheld = false }
  end
  local cache, cache_why = Fs.cache_dir("agent", { environment = r.environment })
  if cache == nil then
    return { why = "no cache directory: " .. tostring(cache_why), unheld = false }
  end
  for _, dir in ipairs({ data .. "/agent", cache }) do
    local made, made_why = Fs.mkdirs(dir, 0x1c0)
    if not made then return { why = dir .. ": " .. tostring(made_why), unheld = false } end
    keeps[#keeps + 1] = dir
  end
  -- Each file by its real path, which the root binds; the identity
  -- token's by its directory, where a token renamed over the old one (a
  -- projected one is a link into a directory swapped whole) is still read
  -- anew at each exchange.
  local named: mut {string} = { got.values["--mcp"] or mcp_config(r), r.io.env("SSL_CERT_FILE") or "",
    r.io.env("GITHUB_APP_KEY_FILE") or "" }
  for _, context in ipairs(Prompt.contexts(here)) do
    named[#named + 1] = context.path
  end
  local token = r.io.env("ANTHROPIC_IDENTITY_TOKEN_FILE") or ""
  if token ~= "" then
    named[#named + 1] = Fs.dirname(if token:sub(1, 1) == "/" then token else here .. "/" .. token end)
  end
  local reads: mut {string} = {}
  for _, file in ipairs(named) do
    if file ~= "" then
      local real, _ = Fs.absolute(if file:sub(1, 1) == "/" then file else here .. "/" .. file end)
      if real ~= nil then
        local status, _ = Fs.status(real)
        if status ~= nil and status.exists then reads[#reads + 1] = real end
      end
    end
  end
  local env: mut {string} = {}
  for name, _ in pairs(Env.all()) do
    if RELAY_SETS[name] ~= true and name ~= "COSMIC_AGENT_HELD" then env[#env + 1] = name end
  end
  table.sort(env)
  local held_to, why = Policy.session(tools, { keeps = keeps, reads = reads, connect = connect, env = env,
    servers = held_servers })
  return { policy = held_to, why = why, unheld = false }
end

--- Whether this process's descriptor `fd` may be handed as it is to a
--- child that promises nest: not a regular file opened for less than
--- reading and writing, which the child could open again for more
--- through /proc/self/fd ([`Child.start`] refuses one).
local function handable(fd: integer): boolean
  local st, _ = sys.fstat(fd)
  if st == nil or st.kind ~= "file" then return true end
  local info, _ = Fs.read("/proc/self/fdinfo/" .. tostring(fd))
  local flags = if info ~= nil then info:match("flags:%s*(%d+)") else nil end
  local mode = if flags ~= nil then (math.tointeger(tonumber(flags, 8)) or 0) & 3 else 0 end
  return mode == 2
end

--- The chunk a pump runs: it copies its standard input to its standard
--- output, to the end of the input or until the output is gone.
local PUMP <const> = 'local Stream = require("cosmic.stream") ' ..
  'local _, _ = Stream.copy(Stream.from_fd(0), Stream.to_fd(1))'

--- A FIFO at `path`, made and opened at both ends, each blocking: its
--- reader and its writer, or nil and why.
local function fifo(path: string): {integer}?, string
  local made, make_why = sys.mkfifo(path, 0x180)
  if not made then return nil, path .. ": " .. tostring(make_why) end
  -- The writer opens at once only where a reader is open, and the reader
  -- does without blocking only where it is told not to: the first reader
  -- holds the FIFO open while the two blocking ends are opened.
  local first, first_why = sys.open(path, sys.O_RDONLY | sys.O_NONBLOCK, 0)
  if first == nil then return nil, path .. ": " .. tostring(first_why) end
  local writer, writer_why = sys.open(path, sys.O_WRONLY, 0)
  local reader, reader_why: integer?, string = nil, ""
  if writer ~= nil then reader, reader_why = sys.open(path, sys.O_RDONLY, 0) end
  local _, _ = sys.close(first)
  if writer == nil then return nil, path .. ": " .. tostring(writer_why) end
  if reader == nil then
    local _, _ = sys.close(writer)
    return nil, path .. ": " .. tostring(reader_why)
  end
  return { reader, writer }, ""
end

--- The plumbing of a held run: what its child is given for each of its
--- standard streams, the pumps that copy between a FIFO and a stream that
--- a child that nests may not hold, and the ends this process keeps until
--- the child has ended.
local record Plumbing
  streams: mut {integer: integer}
  pumps: mut {Child.Handle}
  kept: mut {integer}
end

--- Ends `plumbing`'s pumps' input, so they finish, and waits for them.
local function unplumb(plumbing: Plumbing)
  for _, fd in ipairs(plumbing.kept) do
    local _, _ = sys.close(fd)
  end
  for _, pump in ipairs(plumbing.pumps) do
    local _, _ = pump:wait()
  end
end

--- The plumbing of a held run of `program`: each standard stream that
--- is a file open for reading or writing alone ([`handable`]) goes
--- through a FIFO in `dir`, a pump of this program copying it; the rest,
--- terminals among them, are the child's as they are. Nil and why where
--- a pump cannot start.
local function plumbed(program: string, dir: string): Plumbing?, string
  local plumbing: Plumbing = { streams = {}, pumps = {}, kept = {} }
  for number = 0, 2 do
    if not handable(number) then
      local ends, why = fifo(dir .. "/" .. tostring(number))
      if ends == nil then
        unplumb(plumbing)
        return nil, why
      end
      local reader, writer = assert(ends[1]), assert(ends[2])
      local inward = number == 0
      local pump, pump_why = Child.start({ program, "-e", PUMP }, { timeout_ns = Child.FOREVER,
        stdin = if inward then 0 else reader end, stdout = if inward then writer else number end })
      -- The pump holds its end now: this process keeps the child's own
      -- until the child has it, and closes the pump's, so the pump of
      -- standard input ends the FIFO when it is done, and the child's
      -- writes fail once the pump of an output is gone.
      local _, _ = sys.close(if inward then writer else reader end)
      local child_end = if inward then reader else writer end
      plumbing.kept[#plumbing.kept + 1] = child_end
      if pump == nil then
        unplumb(plumbing)
        return nil, "a pump of standard stream " .. tostring(number) .. ": " .. tostring(pump_why)
      end
      plumbing.pumps[#plumbing.pumps + 1] = pump
      plumbing.streams[number] = child_end
    end
  end
  return plumbing, ""
end

--- Runs `argv`, a session's command line, again in a child held to the
--- session's own policy: its exit code, or nil where the session runs
--- here (held already, or on macOS, which has no nest). A terminal among
--- the standard streams is relayed through a pty of the child's own
--- ([`build.term_relay`]), which passes SIGINT and SIGTERM on; else this
--- passes them on itself. Where the session cannot be held it runs
--- unheld for --sandbox off and an MCP server that runs unsandboxed
--- (saying why for the server), and is refused otherwise.
local function held(r: Run, got: Flags.Parsed, argv: {string}): integer?
  if r.io.env("COSMIC_AGENT_HELD") == "1" or Sandbox.on_macos() then return nil end
  local here = cwd(r)
  local holding = session_policy(r, got, here)
  local held_to = holding.policy
  if held_to == nil then
    if holding.unheld then
      if holding.why ~= "" then r.complain("the session runs unheld: " .. holding.why) end
      return nil
    end
    r.complain("the session's sandbox: " .. holding.why)
    return bare.refused
  end
  local program, missing = Proc.executable()
  if program == nil then
    r.complain("the session's sandbox: this program: " .. tostring(missing))
    return bare.refused
  end
  local dir, dir_why = Fs.mkdtemp("agent-held-")
  if dir == nil then
    r.complain("the session's sandbox: " .. tostring(dir_why))
    return bare.refused
  end
  local plumbing, plumb_why = plumbed(program, dir)
  local _, _ = Fs.remove_tree(dir)
  if plumbing == nil then
    r.complain("the session's sandbox: " .. plumb_why)
    return bare.refused
  end
  local command: {string} = { program, table.unpack(argv) }
  local options: Child.Options = { policy = held_to, cwd = here, timeout_ns = Child.FOREVER,
    stdin = plumbing.streams[0], stdout = plumbing.streams[1], stderr = plumbing.streams[2] }
  local code = 1
  if sys.isatty(0) or sys.isatty(1) or sys.isatty(2) then
    local result, trouble = TermRelay.run(command, options)
    unplumb(plumbing)
    if result == nil then
      r.complain("the session's sandbox: " .. trouble)
      return bare.refused
    end
    return result.code or (128 + (result.signal or 0))
  end
  local guard, _ = Signal.guard()
  local handle, trouble = Child.start(command, options)
  if handle == nil then
    if guard ~= nil then local _, _ = guard:close() end
    unplumb(plumbing)
    r.complain("the session's sandbox: " .. tostring(trouble))
    return bare.refused
  end
  while true do
    local state, wait_trouble = handle:try_wait()
    if state == nil then
      r.complain("the session: " .. tostring(wait_trouble))
      local _, _ = handle:close()
      break
    end
    local result = state.result
    if state.finished and result ~= nil then
      code = result.code or (128 + (result.signal or 0))
      break
    end
    local taken = if guard ~= nil then guard:take() else 0 end
    if taken ~= 0 then local _, _ = handle:stop(taken) end
    local _, _ = sys.nanosleep(HELD_POLL_NS)
  end
  if guard ~= nil then local _, _ = guard:release() end
  unplumb(plumbing)
  return code
end

--- `serve`: the page of one rpc session ([`build.agent_serve`]). The session is
--- the `rpc` of this command line without `--port`, run as a child, so it is held
--- to the sandbox the line names, as any rpc is.
--- The options of `serve` alone, which its rpc child is not given.
local SERVE_ONLY <const>: {string: boolean} = { ["--port"] = true, ["--origin"] = true, ["--socket"] = true, ["--login"] = true, ["--open"] = true, ["--bind"] = true, ["--assets"] = true, ["--restart-file"] = true, ["--releases"] = true,
  ["--manager"] = true }

--- What the root of `serve --manager` is held to, whatever flags it was given: a sandbox that reads alone, no
--- network, no programs, no code of its own to load, no more paths or targets than the working directory.
local MANAGER: Config.Settings = { sandbox = "read", network = false, commands = false, modules = "none", connect = {}, grants = {} }

local function serve(r: Run, got: Flags.Parsed, argv: {string}): integer
  if #got.words > 0 then
    r.complain("serve: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "serve" }))
    return bare.refused
  end
  local port = got.integers["--port"] or 8765
  local origin: string? = nil
  local given = got.values["--origin"]
  if given ~= nil then
    local normal, why = Serve.origin(given)
    if normal == nil then
      r.complain("serve: --origin: " .. why)
      return bare.refused
    end
    origin = normal
  end
  local socket, login = got.values["--socket"], got.values["--login"]
  if login ~= nil and (socket == nil or origin == nil) then
    -- Over a port, any local process could send the header that names the login.
    r.complain("serve: --login takes --socket and --origin: only a socket that the proxy alone reaches makes its header true")
    return bare.refused
  end
  if got.values["--bind"] ~= nil and socket ~= nil then
    r.complain("serve: --bind is for the port, and --socket takes its place")
    return bare.refused
  end
  local program, missing = Proc.executable()
  if program == nil then
    r.complain("serve: this program: " .. tostring(missing))
    return bare.refused
  end
  local command: mut {string} = { program, "agent", "rpc" }
  local i = 3
  while i <= #argv do
    local word = argv[i] or ""
    i = i + 1
    local name = word:match("^(%-%-[%w-]+)=") or word
    if name == word and SERVE_ONLY[word] == true then
      if word ~= "--open" and word ~= "--manager" then i = i + 1 end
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
  -- The first session is the directory's meta session ([`build.agent_meta`]): the one its role marks, else the
  -- newest (the root of a serve before sessions were siblings), else a new one, which its role marks.
  local here_db, here_why = store(r)
  if here_db == nil then
    r.complain("serve: " .. here_why)
    return bare.refused
  end
  local meta, meta_why = Sessions.meta(here_db, cwd(r))
  if meta == nil and meta_why == "" then meta, meta_why = Sessions.latest(here_db, cwd(r)) end
  local _, _ = here_db:close()
  if meta == nil and meta_why ~= "" then
    r.complain("serve: " .. meta_why)
    return bare.refused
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
  -- Each read opens the store and closes it again, so the page holds no handle while the child writes.
  local here = cwd(r)
  local Page = require("build.agent_serve")
  local models_kept: {Json.Value}? = nil
  local models_at = 0
  local usage_kept: Usage.Info? = nil
  local usage_at = 0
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
  local library: Serve.Library = {
    github = github,
    list = function(): {Sessions.Summary}?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local list, list_why = Sessions.list(db, here, 50)
      local _, _ = db:close()
      if list == nil then return nil, list_why end
      return list, ""
    end,
    summary = function(id: integer): Sessions.Summary?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local one, one_why = Sessions.summary(db, here, id)
      local _, _ = db:close()
      if one == nil then return nil, one_why end
      return one, ""
    end,
    find_ref = function(ref: string): integer?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local id, id_why = Sessions.find_ref(db, ref)
      local _, _ = db:close()
      if id == nil then return nil, id_why end
      return id, ""
    end,
    meta = function(project: integer): integer?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local id, id_why = Sessions.meta(db, here, project)
      local _, _ = db:close()
      if id == nil then return nil, id_why end
      return id, ""
    end,
    projects = function(): {Sessions.Project}?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local list, list_why = Sessions.projects(db, here)
      local _, _ = db:close()
      if list == nil then return nil, list_why end
      return list, ""
    end,
    new_project = function(name: string): integer?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local made, made_why = Sessions.new_project(db, name, Clock.now_ns() // Clock.seconds(1))
      local _, _ = db:close()
      if made == nil then return nil, made_why end
      return made, ""
    end,
    archive = function(id: integer, on: boolean): boolean, string
      local db, why = store(r)
      if db == nil then return false, why end
      local ok, archive_why = Sessions.archive(db, id, on)
      local _, _ = db:close()
      if not ok then return false, archive_why end
      return true, ""
    end,
    rename = function(id: integer, name: string): boolean, string
      local db, why = store(r)
      if db == nil then return false, why end
      local ok, rename_why = Sessions.rename(db, id, name)
      local _, _ = db:close()
      if not ok then return false, rename_why end
      return true, ""
    end,
    fork = function(id: integer, keep: integer, model: string, parent: integer): integer?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local made, fork_why = Sessions.fork(db, id, here, model, Clock.now_ns() // Clock.seconds(1), keep,
        if parent ~= 0 then parent else nil end)
      local _, _ = db:close()
      if made == nil then return nil, fork_why end
      return made, ""
    end,
    load = function(id: integer): Sessions.Loaded?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local loaded, load_why = Sessions.load(db, id)
      local _, _ = db:close()
      if loaded == nil then return nil, load_why end
      return loaded, ""
    end,
    config = function(id: integer): Config.Settings?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local kept, kept_why = Sessions.config(db, id)
      local _, _ = db:close()
      if kept == nil then return nil, kept_why end
      return kept, ""
    end,
    proposal = function(id: integer): Sessions.Proposal?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local one, one_why = Sessions.proposal(db, id)
      local _, _ = db:close()
      if one == nil then return nil, one_why end
      return one, ""
    end,
    proposals = function(status?: string): {Sessions.Proposal}?, string
      local db, why = store(r)
      if db == nil then return nil, why end
      local list, list_why = Sessions.proposals(db, status)
      local _, _ = db:close()
      if list == nil then return nil, list_why end
      return list, ""
    end,
    resolve = function(id: integer, status: string, note: string): boolean, string
      local db, why = store(r)
      if db == nil then return false, why end
      local ok, resolve_why = Sessions.resolve(db, id, status, note)
      local _, _ = db:close()
      if not ok then return false, resolve_why end
      return true, ""
    end,
    set_config = function(id: integer, config: Config.Settings): boolean, string
      local db, why = store(r)
      if db == nil then return false, why end
      local ok, set_why = Sessions.set_config(db, id, config)
      local _, _ = db:close()
      if not ok then return false, set_why end
      return true, ""
    end,
    settings = function(): {string: boolean}?, string
      local path, why = settings_path(r)
      if path == nil then return nil, why end
      local db, open_why = Settings.open(path)
      if db == nil then return nil, open_why end
      local out: mut {string: boolean} = {}
      for name in pairs(Settings.NAMES) do
        local value, _ = Settings.get(db, name)
        out[name] = value ~= nil
      end
      local _, _ = db:close()
      return out, ""
    end,
    models = function(): {Json.Value}?, string
      -- OpenRouter's list is public (no key), and the same for a while: it is asked for once in ten minutes.
      if models_kept ~= nil and Clock.now_ns() - models_at < Clock.minutes(10) then
        return models_kept, ""
      end
      local reply, why = Http.request("GET", Auth.OPENROUTER .. "/v1/models?supported_parameters=tools",
        { timeout_ns = Clock.seconds(30) })
      if reply == nil then return nil, "OpenRouter: " .. tostring(why) end
      if reply.status ~= 200 then return nil, "OpenRouter: HTTP " .. tostring(reply.status) end
      local list, bad = Page.models(reply.body)
      if list == nil then return nil, "OpenRouter: " .. bad end
      models_kept, models_at = list, Clock.now_ns()
      return list, ""
    end,
    value = function(name: string): string?
      return env_of(r)(name)
    end,
    usage = function(): Usage.Info?, string
      -- The numbers change as turns run, but the page asks often: one answer is kept for a minute.
      if usage_kept ~= nil and Clock.now_ns() - usage_at < Clock.minutes(1) then
        return usage_kept, ""
      end
      local env = env_of(r)
      local key = env("OPENROUTER_API_KEY")
      if key == nil or key == "" then
        return nil, "no OpenRouter key: set OPENROUTER_API_KEY with /connect openrouter <key>"
      end
      local root = OpenRouter.base_url(env)
      local info, why = Usage.read(function(path: string): string?, string
        local reply, bad = Http.request("GET", root .. path,
          { timeout_ns = Clock.seconds(15), headers = { authorization = "Bearer " .. key } })
        if reply == nil then return nil, tostring(bad) end
        -- A refusal still carries OpenRouter's own words (an error object): the parser reads them.
        if reply.status ~= 200 and #reply.body == 0 then
          return nil, "HTTP " .. tostring(reply.status)
        end
        return reply.body, ""
      end)
      if info == nil then return nil, why end
      usage_kept, usage_at = info, Clock.now_ns()
      return info, ""
    end,
    held = function(name: string): string?
      local path, _ = settings_path(r)
      if path == nil or Fs.status(path) == nil then return nil end
      local db, _ = Settings.open(path)
      if db == nil then return nil end
      local text, _ = Settings.kept(db, name)
      local _, _ = db:close()
      return text
    end,
    hold = function(name: string, value?: string): boolean, string
      local path, why = settings_path(r)
      if path == nil then return false, why end
      local db, open_why = Settings.open(path)
      if db == nil then return false, open_why end
      local ok, keep_why = Settings.keep(db, name, value)
      local _, _ = db:close()
      if not ok then return false, keep_why end
      return true, ""
    end,
    set = function(name: string, value?: string): boolean, string
      local path, why = settings_path(r)
      if path == nil then return false, why end
      local db, open_why = Settings.open(path)
      if db == nil then return false, open_why end
      local ok, set_why = Settings.set(db, name, value)
      local _, _ = db:close()
      if not ok then return false, set_why end
      return true, ""
    end,
  }
  -- The cookie's value is kept, so a page stays signed in from run to run: one per port, as the cookie is.
  local sid: string? = nil
  local kept_path, _ = settings_path(r)
  if kept_path ~= nil then
    local db, _ = Settings.open(kept_path)
    if db ~= nil then
      local made, why = Settings.secret(db, "serve-sid:" .. tostring(port), function(): string
        return Codec.base64url(assert(Rand.entropy(24)))
      end)
      local _, _ = db:close()
      if made == nil then r.complain("serve: the sign-in is new each run: " .. why) end
      sid = made
    end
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
  -- The page's events and the server's own, in a file of their own beside settings.db ([`build.agent_events`]).
  local events: Events.Store? = nil
  if kept_path ~= nil then
    local opened, why = Events.open(Fs.dirname(kept_path) .. "/events.db", r.complain)
    if opened == nil then r.complain("serve: no events are kept: " .. why) end
    events = opened
  end
  local base = r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com"
  return Page.main{
    events = events,
    command = command, child = child, port = port, say = r.complain, library = library, origin = origin,
    socket = socket, login = login, sid = sid, open = open, bind = got.values["--bind"], assets = got.values["--assets"],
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

local SUBCOMMANDS <const>: {string: function(Run, Flags.Parsed): integer} = {
  ask = ask, chat = chat, resume = resume, rpc = rpc, sessions = sessions, show = show, prompt = prompt, policy = policy,
  worker = worker,
}

--- `cosmic agent <subcommand> ...`: runs it and returns the exit code:
--- 0 ok, 1 a turn that failed or a database it could not open, 2 a
--- command line it refuses or a session it cannot start.
--- @param argv the command line, `agent` at slot 1
--- @param io where it reads and writes; the process's own when nil
function verb.run(argv: {string}, io?: verb.Io): integer
  local to = io or standard
  local complain = bare.complainer("agent", to.err)
  local sub = argv[2]
  local described = if sub == nil then nil else subcommands[sub] end
  if sub == nil or described == nil then
    complain((if sub == nil then "name ask, chat, resume, rpc, serve, sessions, show, prompt, policy or worker" else
      "no such command: " .. sub end) .. "; " .. Flags.usage(Verb, "cosmic agent"))
    return bare.refused
  end
  local got, trouble = Flags.parse(argv, 3, described.spec or {})
  if got == nil then
    complain(sub .. ": " .. trouble .. "; " .. Flags.usage(Verb, "cosmic agent", { sub }))
    return bare.refused
  end
  local parsed: Flags.Parsed = got
  local environment: mut {string: string} = {}
  for _, name in ipairs({ "HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME" }) do
    local value = to.env(name)
    if value ~= nil then environment[name] = value end
  end
  local r: Run = { io = to, complain = complain, environment = environment }
  if sub == "serve" then return serve(r, parsed, argv) end
  if SESSIONS[sub] == true and io == nil then
    local code = held(r, parsed, argv)
    if code ~= nil then return code end
  end
  return assert(SUBCOMMANDS[sub])(r, parsed)
end

--- The `agent` verb as [`build/verb_list.tl`] lists it. It reads no
--- tree, so it is never stale-checked.
verb.spec = {
  name = "agent",
  guide = "more quick tools",
  tests = { "build.agent_test", "build.agent_held_test", "build.agent_serve_test" },
  run = function(argv: {string}): integer return verb.run(argv) end,
  bare = true,
  takes = "ask, chat, resume, rpc, serve, sessions, show, prompt, policy or worker, and its options",
  exits = "`agent` prints the model's words or its events, and nothing after; it exits 0 when it did what was asked, 1 when an ask or resume turn failed or the sessions database could not be opened, 2 when it refuses its command line or cannot start a session.",
  passthrough = "its output is the model's words, so its exit status is the verdict (build/agent_test.tl)",
}

return verb
