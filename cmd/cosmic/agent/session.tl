--- The session a run of `cosmic agent` holds: opening or starting it, its turns, and ask, chat and resume.

local Agent = require("cosmic.agent")
local AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Audio = require("cosmic.agent.audio")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Herdr = require("cmd.cosmic.agent.herdr")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Defaults = require("cmd.cosmic.agent.defaults")
local Login = require("cmd.cosmic.agent.login")
local LineEdit = require("cmd.cosmic.agent.line_edit")
local Meta = require("cmd.cosmic.agent.meta")
local Name = require("cmd.cosmic.agent.name")
local Number = require("cosmic.number")
local Proc = require("cosmic.proc")
local Prompt = require("cosmic.agent.prompt")
local Protocol = require("cosmic.agent.protocol")
local Sessions = require("cosmic.agent.sessions")
local Show = require("cosmic.agent.show")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local sys = require("cosmic.sys")
local Term = require("cmd.cosmic.agent.term")
local Tutorial = require("cosmic.agent.tutorial")
local Usage = require("cmd.cosmic.agent.web.usage")
local Verb = require("cmd.cosmic.help.agent")
local Worker = require("cosmic.agent.worker")

local record Session

  --- What a turn does: an agent's `prompt` or `resume`.
  type Go = function(Agent.Session): (boolean, string)
end

local type Go = Session.Go

local type Run = Base.Run
local type Opened = Base.Opened
local OK = Base.OK
local FAILED = Base.FAILED
local REFUSED = Base.REFUSED
local UNDONE = Base.UNDONE
local put = Base.put
local build = Base.build
local cwd = Base.cwd
local store = Base.store
local env_of = Base.env_of
local accounts_for = Base.accounts_for
local github_user = Base.github_user
local modules_of = Base.modules_of
local mcp_servers = Base.mcp_servers
local policy_of = Base.policy_of
local budget_of = Base.budget_of
local hold_session = Base.hold_session
local backend_for = Base.backend_for
local namer_for = Base.namer_for
local saved_effort = Base.saved_effort
local backend = Base.backend

--- What serves the chat's herdr calls (cosmic.agent.tools' `terminals`): nil outside a herdr terminal, and for a
--- held chat that nothing outside answers. Held, each call goes to the process outside the sandbox
--- ([`Herdr.asking`]), which runs hc; that process makes the calls file only where it answers it (cmd.cosmic.agent.held).
--- Not held, hc runs here. `full`: whether the chat may run any hc command, as its runs may run anything.
local function terminals_of(r: Run, got: Flags.Parsed, full: boolean): Herdr.Serve?
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then return nil end
  if r.io.env("COSMIC_AGENT_HELD") == "1" then
    local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
    if data == nil then return nil end
    local calls = Herdr.calls_path(data, terminal)
    local there, _ = Fs.status(calls)
    if there == nil or not there.exists then return nil end
    local n = 0
    return Herdr.asking({
      append = function(line: string) local _, _ = Fs.append(calls, line, 0x180) end,
      read = function(path: string): string?
        local text, _ = Fs.read(path)
        return text
      end,
      remove = function(path: string) local _, _ = Fs.remove(path) end,
      answer_path = function(id: string): string return Herdr.answer_path(data, terminal, id) end,
      id = function(): string
        n = n + 1
        return tostring(Proc.pid()) .. "-" .. tostring(n)
      end,
      sleep = function(ns: integer) local _, _ = sys.nanosleep(ns) end, clock = Clock.monotonic_ns })
  end
  local program, _ = Proc.executable()
  return Herdr.unheld({ terminal = terminal, program = program or "cosmic", model = got.values["--model"],
    run = Herdr.hc, full = full })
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
    if role ~= Tutorial.NAME and role ~= Meta.NAME and role ~= HerdrView.HELP_ROLE then
      return refused("--role: no role " .. role .. "; the roles: " .. Tutorial.NAME .. ", " .. Meta.NAME .. ", " ..
          HerdrView.HELP_ROLE)
    end
    role_brief = "\n\n" .. (if role == Meta.NAME then Meta.BRIEF elseif role == HerdrView.HELP_ROLE then Herdr.HELP_BRIEF
      else Tutorial.BRIEF end)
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
  -- A chat whose runs may run anything (--commands, or no sandbox) may run any hc command too.
  local full_hc = commands or policy == nil
  local terminals = terminals_of(r, got, full_hc)
  -- The prompt tells of herdr only where the calls are answered.
  local herdr_terminal = if terminals ~= nil then r.io.env("HC_TERMINAL_ID") else nil end
  local s = Agent.new({ model = model, effort = got.values["--effort"] or saved_effort(r), sign = sign, base_url = base,
    provider = chosen.provider, namer = namer_for(r), cwd = here, send = r.io.send, system = Prompt.build(here, Prompt.contexts(here),
      { commands = commands, loads = modules, github = if github ~= nil then github.prefix else nil end,
        herdr = herdr_terminal, hc = herdr_terminal ~= nil and full_hc,
        children = got.set["--children"] == true or root_arg ~= nil, root = root_id,
        root_ref = root_ref }) .. role_brief,
    sandbox = if policy == nil then nil else { policy } end, commands = commands, modules = modules,
    worker = if r.io.worker ~= nil then r.io.worker() else Worker.new() end, layout = r.kit.format,
    mcp = AgentMcp.new(servers, here), github = github, accounts = accounts_for(r), terminals = terminals, build = build(), messages = held, db = db, id = id, restarts = restarts, ended = ended, budget = budget })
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
function Session.warm_for(got: Flags.Parsed): integer?, string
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
function Session.next_line(r: Run, s: Agent.Session, name: string, prompt: string, keep: integer,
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
  if shown then local _, _ = put(prompt) end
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
        if shown then local _, _ = put(prompt) end
        break
      end
      due = clock() + WARM_EVERY
    end
  end
  return r.io.read_line("")
end

function Session.with_session(r: Run, name: string, got: Flags.Parsed, go: function(s: Agent.Session): integer,
                              newest?: boolean): integer
  local db, why = store(r)
  if db == nil then
    r.complain(name .. ": " .. why)
    return FAILED
  end
  -- ask and chat go on with the newest session here unless told not to.
  local opened, session_why = session(r, got, db, newest == true, name == "ask" or name == "chat")
  local code = REFUSED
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

--- Prints event `e` as its line ([`cosmic.agent.protocol`]).
function Session.emit(r: Run, e: Protocol.Event)
  r.io.out(Protocol.encode_event(e))
end

--- The end event, which leaves "error" out when the turn went well.
function Session.emit_end(r: Run, ok: boolean, trouble: string)
  if ok then
    Session.emit(r, { type = "end", ok = true })
  else
    Session.emit(r, { type = "end", ok = false, error = trouble })
  end
end

--- Runs `go` on `s` with `on` hearing its events, the signals held:
--- Ctrl-C stops the turn. `poll` reads what is typed meanwhile into
--- `steers`, and says whether the user stopped the turn. The agent's
--- `on`, `steering` and `stopping` are as they were after.
function Session.turn(r: Run, s: Agent.Session, on: function(event: Agent.Event), go: Go, poll?: function(): boolean,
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
function Session.resuming(s: Agent.Session): boolean, string
  return s:resume()
end

function Session.prompting(text: string, images?: {Image.Picture}, audio?: {Audio.Clip}): Go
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
        return nil, taken, REFUSED
      end
      if r.io.tty() then
        r.complain("ask: " .. flag .. " -: standard input is a terminal: pipe " .. noun .. " in, or name a file")
        return nil, taken, REFUSED
      end
      taken = true
      local bytes, bytes_why = r.io.read_all()
      if bytes == nil then
        r.complain("ask: " .. flag .. " -: " .. bytes_why)
        return nil, taken, UNDONE
      end
      item, why = parse(bytes)
      if item == nil then why = "standard input: " .. why end
    else
      item, why = open(path)
    end
    if item == nil then
      r.complain("ask: " .. flag .. " " .. why)
      return nil, taken, REFUSED
    end
    found[#found + 1] = item
  end
  return found, taken, 0
end

--- The pictures of a command's `images` (each `{media_type, data}`, the data base64), or nil and why.
function Session.pictures_of(given?: Json.Value): {Image.Picture}?, string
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

function Session.ask(r: Run, got: Flags.Parsed): integer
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
      return REFUSED
    end
    local read, read_why = r.io.read_all()
    if read == nil then
      r.complain("ask: " .. read_why)
      return UNDONE
    end
    input = read
    if input:match("^%s*$") then
      r.complain("ask: standard input is empty")
      return REFUSED
    end
  end
  local words: mut {string} = {}
  for _, word in ipairs(got.words) do
    words[#words + 1] = if word == "-" then input else word end
  end
  local text = if #got.words == 0 then input else table.concat(words, " ") end
  if text:match("^%s*$") then
    r.complain("ask: give a prompt, as words or on standard input; " .. Flags.usage(Verb, "cosmic agent", { "ask" }))
    return REFUSED
  end
  -- The images and clips are read before a session starts, so a bad file leaves none.
  local images, taken, refusal = load_inputs(r, got, "--image", wants, false, Image.new, Image.from_file, "an image")
  if images == nil then return refusal end
  local fits, fit_why = Image.check(images)
  if not fits then
    r.complain("ask: --image: " .. fit_why)
    return REFUSED
  end
  local clips, _, clips_refusal = load_inputs(r, got, "--audio", wants, taken, Audio.new, Audio.from_file, "a clip")
  if clips == nil then return clips_refusal end
  local sounds, sound_why = Audio.check(clips)
  if not sounds then
    r.complain("ask: --audio: " .. sound_why)
    return REFUSED
  end
  local json = got.set["--json"] == true
  local events = if json then Show.json(r.io.out) else Show.text(r.io.out, r.io.err) end
  return Session.with_session(r, "ask", got, function(s: Agent.Session): integer
    if json then Session.emit(r, { type = "session", id = s.id or 0 }) end
    -- Before the unfinished turn: that one is a paid request the audio's refusal should not follow.
    if #clips > 0 and not s.provider.takes_audio then
      r.complain("ask: --audio: the " .. s.provider.name .. " provider takes no audio: use --provider openrouter " ..
          "with a model that hears")
      return REFUSED
    end
    -- A turn the last run left unfinished is finished first.
    if s:unfinished() then
      local ok, trouble = Session.turn(r, s, events, Session.resuming)
      if json then Session.emit_end(r, ok, trouble) end
      if not ok then
        r.complain("ask: the unfinished turn: " .. trouble)
        if s.stopped then return FAILED end
      end
    end
    local ok, trouble = Session.turn(r, s, events, Session.prompting(text, images, clips))
    if json then Session.emit_end(r, ok, trouble) end
    if not ok then
      -- A spent turn is over: resume finds nothing to finish, and a new prompt goes on.
      local next_step = if s.spent then
        "; go on with `cosmic agent ask --session " .. tostring(s.id or 0) .. " 'go on'` and a larger --budget" else
        "" end
      r.complain("ask: " .. trouble .. next_step)
      return FAILED
    end
    return OK
  end)
end

--- The chat's herdr terminal ([`Herdr.open`]): nil outside herdr. It reports to the terminal on standard output, and
--- writes its view beside sessions.db, in `<data>/agent/herdr/`, where the held session may write. `again` is the
--- command line resume starts, where it is not `chat --session <id>` (bridge mode's).
function Session.herdr(r: Run, again?: {string}): Herdr.Here?
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then return nil end
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  local dir: string? = nil
  local perf: string? = nil
  if data ~= nil then
    local made, _ = Fs.mkdirs(Herdr.views_dir(data), 0x1c0)
    if made then dir = Herdr.views_dir(data) end
    local perf_made, _ = Fs.mkdirs(data .. "/agent/herdr-perf", 0x1c0)
    if perf_made then perf = Herdr.perf_path(data, terminal) end
  end
  -- Held (Linux), the session's terminal passes no OSC: it asks the process outside, which herdr-core sees, to report.
  local report: Herdr.Reporter
  if r.io.env("COSMIC_AGENT_HELD") == "1" then
    local reports = if data ~= nil then Herdr.reports_path(data, terminal) else nil end
    report = Herdr.lines(function(line: string)
      if reports ~= nil then local _, _ = Fs.append(reports, line, 0x180) end
    end)
  else
    local program, _ = Proc.executable()
    report = Herdr.direct({ put = function(text: string) local _, _ = put(text) end, token = r.io.env("OSC7577_TOKEN"),
      pid = Proc.pid(), program = program or "cosmic", cwd = cwd(r), again = again })
  end
  -- The chat's images no prompt attached go beside the attached ones, where herdr draws them from.
  local pictures: Attach.Pictures? = nil
  if data ~= nil then
    pictures = Attach.pictures(data .. "/agent/" .. Attach.FOLDER, Attach.read, function(path: string, bytes: string): boolean
      local made, _ = Fs.mkdirs(Fs.dirname(path), 0x1c0)
      if made == nil then return false end
      local wrote, _ = Fs.write(path, bytes, 0x180)
      return wrote == true
    end)
  end
  return Herdr.open({ env = r.io.env, report = report, dir = dir, clock = Clock.monotonic_ns, pictures = pictures,
    log = function(line: string)
      if perf ~= nil then local _, _ = Fs.append(perf, line, 0x180) end
    end,
    write = function(path: string, data_text: string): boolean
      local wrote, _ = Fs.write(path, data_text, 0x180)
      return wrote == true
    end })
end

-- The prompts typed during a turn that it has not taken yet, as the herdr view shows them waiting: the steering
-- lines, then those kept for after the turn but /exit, each without the lines that name files or comments
-- (`[attach ...]`, `[point ...]`), which the chat reads only when it takes the prompt.
local function waiting_prompts(steers: {string}, later: {string}): {string}
  local out: mut {string} = {}
  for _, list in ipairs({ steers, later }) do
    for _, line in ipairs(list) do
      if line ~= "/exit" then
        local kept: mut {string} = {}
        for each in (line .. "\n"):gmatch("(.-)\n") do
          if each:sub(1, 8) ~= "[attach " and each:sub(1, 7) ~= "[point " then kept[#kept + 1] = each end
        end
        local text = table.concat(kept, "\n")
        if not text:match("^%s*$") then out[#out + 1] = text end
      end
    end
  end
  return out
end

function Session.chat(r: Run, got: Flags.Parsed): integer
  -- Words are the first prompt, as herdr and hc start an agent with its task (`chat "fix the build"`).
  local first = if #got.words > 0 then table.concat(got.words, " ") else nil end
  local keep, keep_why = Session.warm_for(got)
  if keep == nil then
    r.complain("chat: " .. keep_why)
    return REFUSED
  end
  local events = Show.text(r.io.out, r.io.err)
  return Session.with_session(r, "chat", got, function(s: Agent.Session): integer
    local later: mut {string} = {}
    if first ~= nil then later[1] = first end
    local steers: mut {string} = {}
    -- What a person types while the model works: /later waits for the turn to end.
    -- The lines of a bracketed paste not yet ended ([`Herdr.joined`]): herdr's mod sends each prompt as one.
    local pasting: mut {string} = {}
    -- /stop typed while the model works stops the turn, as Ctrl-C does: herdr's mod sends it for Esc and /stop.
    -- It holds until the turn ends, as the steering poll may read it before the stopping one asks.
    local stop_asked = false
    -- At a terminal the chat draws its own line and the words as they stream in ([`Term`]); else it reads lines and
    -- prints as it always did, for a pipe, a dumb terminal or COSMIC_AGENT_PLAIN.
    local tty: Term.Chat? = nil
    local keys_saved: string? = nil
    if r.io.tty() and Term.wanted(r.io.env) then
      keys_saved = Term.keys_at_once(Fs.stdin)
      if keys_saved ~= nil then
        tty = Term.new(Term.standard(r.io.env), Term.prompts(s.messages))
      end
    end
    local function complain(why: string)
      if tty ~= nil then Term.note(tty, "chat: " .. why) else r.complain("chat: " .. why) end
    end
    -- What a /login said ([`Login.line`]), shown in the herdr view until the next prompt.
    local told: string? = nil
    local show_now: function(now: boolean) = function(_: boolean) end
    -- A /login line keeps its key here: it never reaches the model, the view's messages or a log. Set once the
    -- herdr view is known.
    local login: function(line: string) = function(_: string) end
    -- A /rename line names the chat ([`Name.rename`]): it never reaches the model. Set once the session is known.
    local rename: function(name: string) = function(_: string) end
    -- A line typed while the model works.
    local function steer(line: string)
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      elseif line == "/stop" then
        stop_asked = true
      elseif line == "/exit" then
        later[#later + 1] = line
      elseif line:sub(1, 7) == "/later " then
        local rest = line:sub(8)
        later[#later + 1] = rest
      elseif Attach.carries(line) then
        -- Steering words go in as text: a prompt that carries files or comments waits for the turn to end.
        later[#later + 1] = line
        show_now(true)
      elseif not line:match("^%s*$") then
        steers[#steers + 1] = line
        -- The person sees it at once, waiting, until the turn takes it beside a tool result.
        show_now(true)
      end
    end
    local function poll(): boolean
      if tty ~= nil then
        local typed = Term.read(tty, 0)
        for _, line in ipairs(typed or { "/exit" }) do
          if line == "\27" then stop_asked = true else steer(line) end
        end
        Term.tick(tty)
        return stop_asked
      end
      if not r.io.tty() then return stop_asked end
      while true do
        local typed = r.io.typed()
        if typed == nil then return stop_asked end
        local line = Herdr.joined(pasting, typed)
        if line ~= nil then steer(line) end
      end
    end
    local here = Session.herdr(r)
    login = function(line: string)
      local said = if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
      -- Both where both are: the herdr view is what the cosmic layout shows, the terminal what herdr's others do.
      if here ~= nil then
        told = said
        show_now(true)
      end
      if tty ~= nil then
        Term.note(tty, said)
      elseif here == nil then
        r.io.err(said)
      end
    end
    local here_cwd = cwd(r)
    -- What the herdr view shows besides the messages: the turn's state, why it failed, the words streaming in.
    local state = "idle"
    local failed = ""
    local live: mut {string} = {}
    -- When each message came, by its place: the kept times, then the time each new one is first shown.
    local ats: mut {integer} = {}
    local context = 0
    local first_words = 0
    -- Whether the person stopped the last turn: no failure, the chat waits for the next prompt.
    local halted = false
    local target = Usage.target(Base.env_of(r)("CONTEXT_TARGET"))
    -- The chat's name, as the namer gave it after its first turn: the herdr view's title.
    local chat_name: string? = nil
    local db, id = s.db, s.id
    if (here ~= nil or tty ~= nil) and db ~= nil and id ~= nil then
      local loaded, _ = Sessions.load(db, id)
      if loaded ~= nil then
        for _, at in ipairs(loaded.ats or {}) do
          ats[#ats + 1] = at
        end
      end
      -- A chat going on starts from the context its last request filled, not from empty.
      local last, _ = db:rows("SELECT context FROM requests WHERE session = ?1 AND context > 0 ORDER BY id DESC LIMIT 1",
        { { integer = id } })
      local row = if last ~= nil then last[1] else nil end
      if row ~= nil then context = row:integer(1) end
      local named, _ = db:rows("SELECT name FROM sessions WHERE id = ?1", { { integer = id } })
      local named_row = if named ~= nil then named[1] else nil end
      if named_row ~= nil and not named_row:is_null(1) then chat_name = named_row:text(1) end
    end
    -- Messages kept with no time (older sessions) have none: 0.
    while #ats < #s.messages do ats[#ats + 1] = 0 end
    -- When each waiting prompt was first shown, by its words.
    local waited: mut {string: integer} = {}
    local function show(now: boolean)
      if here == nil then return end
      -- The words streaming in are joined only for a view that is written.
      if not now and not here.due() then return end
      -- Messages only grow; should they shrink, the times past the end go.
      while #ats > #s.messages do table.remove(ats) end
      local at = Clock.now_ns() // Clock.seconds(1)
      while #ats < #s.messages do ats[#ats + 1] = at end
      -- Then the prompts typed during the turn that it has not taken yet, marked waiting.
      local messages, shown_ats = s.messages, ats
      local queued = waiting_prompts(steers, later)
      if #queued > 0 then
        local all: mut {Json.Value} = {}
        local all_ats: mut {integer} = {}
        for i, m in ipairs(s.messages) do
          all[i], all_ats[i] = m, ats[i] or 0
        end
        for _, line in ipairs(queued) do
          local first_at = waited[line] or at
          waited[line] = first_at
          all[#all + 1] = { role = "user", content = line, waiting = true }
          all_ats[#all_ats + 1] = first_at
        end
        messages, shown_ats = all, all_ats
      end
      here.show({ terminal = here.terminal, session = s.id, cwd = here_cwd, model = s.model, effort = s.effort,
        state = state,
        error = if failed ~= "" then failed else nil end, live = if #live > 0 then table.concat(live) else nil end,
        messages = messages, ats = shown_ats, context = context, target = target, program = Base.tool_program(),
        title = chat_name, kind = HerdrView.COSMIC,
        note = told or (if halted then "Stopped." else nil end) }, now)
    end
    show_now = show
    rename = function(name: string)
      local said: string
      if name == "" then
        said = Name.RENAME_HINT
      elseif db == nil or id == nil then
        said = "This chat keeps no session to name"
      else
        local renamed, why = Sessions.rename(db, id, name)
        if renamed then
          chat_name = name
          said = "Named " .. name
        else
          said = "Could not name it: " .. why
        end
      end
      -- In herdr the title shows the new name, with a quiet note only where it did not take; a terminal says it.
      if here ~= nil then
        told = if name ~= "" and chat_name == name then nil else said end
        show(true)
      end
      if tty ~= nil then
        Term.note(tty, said)
      elseif here == nil then
        r.complain("chat: " .. said)
      end
    end
    local shown: function(event: Agent.Event) = if tty ~= nil then Term.on(tty) else events end
    local on: function(event: Agent.Event) = shown
    -- The terminal's line after a turn says the context too.
    if here ~= nil or tty ~= nil then
      on = function(e: Agent.Event)
        shown(e)
        if e.kind == "delta" then
          if first_words == 0 then first_words = Clock.monotonic_ns() end
          live[#live + 1] = e.text
          show(false)
        elseif e.kind == "message" then
          live = {}
          show(true)
        elseif e.kind == "request" then
          local q = e.request
          local used = (q.input_tokens or 0) + (q.cache_read or 0) + (q.cache_write_5m or 0) + (q.cache_write_1h or 0)
          if used > 0 then context = used end
        end
      end
    end
    if here ~= nil then
      if id ~= nil then here.report.resume(id) end
      here.report.status("idle")
      show(true)
    end
    -- Bracketed paste: a prompt of several lines that hc send (or a person) pastes comes as one.
    if here ~= nil or tty ~= nil then local _, _ = put("\27[?2004h") end
    -- A turn, told to herdr: working, then idle, or error and why.
    local function turn(go: Go): boolean, string
      local started = Clock.monotonic_ns()
      first_words = 0
      if here ~= nil then
        state, failed = "working", ""
        live = {}
        here.report.status("working")
        local _ = here.perf()
        show(true)
      end
      stop_asked, s.stopped, halted = false, false, false
      local tenths_before = if target > 0 then context * 10 // target else 0 end
      if tty ~= nil then Term.doing(tty, "working") end
      local ok, trouble = Session.turn(r, s, on, go, poll, steers)
      stop_asked = false
      halted = not ok and s.stopped
      if halted then ok, trouble = true, "" end
      if tty ~= nil then
        -- A shooting star crosses the line at each tenth of the context's target, as in the mod.
        if target > 0 and context * 10 // target > tenths_before then Term.comet(tty) end
        local seconds = (Clock.monotonic_ns() - started) // Clock.seconds(1)
        Term.ended(tty, Term.after(s.model, s.effort, context, target, seconds), if ok then nil else trouble end, halted)
      end
      if here ~= nil then
        -- One perf line a turn: how long it took, until the first words, and what writing its views cost.
        local fields: mut {string: Json.Value} = here.perf()
        fields["kind"], fields["ok"] = "turn", ok
        fields["turn_ms"] = (Clock.monotonic_ns() - started) / 1e6
        if first_words > 0 then fields["first_words_ms"] = (first_words - started) / 1e6 end
        fields["messages"], fields["context"] = #s.messages, context
        here.note(fields)
        state = if ok then "idle" else "error" end
        failed = if ok then "" else trouble end
        live = {}
        here.report.status(if ok then "idle" else "error" end, failed)
        show(true)
        -- A chat is named after its first turn, in a few words the namer reads from it, not its first words cut.
        if chat_name == nil and db ~= nil and id ~= nil and #s.messages > 0 then
          local said, _ = s:title()
          if said ~= nil and Name.ok(said) then
            local name = said:match("^%s*(.-)%s*$") or said
            local renamed, _ = Sessions.rename(db, id, name)
            if renamed then
              chat_name = name
              show(true)
            end
          end
        end
      end
      if not ok then return false, trouble end
      return true, ""
    end
    if s:unfinished() then
      local ok, trouble = turn(Session.resuming)
      if not ok and tty == nil then r.complain("chat: the unfinished turn: " .. trouble) end
    end
    -- The next line typed at the terminal, keeping the cache warm while it waits as [`Session.next_line`] does: nil
    -- at the input's end, or Ctrl-C on an empty line. Ctrl-C on a line with words empties it.
    local sky_shown = false
    local function typed_line(c: Term.Chat): string?
      local idle = Clock.now_ns()
      local sent = s.sent_ns
      local due: integer? = if sent ~= nil and keep > 0 then idle + WARM_EVERY - (idle - sent) else nil end
      Term.draw(c)
      local held_signals = r.io.hold()
      -- An empty chat opens with a sky, as the herdr mod's does; it waits on no key.
      if #s.messages == 0 and c.sky == nil and not sky_shown and here == nil then
        sky_shown = true
        Term.sky(c, Term.carried_word(), s.id or 7)
      end
      local function done(line?: string): string?
        local caught = held_signals.caught()
        -- A signal but Ctrl-C ends the run as the hold ends: the terminal is given back first.
        if caught ~= 0 and caught ~= 2 and keys_saved ~= nil then
          Term.close(c)
          Term.restore(Fs.stdin, keys_saved)
        end
        held_signals.release()
        return line
      end
      while true do
        local caught = held_signals.caught()
        if caught == 2 then
          if c.line.text == "" then return done(nil) end
          held_signals.release()
          held_signals = r.io.hold()
          LineEdit.set(c.line, "")
          Term.draw(c)
        elseif caught ~= 0 then
          return done(nil)
        end
        local now = Clock.now_ns()
        if due ~= nil and now >= due then
          if now - idle >= keep then
            due = nil
          else
            local before = s.on
            s.on = nil
            local ok, why = s:warm()
            s.on = before
            if ok then
              due = Clock.now_ns() + WARM_EVERY
            else
              due = nil
              complain("keeping the cache warm: " .. why)
            end
          end
        end
        local lines = Term.read(c, Term.wait_ns(c, Clock.ms(250)))
        Term.animate(c)
        if lines == nil then return done(nil) end
        local next_one: string? = nil
        for _, l in ipairs(lines) do
          if l ~= "\27" then
            if next_one == nil then next_one = l else later[#later + 1] = l end
          end
        end
        if next_one ~= nil then return done(next_one) end
      end
    end
    while true do
      local queued = table.remove(steers, 1) or table.remove(later, 1)
      local line = queued or (if tty ~= nil then typed_line(tty) else Session.next_line(r, s, "chat", "> ", keep) end)
      local pasted = queued == nil and line ~= nil and line:sub(1, 6) == "\27[200~"
      local read = 1
      if line ~= nil then line = Herdr.joined(pasting, line) end
      while line == nil and #pasting > 0 do
        local more = r.io.read_line("")
        if more == nil then break end
        read = read + 1
        line = Herdr.joined(pasting, more)
      end
      -- The terminal echoed the paste with its marks: write the prompt again without them.
      if pasted and line ~= nil and here ~= nil and r.io.tty() then
        local _, _ = put(Herdr.reecho(read, "> ", line))
      end
      if line == nil or line == "/exit" then
        if tty ~= nil then
          Term.close(tty)
          if keys_saved ~= nil then Term.restore(Fs.stdin, keys_saved) end
        end
        if here ~= nil or tty ~= nil then local _, _ = put("\27[?2004l") end
        -- Ended by the person: herdr is not to start it again, and the mod shows it ended.
        if here ~= nil then
          here.report.forget()
          here.report.status("clear")
          state = "ended"
          show(true)
        end
        return OK
      end
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      -- A /stop that came after its turn ended has nothing to stop.
      elseif line ~= "/stop" and not line:match("^%s*$") then
        told = nil
        -- Files the mod attached, and images commented on, are read here, where the chat runs: the mod sends paths.
        local text, images = Attach.expand(line, Attach.read)
        local ok, trouble = turn(Session.prompting(text, images))
        if not ok and tty == nil then r.complain("chat: " .. trouble) end
      end
    end
  end)
end

function Session.resume(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("resume: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "resume" }))
    return REFUSED
  end
  return Session.with_session(r, "resume", got, function(s: Agent.Session): integer
    if not s:unfinished() then
      r.complain("resume: session " .. tostring(s.id) .. " has no unfinished turn")
      return OK
    end
    local ok, trouble = Session.turn(r, s, Show.text(r.io.out, r.io.err), Session.resuming)
    if not ok then
      r.complain("resume: " .. trouble)
      return FAILED
    end
    return OK
  end, true)
end

--- Points `s` at the model `name` names ([`backend_for`]) from its next request, at the API and with the credential
--- that model takes: true, or false and why, with `s` as it was.
function Session.switch(r: Run, s: Agent.Session, name: string): boolean, string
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
function Session.name_session(r: Run, s: Agent.Session)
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
  if ok then Session.emit(r, { type = "name", id = id, name = name }) end
end

return Session
