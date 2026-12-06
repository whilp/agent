--- The sessions of `cosmic agent` held: run again in a child held to the session's own policy.

local AgentGithub = require("cosmic.agent.github")
local Base = require("cmd.cosmic.agent.base")
local Env = require("cosmic.env")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Front = require("cmd.cosmic.agent.front")
local Herdr = require("cmd.cosmic.agent.herdr")
local HostCalls = require("cmd.cosmic.agent.host_calls")
local OpenRouter = require("cosmic.agent.openrouter")
local Policy = require("cosmic.agent.policy")
local Proc = require("cosmic.proc")
local Prompt = require("cosmic.agent.prompt")
local Sandbox = require("cosmic.sandbox")
local Term = require("cmd.cosmic.agent.term")
local HeldRun = require("cosmic.sandbox.held_run")
local sys = require("cosmic.sys")
local Url = require("cosmic.url")
local Upgrade = require("cmd.cosmic.agent.upgrade")

local record Held

  SESSIONS: {string: boolean}
end

local type Run = Base.Run
local REFUSED = Base.REFUSED
local cwd = Base.cwd
local env_of = Base.env_of
local github_user = Base.github_user
local mcp_config = Base.mcp_config
local mcp_servers = Base.mcp_servers
local policy_of = Base.policy_of

--- The subcommands that run a session, which run held ([`held`]).
Held.SESSIONS = { ask = true, chat = true, resume = true, rpc = true }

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

--- The session's own policy ([`Policy.session`]) for `got` in `here`, for its `command` (chat, ask, ...). It
--- runs unheld under --sandbox off, with an MCP server whose config runs
--- it unsandboxed, and where the run itself refuses its options (which it
--- then says why); it is refused where a part of the policy cannot be had.
local function session_policy(r: Run, got: Flags.Parsed, here: string, command: string?, upgrade?: string): Holding
  local tools, _ = policy_of(r, got, here)
  if tools == nil then return { why = "", unheld = true } end
  local servers, _ = mcp_servers(r, got)
  if servers == nil then return { why = "", unheld = true } end
  local connect: mut {string} = {}
  local api = target_of(r.io.env("ANTHROPIC_BASE_URL") or "https://api.anthropic.com")
  if api ~= nil then connect[#connect + 1] = api end
  -- A session may be pointed at an OpenRouter model between turns ([`cmd.cosmic.agent.session.Session.switch`]).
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
  -- The chat's own upgrade handoff folder ([`Upgrade.made`]): given to this sandbox alone.
  if upgrade ~= nil then keeps[#keeps + 1] = upgrade end
  -- A frontend other than herdr names the folder it reads the chat's files from (cmd.cosmic.agent.fronts): the held
  -- chat writes them there. Only a chat it names, where herdr does not read it, as Fronts.open picks.
  local chat_dir = r.io.env("COSMIC_CHAT_DIR")
  local chat_name = r.io.env("COSMIC_CHAT_NAME")
  local in_herdr = (r.io.env("HC_TERMINAL_ID") or "") ~= ""
  if command == "chat" and not in_herdr and chat_dir ~= nil and chat_dir:sub(1, 1) == "/" and chat_name ~= nil and
      chat_name ~= "" then
    local made, made_why = Fs.mkdirs(chat_dir, 0x1c0)
    if not made then return { why = chat_dir .. ": " .. tostring(made_why), unheld = false } end
    keeps[#keeps + 1] = chat_dir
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
    -- herdr's resume token stays out here: this process signs what the session asks for ([`Front.relay`]).
    if RELAY_SETS[name] ~= true and name ~= "COSMIC_AGENT_HELD" and name ~= "OSC7577_TOKEN" then
      env[#env + 1] = name
    end
  end
  table.sort(env)
  local held_to, why = Policy.session(tools, { keeps = keeps, reads = reads, connect = connect, env = env,
    servers = held_servers })
  return { policy = held_to, why = why, unheld = false }
end

--- A file that grows, read a part at a time from one descriptor: each call gives the bytes added since the last.
local function follow(path: string): (function(): string)?
  local fd, _ = Fs.open_read(path)
  if fd == nil then return nil end
  return function(): string
    local parts: mut {string} = {}
    while true do
      local part, _ = Fs.take(fd, 65536)
      if part == nil or part == "" then break end
      table.insert(parts, part)
    end
    return table.concat(parts)
  end
end

--- Clears what an earlier run in herdr terminal `terminal` left under `data`'s herdr-reports: its report lines, its
--- calls file (whose presence tells the held session that its calls are answered: [`herdr_tick`] makes it again) and
--- answers nobody read.
local function herdr_reset(data: string, terminal: string)
  local reports = Herdr.reports_path(data, terminal)
  local calls = HostCalls.calls_path(data, terminal)
  local _, _ = Fs.remove(reports)
  local _, _ = Fs.remove(calls)
  local stem = Fs.basename(calls):gsub("%.calls$", "")
  for _, name in ipairs((Fs.list(Fs.dirname(calls))) or {}) do
    if name:sub(1, #stem + 1) == stem .. "." and name:match("%.answer$") ~= nil then
      local _, _ = Fs.remove(Fs.dirname(calls) .. "/" .. name)
    end
  end
end

--- For a chat in a herdr terminal (HC_TERMINAL_ID), what the relay calls each turn of its loop: the reports the held
--- session asked for since the last call ([`Front.lines`] in the file of [`Herdr.reports_path`]), made here, by the
--- process herdr-core sees in the terminal, signed with its token; and the answers to its herdr calls
--- ([`HostCalls.answering`], from the file of [`HostCalls.calls_path`]), which only this side's `hc` reaches herdr-core for.
--- Nil outside herdr and for every other command. Held, the chat's runs run any program only with --commands
--- (--sandbox off runs it unheld), so only then may it run any hc command.
local function herdr_tick(r: Run, got: Flags.Parsed, argv: {string}, here: string): (function(): string)?
  local terminal = r.io.env("HC_TERMINAL_ID")
  if argv[2] ~= "chat" or terminal == nil or terminal == "" then return nil end
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  local program, _ = Proc.executable()
  if data == nil or program == nil then return nil end
  local path = Herdr.reports_path(data, terminal)
  local calls_path = HostCalls.calls_path(data, terminal)
  local made, _ = Fs.mkdirs(Fs.dirname(path), 0x1c0)
  local made_calls, _ = Fs.mkdirs(Fs.dirname(calls_path), 0x1c0)
  local wrote, _ = Fs.write(path, "", 0x180)
  local wrote_calls, _ = Fs.write(calls_path, "", 0x180)
  if not made or not made_calls or not wrote or not wrote_calls then return nil end
  local reports, calls = follow(path), follow(calls_path)
  if reports == nil or calls == nil then return nil end
  local out: mut {string} = {}
  -- herdr starts the chat again as an upgrade does: the tool by name where PATH finds it, with the options kept.
  local relay = Front.relay(Herdr.direct({ put = function(text: string) table.insert(out, text) end,
    token = r.io.env("OSC7577_TOKEN"), pid = Proc.pid(), program = Base.tool_program(), cwd = here,
    carried = Upgrade.carried(got),
    label = function(key: string, value: string) local _, _ = Herdr.hc({ "label", terminal, key .. "=" .. value }) end }))
  local answer = HostCalls.answering(Herdr.serving({ terminal = terminal, program = program, model = got.values["--model"],
    run = Herdr.hc, full = got.set["--commands"] == true }), function(id: string, text: string)
      local _, _ = Fs.write(HostCalls.answer_path(data, terminal, id), text, 0x180)
    end)
  return function(): string
    -- A read of each file each turn (20 ms), which finds nothing unless the session added a line.
    local asked = calls()
    if asked ~= "" then answer(asked) end
    local added = reports()
    if added == "" then return "" end
    relay(added)
    local said = table.concat(out)
    out = {}
    return said
  end
end

--- Runs `argv`, a session's command line, again in a child held to the
--- session's own policy: its exit code, or nil where the session runs
--- here (held already, or on macOS, which has no nest). Its standard
--- streams are relayed where a child that nests may not hold them (a
--- terminal, a file open for writing alone), and SIGINT and SIGTERM are
--- passed on ([`cosmic.sandbox.held_run`]). Where the session cannot be held it runs
--- unheld for --sandbox off and an MCP server that runs unsandboxed
--- (saying why for the server), and is refused otherwise.
function Held.held(r: Run, got: Flags.Parsed, argv: {string}): integer?
  if r.io.env("COSMIC_AGENT_HELD") == "1" or Sandbox.on_macos() then return nil end
  -- A handoff named to this process (by the one it replaced) is not its own: it makes its own below.
  local _, _ = Env.set(Upgrade.ENV, nil)
  local here = cwd(r)
  -- What an earlier run in this herdr terminal left is not this one's.
  local terminal = r.io.env("HC_TERMINAL_ID")
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  if terminal ~= nil and terminal ~= "" and data ~= nil then herdr_reset(data, terminal) end
  -- A chat a frontend draws hands an upgrade over to this process, which starts it again ([`Upgrade.Handoff`]):
  -- named before the policy, which passes the session this process's variables, and taken back where it runs unheld.
  local handoff: Upgrade.Handoff? = nil
  local program_again = Base.tool_program()
  local watch: Upgrade.Watch? = nil
  local chat_dir = r.io.env("COSMIC_CHAT_DIR")
  local drawn = (terminal ~= nil and terminal ~= "") or (chat_dir ~= nil and chat_dir ~= "")
  if argv[2] == "chat" and drawn then
    -- A folder of its own, which this chat's sandbox alone is given ([`Upgrade.made`]); what processes killed
    -- (herdr closing their terminal) left goes first.
    local h, _ = Upgrade.made(Proc.pid(), function(pid: integer): boolean
      local st, _ = Fs.status("/proc/" .. tostring(pid))
      return st ~= nil and st.exists
    end)
    if h ~= nil then
      handoff = h
      local _, _ = Env.set(Upgrade.ENV, h.base)
      watch = Upgrade.watch(program_again)
    end
  end
  local function answer()
    local h = handoff
    if h ~= nil then Upgrade.answer(h, watch, program_again) end
  end
  -- The handoff ends with the chat, or where it does not start.
  local function close()
    local h = handoff
    if h ~= nil then
      Upgrade.close(h)
      local _, _ = Env.set(Upgrade.ENV, nil)
    end
  end
  -- The session's exit code; where it asked to start again on a newer cosmic and was told go, this process becomes
  -- that, with the options it was given ([`Upgrade.finish`]).
  local function ended(code: integer): integer
    local h = handoff
    if h == nil then return code end
    -- Not passed on: the new cosmic, held or not, has a handoff of its own or none.
    local _, _ = Env.set(Upgrade.ENV, nil)
    -- Ends the handoff, its folder too, before the exec.
    local finished = Upgrade.finish(h, code, program_again, Upgrade.carried(got))
    local rerun = finished.hold
    if finished.why ~= "" then r.complain("upgrade: " .. finished.why) end
    if rerun == nil then return code end
    -- The new cosmic does not start after all: the chat goes on here, held again, rather than end.
    local again = Held.held(r, got, rerun)
    if again == nil then
      r.complain("upgrade: the chat cannot be held again here; start it again: " .. program_again .. " " ..
          table.concat(rerun, " "))
    end
    return again or code
  end
  -- An early end: the handoff goes with it.
  local function refused(): integer
    close()
    return REFUSED
  end
  local holding = session_policy(r, got, here, argv[2], if handoff ~= nil then handoff.dir else nil end)
  local held_to = holding.policy
  if held_to == nil then
    close()
    if holding.unheld then
      if holding.why ~= "" then r.complain("the session runs unheld: " .. holding.why) end
      return nil
    end
    r.complain("the session's sandbox: " .. holding.why)
    return REFUSED
  end
  local program, missing = Proc.executable()
  if program == nil then
    r.complain("the session's sandbox: this program: " .. tostring(missing))
    return refused()
  end
  -- A chat that draws its own line ([`Term`]) may not set its terminal held: its pty starts with keys at once.
  local cooked = not (argv[2] == "chat" and Term.wanted(r.io.env))
  local herdr = if sys.isatty(0) or sys.isatty(1) or sys.isatty(2) then herdr_tick(r, got, argv, here) else nil end
  local result, trouble = HeldRun.run({ program, table.unpack(argv) }, { policy = held_to, cwd = here,
    tick = function(): string
      answer()
      return if herdr ~= nil then herdr() else "" end
    end, cooked = cooked })
  if result == nil then
    local said = tostring(trouble)
    -- A wait that failed is of a session that started: not a refusal of its sandbox.
    if said:find("held run: wait", 1, true) == 1 then
      r.complain("the session: " .. said)
      return ended(1)
    end
    r.complain("the session's sandbox: " .. said)
    return refused()
  end
  return ended(result.code or (128 + (result.signal or 0)))
end

return Held
