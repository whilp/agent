--- The sessions of `cosmic agent` held: run again in a child held to the session's own policy.

local AgentGithub = require("cosmic.agent.github")
local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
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
local Signal = require("cosmic.signal")
local Term = require("cmd.cosmic.agent.term")
local TermRelay = require("cosmic.sandbox.term_relay")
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

--- The session's own policy ([`Policy.session`]) for `got` in `here`, for its `command` (chat, ask, ...). It
--- runs unheld under --sandbox off, with an MCP server whose config runs
--- it unsandboxed, and where the run itself refuses its options (which it
--- then says why); it is refused where a part of the policy cannot be had.
local function session_policy(r: Run, got: Flags.Parsed, here: string, command: string?): Holding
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
    carried = Upgrade.carried(got) }))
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
--- here (held already, or on macOS, which has no nest). A terminal among
--- the standard streams is relayed through a pty of the child's own
--- ([`cosmic.sandbox.term_relay`]), which passes SIGINT and SIGTERM on; else this
--- passes them on itself. Where the session cannot be held it runs
--- unheld for --sandbox off and an MCP server that runs unsandboxed
--- (saying why for the server), and is refused otherwise.
function Held.held(r: Run, got: Flags.Parsed, argv: {string}): integer?
  if r.io.env("COSMIC_AGENT_HELD") == "1" or Sandbox.on_macos() then return nil end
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
  if argv[2] == "chat" and drawn and data ~= nil then
    local dir = data .. "/agent/upgrade"
    local made, _ = Fs.mkdirs(dir, 0x1c0)
    if made then
      -- What an outer process killed (herdr closing its terminal) left.
      Upgrade.sweep(dir, function(pid: integer): boolean
        local st, _ = Fs.status("/proc/" .. tostring(pid))
        return st ~= nil and st.exists
      end)
      local h = Upgrade.handoff(dir .. "/" .. tostring(Proc.pid()))
      Upgrade.clear(h)
      handoff = h
      local _, _ = Env.set(Upgrade.ENV, h.base)
      watch = Upgrade.watch(program_again)
    end
  end
  local function answer()
    local h = handoff
    if h ~= nil then Upgrade.answer(h, watch, program_again) end
  end
  -- The session's exit code; where it asked to start again on a newer cosmic and was told go, this process becomes
  -- that, with the options it was given ([`Upgrade.carried`]).
  local function ended(code: integer): integer
    local h = handoff
    if h == nil then return code end
    local id = if code == Upgrade.CODE then Upgrade.taken(h) else nil end
    if id == nil then
      Upgrade.clear(h)
      if code == Upgrade.CODE then
        r.complain("upgrade: the chat asked to start again but was not told to")
      end
      return code
    end
    local again = Upgrade.again(program_again, id, Upgrade.carried(got))
    -- Checked again: the go may be older than the file now there, or written by the sandbox itself.
    local path, not_ready = Upgrade.ready(program_again)
    if path ~= nil then
      local run: mut {string} = { path }
      for i = 2, #again do
        run[#run + 1] = again[i]
      end
      not_ready = Upgrade.restart(run)
    end
    r.complain("upgrade: " .. not_ready)
    -- The new cosmic does not start after all: the chat goes on here, held again, rather than end.
    local rerun = Held.held(r, got, { table.unpack(again, 2) })
    if rerun == nil then
      r.complain("upgrade: the chat cannot be held again here; start it again: " .. table.concat(again, " "))
    end
    return rerun or code
  end
  -- An early end: the handoff goes with it.
  local function refused(): integer
    local h = handoff
    if h ~= nil then
      Upgrade.clear(h)
      local _, _ = Env.set(Upgrade.ENV, nil)
    end
    return REFUSED
  end
  local holding = session_policy(r, got, here, argv[2])
  local held_to = holding.policy
  if held_to == nil then
    local h = handoff
    if h ~= nil then
      Upgrade.clear(h)
      local _, _ = Env.set(Upgrade.ENV, nil)
    end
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
  local dir, dir_why = Fs.mkdtemp("agent-held-")
  if dir == nil then
    r.complain("the session's sandbox: " .. tostring(dir_why))
    return refused()
  end
  local plumbing, plumb_why = plumbed(program, dir)
  local _, _ = Fs.remove_tree(dir)
  if plumbing == nil then
    r.complain("the session's sandbox: " .. plumb_why)
    return refused()
  end
  local command: {string} = { program, table.unpack(argv) }
  local options: Child.Options = { policy = held_to, cwd = here, timeout_ns = Child.FOREVER,
    stdin = plumbing.streams[0], stdout = plumbing.streams[1], stderr = plumbing.streams[2] }
  local code = 1
  if sys.isatty(0) or sys.isatty(1) or sys.isatty(2) then
    -- A chat that draws its own line ([`Term`]) may not set its terminal held: its pty starts with keys at once.
    local cooked = not (argv[2] == "chat" and Term.wanted(r.io.env))
    local herdr = herdr_tick(r, got, argv, here)
    local result, trouble = TermRelay.run(command, options, { input = 0, output = 1, error = 2,
      tick = function(): string
        answer()
        return if herdr ~= nil then herdr() else "" end
      end, cooked = cooked })
    unplumb(plumbing)
    if result == nil then
      r.complain("the session's sandbox: " .. trouble)
      return refused()
    end
    return ended(result.code or (128 + (result.signal or 0)))
  end
  local guard, _ = Signal.guard()
  local handle, trouble = Child.start(command, options)
  if handle == nil then
    if guard ~= nil then local _, _ = guard:close() end
    unplumb(plumbing)
    r.complain("the session's sandbox: " .. tostring(trouble))
    return refused()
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
    answer()
    local taken = if guard ~= nil then guard:take() else 0 end
    if taken ~= 0 then local _, _ = handle:stop(taken) end
    local _, _ = sys.nanosleep(HELD_POLL_NS)
  end
  if guard ~= nil then local _, _ = guard:release() end
  unplumb(plumbing)
  return ended(code)
end

return Held
