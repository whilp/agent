--- `cosmic agent rpc`, the session another program runs, and the subcommands that only read: sessions, show,
--- prompt, policy, and the worker.

local Agent = require("cosmic.agent")
local Base = require("cmd.cosmic.agent.base")
local Calls = require("cosmic.agent.calls")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Config = require("cosmic.agent.config")
local Failure = require("cosmic.failure")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Number = require("cosmic.number")
local Policy = require("cosmic.agent.policy")
local Proc = require("cosmic.proc")
local Prompt = require("cosmic.agent.prompt")
local Protocol = require("cosmic.agent.protocol")
local Sandbox = require("cosmic.sandbox")
local Session = require("cmd.cosmic.agent.session")
local Sessions = require("cosmic.agent.sessions")
local Show = require("cosmic.agent.show")
local Sqlite = require("cosmic.sqlite")
local Verb = require("cmd.cosmic.help.agent")
local Worker = require("cosmic.agent.worker")

local record Rpc
end

local type Run = Base.Run
local OK = Base.OK
local FAILED = Base.FAILED
local REFUSED = Base.REFUSED
local tokens = Base.tokens
local cwd = Base.cwd
local store = Base.store
local modules_of = Base.modules_of
local sandbox_home = Base.sandbox_home
local policy_of = Base.policy_of
local type Go = Session.Go
local warm_for = Session.warm_for
local next_line = Session.next_line
local with_session = Session.with_session
local emit = Session.emit
local emit_end = Session.emit_end
local turn = Session.turn
local resuming = Session.resuming
local prompting = Session.prompting
local pictures_of = Session.pictures_of
local switch = Session.switch
local name_session = Session.name_session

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

--- What serves the "sessions" calls ([`Calls.of`]) of session `s` of serve's tree, `root` its meta session where it
--- is not that one: each call's arguments checked by the call table, then its handler.
local function children(r: Run, s: Agent.Session, root?: integer):
    function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  local db, own = s.db, s.id
  if db == nil or own == nil then
    return function(name: string, _: {string: Json.Value}): (Json.Value) | (nil, Failure)
      return nil, Failure.new(name .. ": this session is kept nowhere")
    end
  end
  --- The session `a`'s id names, of this project: nil and why where it names none, or one of another project.
  local function of_project(a: Calls.Args): integer?, string
    local what = a.call.name
    local id, id_why = session_of(db, Calls.value(a, "id"))
    if id == nil then return nil, what .. ": " .. id_why end
    local theirs, _ = Sessions.project(db, id)
    local mine, _ = Sessions.project(db, own)
    if theirs == nil then return nil, what .. ": no session " .. tostring(id) end
    if theirs ~= mine then
      return nil, what .. ": " .. ref_of(db, id) .. " is in another project"
    end
    return id, ""
  end
  --- Whether session `id` is its project's meta session.
  local function is_meta(id: integer): boolean
    local p, _ = Sessions.project(db, id)
    local meta, _ = Sessions.meta(db, s.cwd, p)
    return meta == id
  end
  --- Refused where this is not a meta session, which alone does `what`.
  local function meta_only(name: string, what: string): Failure?
    if root == nil then return nil end
    return Failure.new(name .. ": only a meta session (" .. ref_of(db, root) .. ") " .. what)
  end
  --- The project `a`'s id names (its key or id), or why none.
  local function project_of(a: Calls.Args): (integer) | (nil, Failure)
    local given = Calls.value(a, "id")
    local p = if given is number then math.tointeger(given) else nil end
    if given is string then
      local found, _ = Sessions.find_project(db, given)
      p = found
    end
    if p == nil then
      return nil, Failure.new(a.call.name .. ": the call names no project (its key or id)")
    end
    return p
  end
  local function squeezed(text: string): string
    return text:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
  end
  --- A session of this project pinned to the top of its list (serve keeps the pins), or archived. Its meta session
  --- is pinned always, and never archived.
  local function pin_or_archive(a: Calls.Args): (Json.Value) | (nil, Failure)
    local name = a.call.name
    local id, bad = of_project(a)
    if id == nil then return nil, Failure.new(bad) end
    local on = Calls.boolean(a, "on") ~= false
    if is_meta(id) then
      return nil, Failure.new(name .. ": " .. ref_of(db, id) .. " is the project's meta session, pinned always and never archived")
    end
    if name == "session.archive" then
      if id == own then return nil, Failure.new("session.archive: that is this session") end
      local ok, why = Sessions.archive(db, id, on)
      if not ok then return nil, Failure.new("session.archive: " .. why) end
    end
    emit(r, { type = if name == "session.pin" then "pin" else "archive" end, id = id, on = on })
    return { id = id, ref = ref_of(db, id), on = on }
  end
  --- Only the meta session asks for a config: another tells it what it needs, and it asks the person.
  local function propose_config(a: Calls.Args): (Json.Value) | (nil, Failure)
    local name = a.call.name
    local refused = meta_only(name, "asks for a config")
    if refused ~= nil then return nil, refused end
    local asked = Calls.maybe_text(a, "reason") or ""
    local encoded, encode_why = Json.encode(Calls.object(a, "config") or {})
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
      local named, named_why = session_of(db, Calls.value(a, "id"))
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
      task = Calls.text(a, "task")
    end
    local kind: Protocol.ProposalKind = if target ~= nil then "change" else "new" end
    local made, made_why = Sessions.propose(db, own, kind, target, task, text, asked, now)
    if made == nil then return nil, Failure.new(name .. ": " .. made_why) end
    emit(r, { type = "propose", id = made, kind = kind, target = target or 0, task = task, reason = asked,
      lines = Config.describe(was, diff), wider = Config.widens(was, Config.merge(was, diff)) })
    return { id = made, status = "pending" }
  end
  local handlers: {string: Calls.Handler} = {
    ["session.rename"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local given = Calls.text(a, "name")
      -- This session, or another of this project (`id`).
      local target = own
      if Calls.value(a, "id") ~= nil then
        local id, bad = of_project(a)
        if id == nil then return nil, Failure.new(bad) end
        target = id
      end
      local ok, why = Sessions.rename(db, target, given)
      if not ok then return nil, Failure.new("session.rename: " .. why) end
      emit(r, { type = "name", id = target, name = squeezed(given) })
      return true
    end,
    ["session.pin"] = pin_or_archive,
    ["session.archive"] = pin_or_archive,
    ["project.rename"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local refused = meta_only("project.rename", "renames or archives a project")
      if refused ~= nil then return nil, refused end
      local p, bad = project_of(a)
      if p == nil then return nil, bad end
      local wanted = Calls.text(a, "name")
      local ok, why = Sessions.rename_project(db, p, wanted)
      if not ok then return nil, Failure.new("project.rename: " .. why) end
      emit(r, { type = "project", id = p, name = squeezed(wanted) })
      return { id = p }
    end,
    ["project.archive"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local refused = meta_only("project.archive", "renames or archives a project")
      if refused ~= nil then return nil, refused end
      local p, bad = project_of(a)
      if p == nil then return nil, bad end
      local on = Calls.boolean(a, "on") ~= false
      local ok, why = Sessions.archive_project(db, p, on)
      if not ok then return nil, Failure.new("project.archive: " .. why) end
      emit(r, { type = "project", id = p, on = on })
      return { id = p, on = on }
    end,
    -- Any session of serve's may ask; the person decides, and serve restarts once its turns end.
    ["serve.restart"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local asked = Calls.maybe_text(a, "reason") or ""
      local tool = Calls.maybe_text(a, "tool")
      -- A tool to restart on (the checkout's own, built): an absolute path to a file that is there now.
      local onto = ""
      if tool == "overlay" then
        -- The checkout's changed .tl files over the tool that runs: serve checks they compile as it is approved.
        onto = "overlay"
      elseif tool ~= nil and tool ~= "" then
        if tool:sub(1, 1) ~= "/" then
          return nil, Failure.new("serve.restart: the tool is an absolute path, or \"overlay\"")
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
        lines = {}, wider = {} })
      return { id = made, status = "pending" }
    end,
    -- A meta session's: the person makes a project.
    ["project.propose"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local refused = meta_only("project.propose", "asks for a project or tells one")
      if refused ~= nil then return nil, refused end
      local trimmed = squeezed(Calls.text(a, "name"))
      local same, _ = Sessions.find_project(db, trimmed)
      if same ~= nil then
        return nil, Failure.new("project.propose: there is a project " .. trimmed .. " already (" .. tostring(same) .. ")")
      end
      local asked = Calls.maybe_text(a, "reason") or ""
      local made, made_why = Sessions.propose(db, own, "project", nil, trimmed, "{}", asked, Clock.now_ns() // Clock.seconds(1))
      if made == nil then return nil, Failure.new("project.propose: " .. made_why) end
      emit(r, { type = "propose", id = made, kind = "project", target = 0, task = trimmed, reason = asked,
        lines = {}, wider = {} })
      return { id = made, status = "pending" }
    end,
    -- One project's meta session tells another's.
    ["project.send"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local refused = meta_only("project.send", "asks for a project or tells one")
      if refused ~= nil then return nil, refused end
      local p, bad = project_of(a)
      if p == nil then return nil, bad end
      local ours, _ = Sessions.project(db, own)
      if p == ours then
        return nil, Failure.new("project.send: that is this project: Host.session_send tells its sessions")
      end
      local meta, meta_why = Sessions.meta(db, s.cwd, p)
      if meta == nil then
        return nil, Failure.new("project.send: " .. (if meta_why ~= "" then meta_why else "project " .. tostring(p) .. " has no meta session" end))
      end
      emit(r, { type = "tell", id = meta, from = own, from_ref = ref_of(db, own), text = Calls.text(a, "text") })
      return { id = meta }
    end,
    ["session.configure"] = propose_config,
    ["session.propose"] = propose_config,
    ["session.start"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      -- A sibling, in this session's project: no session is another's child.
      local own_project, _ = Sessions.project(db, own)
      local id, why = Sessions.start(db, s.cwd, s.model, Clock.now_ns() // Clock.seconds(1), nil, own_project)
      if id == nil then return nil, Failure.new("session.start: " .. why) end
      emit(r, { type = "spawn", id = id, task = Calls.text(a, "task") })
      return { id = id, ref = ref_of(db, id) }
    end,
    ["session.send"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local id, id_why = session_of(db, Calls.value(a, "id"))
      if id == nil then return nil, Failure.new("session.send: " .. id_why) end
      if id == own then return nil, Failure.new("session.send: that is this session") end
      -- A project's sessions talk among themselves alone.
      local rows, why = db:rows([[SELECT 1 FROM sessions WHERE id = ?1 AND cwd = ?2
        AND project = (SELECT project FROM sessions WHERE id = ?3)]], { { integer = id }, { text = s.cwd }, { integer = own } })
      if rows == nil then return nil, Failure.new("session.send: " .. tostring(why)) end
      if rows[1] == nil then
        return nil, Failure.new("session.send: no session " .. ref_of(db, id) .. " in this project")
      end
      emit(r, { type = "tell", id = id, from = own, from_ref = ref_of(db, own), text = Calls.text(a, "text") })
      return true
    end,
  }
  return Calls.serve(handlers)
end

function Rpc.rpc(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("rpc: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "rpc" }))
    return REFUSED
  end
  local keep, keep_why = warm_for(got)
  if keep == nil then
    r.complain("rpc: " .. keep_why)
    return REFUSED
  end
  local events = Show.json(r.io.out)
  return with_session(r, "rpc", got, function(s: Agent.Session): integer
    local queue: mut {Protocol.Command} = {}
    local steers: mut {string} = {}
    local stopping = false
    local function command(line: string): Protocol.Command?
      if line:match("^%s*$") then return nil end
      local c, bad = Protocol.decode_command(line)
      if c == nil then emit(r, { type = "error", error = bad }) end
      return c
    end
    -- Commands that come while a turn runs: steer and abort act on it, the rest wait.
    local function poll(): boolean
      while true do
        local line = r.io.typed()
        if line == nil then return stopping end
        local c = command(line)
        local text = if c ~= nil then c.text else nil end
        if c ~= nil and c.type == "steer" and text ~= nil and c.images == nil then
          steers[#steers + 1] = text
        elseif c ~= nil and c.type == "abort" then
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
        return REFUSED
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
        if line == nil then return OK end
        c = command(line)
      end
      if c ~= nil then
        local kind: string = c.type
        local text = c.text
        local go: Go? = nil
        local pictures, bad_images = pictures_of(c.images)
        local said = text or ""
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
        if kind == "model" and text ~= nil then
          -- Between turns: the next one goes to the model named.
          local ok, why = switch(r, s, text)
          if ok then
            emit(r, { type = "model", model = s.model })
          else
            emit(r, { type = "error", error = why })
          end
        elseif kind == "effort" and text ~= nil then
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
            local again: Protocol.Command = { type = "prompt", text = t }
            table.insert(queue, i, again)
          end
          for i = #steers, 1, -1 do
            table.remove(steers, i)
          end
        end
      end
    end
  end)
end

function Rpc.sessions(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("sessions: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "sessions" }))
    return REFUSED
  end
  local db, why = store(r)
  if db == nil then
    r.complain("sessions: " .. why)
    return FAILED
  end
  local list, list_why = Sessions.list(db, cwd(r), 20)
  local _, _ = db:close()
  if list == nil then
    r.complain("sessions: " .. list_why)
    return FAILED
  end
  if #list == 0 then
    r.io.err("sessions: none in " .. cwd(r))
    return OK
  end
  r.io.out(string.format("%4s  %-19s  %-17s  %4s  %7s  %7s  %s", "id", "started", "model", "msgs", "context", "cost",
    "first prompt"))
  for _, e in ipairs(list) do
    r.io.out(string.format("%4d  %-19s  %-17s  %4d  %7s  %7s  %s", e.id, e.started, e.model, e.messages,
      tokens(e.context), string.format("$%.3f", e.cost),
      Show.brief(if e.name ~= nil then "[" .. e.name .. "] " .. e.first else e.first end)))
  end
  return OK
end

--- `cosmic agent show`: a kept session as Markdown, the newest in this directory or the one `--session` names.
function Rpc.show(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("show: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "show" }))
    return REFUSED
  end
  local id: integer? = nil
  local given = got.values["--session"]
  if given ~= nil then
    local n, _ = Number.integer(given)
    if n == nil then
      r.complain("show: --session takes a session's id")
      return REFUSED
    end
    id = n
  end
  local db, why = store(r)
  if db == nil then
    r.complain("show: " .. why)
    return FAILED
  end
  if id == nil then
    local latest, latest_why = Sessions.latest(db, cwd(r))
    if latest == nil then
      local _, _ = db:close()
      r.complain("show: " .. (if latest_why == "" then "no session in " .. cwd(r) else latest_why end))
      return FAILED
    end
    id = latest
  end
  local history, read_why = Sessions.read(db, id)
  local _, _ = db:close()
  if history == nil then
    r.complain("show: " .. read_why)
    return FAILED
  end
  r.io.out((Show.session(history, { most_lines = if got.set["--full"] == true then nil else 40 end }):gsub("\n$", "")))
  return OK
end

function Rpc.prompt(r: Run, got: Flags.Parsed): integer
  if #got.words > 0 then
    r.complain("prompt: takes no words; " .. Flags.usage(Verb, "cosmic agent", { "prompt" }))
    return REFUSED
  end
  local here = cwd(r)
  local loads, loads_why = modules_of(got)
  if loads == nil and loads_why ~= "" then
    r.complain("prompt: " .. loads_why)
    return REFUSED
  end
  -- The system prompt, then the working directory that follows it.
  r.io.out(Prompt.build(here, Prompt.contexts(here), { commands = got.set["--commands"] == true,
    loads = loads }) .. "\n\n" ..
      Prompt.where(here))
  return OK
end

--- Removes the commands' kept home, made writable first where a tool
--- left it read-only (go's module cache).
local function clear_home(r: Run): integer
  local home = sandbox_home(r)
  if home == nil then return OK end
  local there, _ = Fs.status(home)
  if there == nil or not there.exists then return OK end
  local chmod, _ = Proc.find("chmod")
  local _, _ = Child.run({ chmod or "/bin/chmod", "-R", "u+w", home }, { stdout = "null", stderr = "null",
    timeout_ns = Clock.seconds(60) })
  local removed, why = Fs.remove_tree(home)
  if not removed then
    r.complain("policy: " .. home .. ": " .. tostring(why))
    return FAILED
  end
  r.io.out("removed " .. home)
  return OK
end

function Rpc.policy(r: Run, got: Flags.Parsed): integer
  if got.words[1] == "clear-home" and #got.words == 1 then return clear_home(r) end
  if #got.words > 0 then
    r.complain("policy: takes no words but clear-home; " .. Flags.usage(Verb, "cosmic agent", { "policy" }))
    return REFUSED
  end
  local p, why = policy_of(r, got, cwd(r))
  if p == nil then
    if why ~= "" then
      r.complain("policy: " .. why)
      return REFUSED
    end
    r.io.out("--sandbox off: no sandbox; the tools have your user's rights")
    return OK
  end
  local merged, merged_why = Sandbox.union(p)
  if merged == nil then
    r.complain("policy: " .. tostring(merged_why))
    return FAILED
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
  return OK
end

--- `cosmic agent worker`: the process the `run` tool sends its snippets to, the kit's worker, since it brings the
--- checker.
function Rpc.worker(r: Run, got: Flags.Parsed): integer
  local modules, why = modules_of(got)
  if modules == nil and why ~= "" then
    r.complain("worker: " .. why)
    return REFUSED
  end
  return require("cmd.cosmic.agent.worker").main(modules or Worker.MODULES, r.kit.check)
end

return Rpc
