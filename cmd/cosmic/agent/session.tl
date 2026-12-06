--- The session a run of `cosmic agent` holds: opening or starting it, its turns, and ask and resume (a chat's host, cmd.cosmic.agent.cosmic_chat, runs its turns here).

local Agent = require("cosmic.agent")
local AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Audio = require("cosmic.agent.audio")
local Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Flags = require("cosmic.flags")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Meta = require("cmd.cosmic.agent.meta")
local Name = require("cmd.cosmic.agent.name")
local Number = require("cosmic.number")
local Prompt = require("cosmic.agent.prompt")
local Protocol = require("cosmic.agent.protocol")
local Sessions = require("cosmic.agent.sessions")
local Show = require("cosmic.agent.show")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local sys = require("cosmic.sys")
local Tutorial = require("cosmic.agent.tutorial")
local type Tools = require("cosmic.agent.tools")
local Verb = require("cmd.cosmic.help.agent")
local Worker = require("cosmic.agent.worker")

local record Session

  --- What a turn does: an agent's `prompt` or `resume`.
  type Go = function(Agent.Session): (boolean, string)

  --- The terminals a session's host gives it: what serves its terminal calls, and how the prompt tells of them.
  record Terminals
    serve: Tools.Terminals
    brief: string
  end

  --- What the program that hosts a session gives it beyond its options: the roles it knows besides cosmic's own,
  --- each with the brief that follows the system prompt (a frontend's help chat), and the terminals around the chat,
  --- given the model a helper takes and whether the chat may run any of the frontend's commands. The session knows
  --- no frontend: its host (the chat, cmd.cosmic.agent.cosmic_chat) asks.
  record Host
    briefs?: {string: string}
    terminals?: function(model: string?, full: boolean): Terminals?
  end

  --- How long an idle chat waits before it warms the model's cache again ([`Session.next_line`]).
  WARM_EVERY: integer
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

--- The session the options of `got` name, kept in `db`, or nil and why.
--- Where `newest`, no session named is the newest in the directory; where `by_default`, the newest is gone on with
--- unless --new, and a fresh one starts where there is none, or another run holds it. `host` is what the program
--- that hosts the session gives it ([`Session.Host`]).
local function session(r: Run, got: Flags.Parsed, db: Sqlite.Handle, newest: boolean,
                       by_default: boolean, host?: Session.Host): Opened?, string
  local briefs = if host ~= nil then host.briefs else nil end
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
    local known: {string: string} = briefs or {}
    if role ~= Tutorial.NAME and role ~= Meta.NAME and known[role] == nil then
      local roles: mut {string} = { Tutorial.NAME, Meta.NAME }
      for name in pairs(known) do
        roles[#roles + 1] = name
      end
      return refused("--role: no role " .. role .. "; the roles: " .. table.concat(roles, ", "))
    end
    role_brief = "\n\n" .. (if role == Meta.NAME then Meta.BRIEF elseif role == Tutorial.NAME then Tutorial.BRIEF
      else known[role] or "" end)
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
  -- The terminals around the chat, where its host gives them: a chat whose runs may run anything (--commands, or no
  -- sandbox) may run any of the frontend's commands too. The prompt tells of them only where the calls are answered.
  local hosted = if host ~= nil and host.terminals ~= nil then host.terminals(got.values["--model"], commands or policy == nil)
    else nil end
  local terminals = if hosted ~= nil then hosted.serve else nil end
  local s = Agent.new({ model = model, effort = got.values["--effort"] or saved_effort(r), sign = sign, base_url = base,
    provider = chosen.provider, namer = namer_for(r), cwd = here, send = r.io.send, system = Prompt.build(here, Prompt.contexts(here),
      { commands = commands, loads = modules, github = if github ~= nil then github.prefix else nil end,
        terminals = if hosted ~= nil then hosted.brief else nil end,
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
Session.WARM_EVERY = Clock.seconds(270)
local WARM_EVERY <const> = Session.WARM_EVERY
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

--- Waits up to `ns` (on `clock`) for a line with `waits` ([`Base.Io`]'s `wait`), asking `cut` once a second where
--- given: "" once a line or the end of input is there, `cut`'s line once it gives one, nil where the time passed.
function Session.pause(waits: function(ns: integer): boolean, clock: function(): integer, ns: integer,
                       cut?: function(): string?): string?
  if cut == nil then return if waits(ns) then "" else nil end end
  local deadline = clock() + ns
  while true do
    local left = deadline - clock()
    if left <= 0 then return nil end
    if waits(math.min(left, Clock.seconds(1))) then return "" end
    local line = cut()
    if line ~= nil then return line end
  end
end

--- The next line `r` reads, `prompt` shown first, keeping `s`'s cache
--- warm while it waits, for at most `keep` nanoseconds: nil at the
--- input's end. Each warm request is told to `on`. Where `cut` is given
--- (and `r` can wait), it is asked about once a second while nothing is
--- typed: a line it returns is returned in place of one typed.
function Session.next_line(r: Run, s: Agent.Session, name: string, prompt: string, keep: integer,
                           on?: function(event: Agent.Event), cut?: function(): string?): string?
  local waits = r.io.wait
  if waits == nil then return r.io.read_line(prompt) end
  local clock = r.io.now or Clock.now_ns
  local cut_line: string? = nil
  local function pause(ns: integer): boolean
    local came = Session.pause(waits, clock, ns, cut)
    if came ~= nil and came ~= "" then cut_line = came end
    return came ~= nil
  end
  local sent = s.sent_ns
  local shown = r.io.tty()
  if sent ~= nil and keep > 0 then
    local idle = clock()
    -- When the next warm request is due, on `clock`: the last request was
    -- sent `Clock.now_ns() - sent` ago.
    local due = idle + WARM_EVERY - (Clock.now_ns() - sent)
    if shown then local _, _ = put(prompt) end
    while true do
      local now = clock()
      if now - idle >= keep then break end
      if due > now then
        if pause(math.min(due, idle + keep) - now) then break end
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
  elseif cut == nil then
    return r.io.read_line(prompt)
  elseif shown then
    local _, _ = put(prompt)
  end
  if cut ~= nil then
    while cut_line == nil and not pause(Clock.minutes(60)) do end
  end
  if cut_line ~= nil then return cut_line end
  return r.io.read_line("")
end

function Session.with_session(r: Run, name: string, got: Flags.Parsed, go: function(s: Agent.Session): integer,
                              newest?: boolean, host?: Session.Host): integer
  local db, why = store(r)
  if db == nil then
    r.complain(name .. ": " .. why)
    return FAILED
  end
  -- ask and chat go on with the newest session here unless told not to.
  local opened, session_why = session(r, got, db, newest == true, name == "ask" or name == "chat", host)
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
