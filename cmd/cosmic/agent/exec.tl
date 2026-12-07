--- `cosmic agent exec --agent NAME` (or `--program PATH`): an agent that another program reaches (a remote service's
--- session), drawn by a frontend as the bridge's chats are. The program is `cosmic-agent-NAME` on PATH
--- ([`ExecAgents`]), or PATH. Cosmic runs `PATH link` as a child for each link and speaks JSON lines with
--- it (doc/guides/exec-wire.md): the program owns the network, its sign-in and its retries; cosmic owns the chat. It
--- watches the session's events from the last cursor it took, turns each into the chat's messages
--- ([`ExecState.take`]) and writes the view; each line the person types becomes calls of the program
--- ([`ExecState.typed`]). A resumed chat watches from the start, so the program's own record gives the conversation
--- back: no transcript or answers file is kept here.

local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local ChatState = require("cmd.cosmic.agent.chat_state")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local Attach = require("cmd.cosmic.agent.attach")
local ExecAgents = require("cmd.cosmic.agent.exec_agents")
local ExecState = require("cmd.cosmic.agent.exec_state")
local Defaults = require("cmd.cosmic.agent.defaults")
local Flags = require("cosmic.flags")
local Fronts = require("cmd.cosmic.agent.fronts")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Login = require("cmd.cosmic.agent.login")
local Poll = require("cosmic.poll")
local Rand = require("cosmic.rand")
local Stream = require("cosmic.stream")

local type Object = {string: Json.Value}

local record Exec
  --- The wire's version (doc/guides/exec-wire.md): a program's hello names it, or the link is refused.
  WIRE: integer
  --- How long the program has to say its hello, and to answer the link's first call.
  WAIT_NS: integer

  --- Reads `lines` into `each` until their end, until `each` says stop, or until a read is cancelled where `still`
  --- says no more are wanted: nil there, else why it could not. A read a caught signal cut short (Ctrl-C stops the
  --- turn, not the chat) is read again while `still` says yes.
  read_lines: function(lines: Stream.Lines, each: function(line: string): boolean, still: function(): boolean): string?

  --- One session the program keeps, as `PATH sessions` lists it.
  record Session
    id: string
    title: string
    state: string
    updated_at_ms: integer
  end
end

Exec.WIRE = 1
Exec.WAIT_NS = Clock.seconds(30)

local FAILED = Base.FAILED
local REFUSED = Base.REFUSED
local MAX_LINE <const> = 16 * 1024 * 1024
local MOST_STDERR <const> = 20

function Exec.read_lines(lines: Stream.Lines, each: function(line: string): boolean, still: function(): boolean): string?
  while true do
    local line, why = lines:read()
    if line == false then return nil end
    if line == nil then
      if why.kind ~= "cancelled" then return tostring(why) end
      if not still() then return nil end
      local _, _ = Clock.sleep(Clock.seconds(1) // 50)
    elseif not each(line) then
      return nil
    end
  end
end

--- A line of the program's as an object, or nil where it is none.
local function object_of(line: string): Object?
  return Json.object_of((Json.decode(line)))
end

--- `program` as an absolute path, from the chat's working directory.
local function absolute(r: Base.Run, program: string): string
  if program:sub(1, 1) == "/" then return program end
  return Base.cwd(r) .. "/" .. program
end

--- The program's sessions, newest first, from `PATH sessions`, or nil and why: what `--list` prints and `--resume`
--- takes. The program has `wait_ns` to say them, a minute where nil.
function Exec.sessions(r: Base.Run, program: string, wait_ns?: integer): {Exec.Session}?, string
  local done, why = Child.run({ program, "sessions" }, { cwd = Base.cwd(r), stdin = "null", stdout = "capture",
    stderr = "capture", timeout_ns = wait_ns or Clock.seconds(60) })
  if done == nil then return nil, tostring(why) end
  if not done.ok then
    local said = (done.stderr or ""):gsub("%s+$", "")
    return nil, (if said ~= "" then said else "it exited " .. tostring(done.code) end)
  end
  local reply = object_of((done.stdout or ""):match("^%s*(.-)%s*$") or "")
  local list = if reply ~= nil then Json.array_of(reply["sessions"]) else nil end
  if list == nil then return nil, "it printed no {\"sessions\":[...]}" end
  local out: mut {Exec.Session} = {}
  for _, one in ipairs(list) do
    local o = Json.object_of(one) or {}
    local id = Json.string_of(o["id"]) or ""
    if id ~= "" then
      out[#out + 1] = { id = id, title = Json.string_of(o["title"]) or "", state = Json.string_of(o["state"]) or "",
        updated_at_ms = Json.integer_of(o["updated_at_ms"]) or 0 }
    end
  end
  return out, ""
end

--- `cosmic agent exec --agent NAME | --program PATH [--resume id | --key key] [--model m] [--list] [prompt...]`.
function Exec.chat(r: Base.Run, got: Flags.Parsed): integer
  local agent = got.values["--agent"]
  local given = got.values["--program"]
  if (agent == nil) == (given == nil) then
    r.complain("exec: --agent names an agent on PATH (cosmic-agent-NAME), or --program names its program;" ..
        " one of them (doc/guides/exec-wire.md)")
    return REFUSED
  end
  local program: string
  -- How the chat names its program again: by the agent's name where it has one, so a program moved on PATH is
  -- still found.
  local by, by_what: string, string
  if agent ~= nil then
    local found, why = ExecAgents.program(agent)
    if found == nil then
      r.complain("exec: " .. why)
      return REFUSED
    end
    program = absolute(r, found)
    by, by_what = "--agent", agent
  else
    program = absolute(r, given or "")
    by, by_what = "--program", program
  end
  local there, _ = Fs.stat(program)
  if there == nil or there.kind ~= "file" then
    r.complain("exec: no program at " .. program)
    return REFUSED
  end
  if got.set["--list"] == true then
    -- The program's sessions, a line each: what `--resume` takes, its state and its title. No frontend.
    local list, why = Exec.sessions(r, program)
    if list == nil then
      r.complain("exec: listing the sessions: " .. why)
      return FAILED
    end
    for _, one in ipairs(list) do
      r.io.out(one.id .. "  " .. one.state .. "  " .. (if one.title ~= "" then one.title else "(untitled)" end))
    end
    return Base.OK
  end
  -- The chat is known here by a key of its own before the program names its session: the frontend opens with it,
  -- and the session is made on the first link with it as CreateSession's key, which makes one session for each
  -- key. So a chat started again before its session was made still finds the one session.
  local resume = got.values["--resume"]
  local key = got.values["--key"]
  if resume == nil and key == nil then
    local made, why = Rand.uuid()
    if made == nil then
      r.complain("exec: " .. tostring(why))
      return FAILED
    end
    key = made
  end
  local model = got.values["--model"]
  local again_argv: mut {string} = { Base.tool_program(), "agent", "exec", by, by_what }
  if resume ~= nil then
    again_argv[#again_argv + 1] = "--resume"
    again_argv[#again_argv + 1] = resume
  else
    again_argv[#again_argv + 1] = "--key"
    again_argv[#again_argv + 1] = key or ""
    if model ~= nil then
      again_argv[#again_argv + 1] = "--model"
      again_argv[#again_argv + 1] = model
    end
  end
  local view, front_why = Fronts.open(r, again_argv, nil, Kinds.EXEC.app)
  if view == nil then
    r.complain("exec: " .. (if front_why ~= "" then front_why else "no frontend reads this chat" end))
    return REFUSED
  end
  local chat = view
  local here = Base.cwd(r)
  local nonce, _ = Rand.uuid()
  local s = ExecState.new(resume or "", nonce)
  s.model = model
  s.login = function(line: string): string
    return if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
  end
  -- The link's call, where it is up and its program takes Rename: what /rename sends.
  local rename_now: function(title: string)? = nil
  -- The program as a backend of the chat loop: each link is one child, which watches the session until it ends.
  local connect_of = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    local started, start_why = Child.start({ program, "link" }, { timeout_ns = Child.FOREVER, stdin = "stream",
      stdout = "stream", stderr = "stream", cwd = here })
    if started == nil then return nil, "starting " .. program .. ": " .. tostring(start_why) end
    local child = started
    local stderr: mut {string} = {}
    local lines = Stream.lines(assert(child.stdout_stream), MAX_LINE)
    local next_id = 0
    -- The calls sent and not answered, by id: their methods.
    local pending: mut {integer: string} = {}
    local function said(): string
      return if #stderr > 0 then ": " .. table.concat(stderr, "\n") else "" end
    end
    -- Sends a call; its id, or nil where the program cannot take it (the link ends, saying why).
    local function send(method: string, params: Object): integer?
      local stdin = child.stdin_stream
      if io.ending() or stdin == nil then return nil end
      next_id = next_id + 1
      local line, _ = Json.encode({ id = next_id, method = method, params = params })
      local wrote, why = stdin:write((line or "{}") .. "\n")
      if wrote == nil then
        io.fail("writing to " .. program .. ": " .. tostring(why))
        return nil
      end
      pending[next_id] = method
      return next_id
    end
    local function give_up(why: string): (ChatLoop.Link?, string)
      local _, _ = child:stop()
      local _, _ = child:wait(Clock.seconds(1))
      return nil, why .. said()
    end
    -- The hello, then the session: made (once, by the key) where this chat has none yet, else asked for, so one
    -- that is gone says so before any line is typed.
    local hello: Object? = nil
    local reply: Object? = nil
    local read_why: string? = nil
    local method = if s.session == "" then "CreateSession" else "GetSession" end
    local waiting = true
    Poll.run(function()
      local task = Poll.spawn(function()
        read_why = Exec.read_lines(lines, function(line: string): boolean
          local o = object_of(line)
          if o == nil then return true end
          if hello == nil then
            hello = Json.object_of(o["hello"])
            if hello == nil then return true end
            local wire = Json.integer_of((hello or {})["wire"])
            if wire ~= Exec.WIRE then return false end
            local params: mut {string: Json.Value} = if s.session == "" then { key = key or "" } else
              { session_id = s.session } end
            if s.session == "" and model ~= nil then params["model"] = model end
            return send(method, params) ~= nil
          end
          if Json.integer_of(o["id"]) == next_id and (o["result"] ~= nil or o["error"] ~= nil) then
            pending[next_id] = nil
            reply = o
            return false
          end
          return true
        end, function(): boolean return waiting end)
      end)
      local joined, _ = task:join(Exec.WAIT_NS)
      if joined == nil then
        waiting = false
        task:cancel()
      end
    end)
    if hello == nil then
      local why = read_why
      return give_up(program .. " said no hello" .. (if why ~= nil then " (" .. why .. ")" else "" end))
    end
    local wire = Json.integer_of((hello or {})["wire"])
    if wire ~= Exec.WIRE then
      return give_up(program .. " speaks wire " .. tostring(wire) .. ", not " .. tostring(Exec.WIRE))
    end
    local doing = if method == "CreateSession" then "creating a session" else "finding the session" end
    if reply == nil then return give_up(doing .. ": no answer from " .. program) end
    local failure = Json.object_of((reply or {})["error"])
    if failure ~= nil then
      return give_up(doing .. ": " .. (Json.string_of(failure["message"]) or "it failed"))
    end
    local found = Json.object_of((Json.object_of((reply or {})["result"]) or {})["session"]) or {}
    local sid = Json.string_of(found["id"]) or ""
    if sid == "" then return give_up(doing .. ": " .. program .. " named no session") end
    local made = s.session == ""
    s.session = sid
    local title = Json.string_of(found["title"]) or ""
    if title ~= "" and not s.named then s.title, s.named = title, true end
    -- The session is the program's now: the chat starts again by it, so its key need not outlive the program's
    -- memory of keys.
    if made then
      io.again({ Base.tool_program(), "agent", "exec", by, by_what, "--resume", sid })
    end
    local does: mut {string: boolean} = {}
    for _, one in ipairs(Json.array_of((hello or {})["does"]) or {}) do
      local name = Json.string_of(one)
      if name ~= nil then does[name] = true end
    end
    local closed = false
    local watch_id: integer? = nil
    local function watch()
      watch_id = send("Watch", { session_id = sid, after = s.cursor })
    end
    if does["rename"] == true then
      rename_now = function(new_title: string)
        if not closed then send("Rename", { session_id = sid, title = new_title }) end
      end
    end
    local link: ChatLoop.Link = {
      typed = function(line: string): boolean
        local calls = ExecState.typed(s, line, nil, Attach.read)
        io.changed("view")
        for _, call in ipairs(calls) do
          if send(call.method, call.params) == nil then return false end
        end
        return true
      end,
      start = watch,
      -- The program's lines, routed by id: a Watch's events into the state, and each reply to the call it ends.
      pump = function(): string?
        local errors = Poll.spawn(function()
          local stream = assert(child.stderr_stream)
          Exec.read_lines(Stream.lines(stream, MAX_LINE), function(line: string): boolean
            stderr[#stderr + 1] = line
            if #stderr > MOST_STDERR then table.remove(stderr, 1) end
            return true
          end, function(): boolean return not closed end)
        end)
        local refused: string? = nil
        local why = Exec.read_lines(lines, function(line: string): boolean
          local o = object_of(line)
          if o == nil then return true end
          local id = Json.integer_of(o["id"])
          if id == nil then return true end
          local event = Json.object_of(o["event"])
          if event ~= nil then
            if id == watch_id then io.changed(ExecState.take(s, event)) end
            return true
          end
          local what = pending[id]
          pending[id] = nil
          local bad = Json.object_of(o["error"])
          if id == watch_id then
            watch_id = nil
            if bad ~= nil then
              refused = "watching the session: " .. (Json.string_of(bad["message"]) or "it failed")
              return false
            end
            -- The program ended the watch cleanly: watch again, from the last cursor, a second on.
            local _ = Poll.spawn(function()
              local _, _ = Clock.sleep(Clock.seconds(1))
              if not closed then watch() end
            end)
          elseif bad ~= nil and what ~= nil then
            -- Not taken: a prompt goes back off the view; the person may send it again.
            if what == "SendMessage" then ChatState.take_back(s) end
            s.note = what .. " failed: " .. (Json.string_of(bad["message"]) or "")
            io.changed("view")
          end
          return true
        end, function(): boolean return not closed end)
        local _, _ = errors:join(Clock.seconds(1))
        if refused ~= nil then return refused end
        if why ~= nil then return "reading " .. program .. ": " .. why end
        return if closed then nil else program .. " ended" .. said() end
      end,
      close = function(): string?
        closed = true
        rename_now = nil
        local stdin = child.stdin_stream
        if stdin ~= nil then local _, _ = stdin:close() end
        local done = (child:wait(Clock.seconds(5)))
        if done == nil then
          local _, _ = child:stop()
          local _, _ = child:wait(Clock.seconds(1))
        end
        return nil
      end,
    }
    return link, ""
  end
  local b: ChatLoop.Backend = { kind = Kinds.EXEC, state = s, restart_note = "type to watch the session again",
    connect = connect_of, rename = function(title: string)
      local now = rename_now
      if now ~= nil then now(title) end
    end }
  return ChatLoop.run(r, b, chat, again_argv,
    { first = if #got.words > 0 then table.concat(got.words, " ") else nil end })
end

return Exec
