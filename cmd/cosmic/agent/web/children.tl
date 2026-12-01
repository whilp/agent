--- The child sessions of a server: each its own rpc process, started, woken, told, reconfigured and stopped here;
--- the `spawn` and `tell` lines of any session of the tree; and the answers to proposals. Serve lends it what it
--- needs of the page's side ([`Children.Deps`]) and gets the pool back ([`Children.Pool`]).

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Config = require("cosmic.agent.config")
local Events = require("cmd.cosmic.agent.web.events")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Stream = require("cosmic.stream")
local type Sessions = require("cosmic.agent.sessions")

local record Children
  record Feed
    --- Takes one line of the child's standard output.
    feed: function(line: string)
    --- Tells the page that the child ended, and with what text.
    finish: function(why: string)
    --- The child's session id, 0 until it names it.
    session: function(): integer
  end

  --- What the pool uses of the server's page side (its built server's).
  record Host
    lane: function(send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Children.Feed
    root: function(): integer
    meta_of: function(id: integer): integer
    busy_of: function(id: integer): boolean
    feed: function(line: string)
    feed_of: function(id: integer, line: string)
  end

  --- What the server lends the pool.
  record Deps
    --- The words that start a child session's rpc process; nil where the server starts none.
    command?: {string}
    say: function(line: string)
    events?: Events.Store
    --- The page side, once it is made; whether the server is stopping.
    host: function(): Children.Host?
    over: function(): boolean
    --- Passes one line to the root's process; asks for a restart (a proposal's).
    send_root: function(line: string): boolean, string
    restart: function(tool?: string): string?, string
    --- The kept configs and proposals, and new projects (the server's library's), where the server keeps them.
    config?: function(id: integer): Config.Settings?, string
    set_config?: function(id: integer, config: Config.Settings): boolean, string
    proposal?: function(id: integer): Sessions.Proposal?, string
    resolve?: function(id: integer, status: string, note: string): boolean, string
    new_project?: function(name: string): integer?, string
  end

  --- The child sessions, as the server drives them.
  record Pool
    --- Starts a sibling of meta session `parent` with `task` as its first prompt, or wakes session `id`.
    start: function(task: string, parent: integer, id?: integer, with?: Config.Settings, project?: integer): integer?, string
    spawn: function(task: string, parent: integer, with?: Config.Settings): integer?, string
    reconfigure: function(id: integer, diff: Config.Settings): {string}?, string
    decide: function(id: integer, approve: boolean): boolean, string
    --- Takes a line of any session of the tree: a `spawn` or `tell` is acted on, in a task of its own.
    hand_on: function(line: string)
    --- Closes each child's input, so it ends; `stop` also lets each go.
    close: function()
    stop: function()
  end

  --- One session's rpc process, the root's or a child's: its lines in and out.
  record Process
    --- Passes one line to its input: false and why where it has ended or the write failed.
    send: function(line: string): boolean, string
    --- Closes its input, so it ends once its turn does (the session sleeps).
    close: function()
    --- Closes its input and lets it go.
    stop: function()
    --- Gives each line of its output to `each` until it ends ([`Children.read_out`]), then marks it ended.
    pump: function(each: function(line: string), done?: function()): string, Child.Result?, string
    --- Whether its output has ended.
    ended: function(): boolean
  end

  --- How long a child session has to name its session.
  START_NS: integer
end

Children.START_NS = 30 * 1000 * 1000 * 1000

local META_ROLE <const> = "meta"
local DRAIN_STEP_NS <const> = 100 * 1000 * 1000
--- The longest line a child's output may have.
local MAX_LINE <const> = 4 * 1024 * 1024

--- The `type` of a JSON line, or "".
function Children.kind_of(line: string): string
  local object, _ = Json.decode_object(line)
  local kind = if object ~= nil then object["type"] else nil end
  return if kind is string then kind else "" end
end

--- Gives each line of `running`'s standard output to `each` until it ends, then waits for it: how it ended,
--- in words for the page, its result, and why the read was cut ("" where it was not). A line past the most
--- the read holds ends it with the rest unread, and a child left writing to a pipe nobody reads never ends:
--- such a child is stopped first. `done`, where given, is called as the output ends, before the wait.
function Children.read_out(running: Child.Handle, each: function(line: string), done?: function()): string, Child.Result?, string
  local lines = Stream.lines(assert(running.stdout_stream), MAX_LINE)
  for line in lines:each() do
    each(line)
  end
  if done ~= nil then done() end
  local cut = lines:failure()
  if cut ~= "" then local _, _ = running:stop() end
  local result = running:wait()
  local ended = if result ~= nil then ("the rpc process ended, code " .. tostring(result.code)) else "the rpc process ended" end
  return (if cut ~= "" then ("its output stopped: " .. cut .. "; " .. ended) else ended end), result, cut
end

--- Starts the rpc process `argv` with its input and output streamed: nil and why where it does not start.
function Children.process(argv: {string}): Children.Process?, string
  local started, start_why = Child.start(argv, { timeout_ns = Child.FOREVER, stdin = "stream", stdout = "stream" })
  if started == nil then return nil, tostring(start_why) end
  local running = started
  local gone = false
  local function close()
    local stdin = running.stdin_stream
    if stdin ~= nil then local _, _ = stdin:close() end
  end
  return {
    send = function(line: string): boolean, string
      if gone then return false, "its process ended" end
      local ok, trouble = assert(running.stdin_stream):write(line .. "\n")
      if ok == nil then return false, tostring(trouble) end
      return true, ""
    end,
    close = close,
    stop = function()
      close()
      local _, _ = running:close()
    end,
    pump = function(each: function(line: string), done?: function()): string, Child.Result?, string
      local why, result, cut = Children.read_out(running, each, done)
      gone = true
      return why, result, cut
    end,
    ended = function(): boolean return gone end,
  }, ""
end

--- The pool over `d`.
function Children.new(d: Children.Deps): Children.Pool
  local say, send_root = d.say, d.send_root
  -- Set below: where each session's lines go once its pump has read them.
  local hand_on: function(line: string) = function(_line: string) end

  -- The child sessions started, each its own rpc child: they end with the server.
  local children: mut {Children.Process} = {}

  --- The send of each live child session, by its id: where a `tell` of the root goes.
  local tells: mut {integer: function(line: string): boolean, string} = {}
  --- What ends the process of each live child session, by its id: the session sleeps.
  local sleepers: mut {integer: function()} = {}
  --- A child's report, to the root.
  local function report(text: string)
    local ok, trouble = send_root(assert(Json.encode({ type = "prompt", text = text })))
    if not ok then say("serve: a child's report did not reach the root: " .. trouble) end
  end

  --- The pump of a session's lines to its lane, until it ends; the server stays.
  local function child_pump(running: Children.Process, lane: Children.Feed)
    local why, _, _ = running.pump(function(line: string)
      Events.guarded(d.events, "child line", lane.session(), function()
        lane.feed(line)
        hand_on(line)
      end)
    end, function() tells[lane.session()] = nil end)
    Events.note(d.events, "rpc", "child_exit", nil, lane.session(), { why = why })
    lane.finish(why)
  end

  -- A server that starts again (a restart, in place or by its supervisor) leaves its sessions asleep: each starts again when a
  -- session tells it something or its page opens, so no idle session holds memory.
  --- Starts a sibling of meta session `parent` (0: the first) with `task` as its first prompt ("" for none): a new one,
  --- in that meta session's project, or session `id` where given (one a session made, or one that ended), under its
  --- own project's meta session. A session whose config's role is the meta session's is one: a new one is made in
  --- `project`. Its id, or nil and why.
  local function start_child(task: string, parent: integer, id?: integer, with?: Config.Settings, project?: integer): integer?, string
    local built = d.host()
    local child_command = d.command
    if built == nil or d.over() then return nil, "the server is stopping" end
    if child_command == nil then return nil, "this server starts no child session" end
    -- The config kept for the session, and what this start adds, hold in place of the root's flags.
    local config: Config.Settings = {}
    local lookup = d.config
    if id ~= nil and lookup ~= nil then
      local kept, kept_why = lookup(id)
      if kept == nil then return nil, kept_why end
      config = kept
    end
    if with ~= nil then config = Config.merge(config, with) end
    local words: mut {string} = {}
    for _, word in ipairs(child_command) do
      if id == nil or word ~= "--new" then words[#words + 1] = word end
    end
    local argv: mut {string} = {}
    for _, word in ipairs(Config.apply(words, config)) do
      argv[#argv + 1] = word
    end
    if id ~= nil then
      argv[#argv + 1] = "--session"
      argv[#argv + 1] = tostring(id)
    end
    if config.role == META_ROLE then
      -- A project's meta session: it starts, tells and configures its project's sessions.
      argv[#argv + 1] = "--children"
      if id == nil and project ~= nil then
        argv[#argv + 1] = "--project"
        argv[#argv + 1] = tostring(project)
      end
    else
      -- A sibling of its project's meta session: it may start sessions, tell them things, and name itself, and asks
      -- the meta session for a config.
      local under = if id ~= nil then built.meta_of(id) else parent end
      if under == 0 then under = built.root() end
      if under ~= 0 then
        argv[#argv + 1] = "--root"
        argv[#argv + 1] = tostring(under)
      end
    end
    local running, why = Children.process(argv)
    if running == nil then return nil, why end
    -- An ended process is let go of at the next start, so the list holds the live ones.
    local live: mut {Children.Process} = {}
    for _, one in ipairs(children) do
      if not one.ended() then live[#live + 1] = one end
    end
    live[#live + 1] = running
    children = live
    local send, sleep = running.send, running.close
    local lane = built.lane(send, parent, task, sleep)
    Poll.spawn(function() child_pump(running, lane) end)
    -- Its first event names its session, which is the page's address of it.
    local waited = 0
    while lane.session() == 0 and not running.ended() do
      if waited >= Children.START_NS then return nil, "it named no session in time" end
      local _, _ = Clock.sleep(DRAIN_STEP_NS)
      waited = waited + DRAIN_STEP_NS
    end
    if lane.session() == 0 then return nil, "its process ended before it started" end
    Events.note(d.events, "rpc", "child_start", waited / 1e6, lane.session(), { woke = id ~= nil })
    tells[lane.session()] = send
    sleepers[lane.session()] = sleep
    -- What a start asked is kept with the session, so the next start holds it too.
    local keep = d.set_config
    if with ~= nil and keep ~= nil then
      local kept, kept_why = keep(lane.session(), config)
      if not kept then
        say("serve: the config of #" .. tostring(lane.session()) .. " was not kept: " .. kept_why)
      end
    end
    if task ~= "" then
      local ok, trouble = send(assert(Json.encode({ type = "prompt", text = task })))
      if not ok then return nil, "its first prompt: " .. trouble end
    end
    return lane.session(), ""
  end

  local function spawn(task: string, parent: integer, with?: Config.Settings): integer?, string
    return start_child(task, parent, nil, with)
  end

  --- Changes child session `id`'s config by `diff`: what it changed, as [`Config.describe`] says, and why not. A model
  --- or effort change goes to the live session as a command; a change to a held field ends its process and starts it
  --- again (the caller sees that the turn is over), which runs under the new flags.
  local function reconfigure(id: integer, diff: Config.Settings): {string}?, string
    local lookup, keep = d.config, d.set_config
    if lookup == nil or keep == nil then return nil, "this server keeps no config" end
    local was, was_why = lookup(id)
    if was == nil then return nil, was_why end
    local want = Config.merge(was, diff)
    local ok, bad = Config.check(want)
    if not ok then return nil, bad end
    local lines = Config.describe(was, diff)
    local stored, stored_why = keep(id, want)
    if not stored then return nil, stored_why end
    local send = tells[id]
    if send == nil then return lines, "" end
    if Config.restarts(was, diff) then
      local sleep = sleepers[id]
      if sleep ~= nil then sleep() end
      local waited = 0
      while tells[id] ~= nil and waited < Children.START_NS do
        local _, _ = Clock.sleep(DRAIN_STEP_NS)
        waited = waited + DRAIN_STEP_NS
      end
      if tells[id] ~= nil then return nil, "its process did not end" end
      local owner = d.host()
      local parent = if owner ~= nil then owner.root() else 0 end
      local _, why = start_child("", parent, id)
      if why ~= "" then return nil, why end
      return lines, ""
    end
    local model, effort = diff.model, diff.effort
    if model ~= nil and model ~= was.model then
      local _, _ = send(assert(Json.encode({ type = "model", text = model })))
    end
    if effort ~= nil and effort ~= was.effort then
      local _, _ = send(assert(Json.encode({ type = "effort", text = effort })))
    end
    return lines, ""
  end

  --- What a `spawn` or `tell` event of a session of the tree asks: a child of the root started, or a prompt sent
  --- to the root or a child, which begins "[from #<ref>]" ("[from #web/2]") to name the session that sent it.
  local function asked(line: string)
    local object, _ = Json.decode_object(line)
    if object == nil then return end
    local kind, given, sender = object["type"], object["id"], object["from"]
    local said = if object["task"] ~= nil then object["task"] else object["text"] end
    local id = if given is number then math.tointeger(given) else nil end
    local from = if sender is number then math.tointeger(sender) else nil end
    if id == nil or not (said is string) then return end
    local text = said
    -- The sender by its ref ("[from #web/2]"); "#" keeps the message's kind `from` (sessions.db's messages.kind).
    local from_ref = object["from_ref"]
    local sender_name = if from_ref is string and from_ref ~= "" then from_ref elseif from ~= nil then tostring(from) else "?" end
    if kind == "tell" and from ~= nil then text = "[from #" .. sender_name .. "] " .. said end
    local b = d.host()
    if b == nil then return end
    local parent = b.root()
    if kind == "tell" and id == parent then
      local ok, trouble = send_root(assert(Json.encode({ type = "prompt", text = text })))
      if not ok then
        say("serve: a message from #" .. tostring(from or 0) .. " did not reach the root: " .. trouble)
      end
      return
    end
    if kind == "spawn" then
      local _, why = start_child(text, parent, id)
      if why ~= "" then report("[child #" .. tostring(id) .. "] did not start: " .. why) end
      return
    end
    local send = tells[id]
    if send == nil then
      -- A child that ended (or a server that started again) is started again, and the prompt is its first.
      local _, why = start_child(text, parent, id)
      if why ~= "" then report("[child #" .. tostring(id) .. "] did not start again: " .. why) end
      return
    end
    local ok, trouble = send(assert(Json.encode({ type = "prompt", text = text })))
    if not ok then report("[child #" .. tostring(id) .. "] was not told: " .. trouble) end
  end

  --- Answers proposal `id`: approved, it does what it asks; the meta session that asked is told, and the card in
  --- its log answers.
  local function decide(id: integer, approve: boolean): boolean, string
    local get, resolve = d.proposal, d.resolve
    local owner = d.host()
    if get == nil or resolve == nil or owner == nil then
      return false, "this server keeps no proposal"
    end
    local one, one_why = get(id)
    if one == nil then return false, one_why end
    if one.status ~= "pending" then
      return false, "proposal " .. tostring(id) .. " is " .. one.status
    end
    local diff, diff_why = Config.decode(one.config)
    if diff == nil then return false, diff_why end
    local status, note = "denied", ""
    if approve then
      status = "approved"
      local target = one.target
      if one.kind == "change" and target ~= nil then
        local lookup = d.config
        local was: Config.Settings = {}
        if lookup ~= nil then
          local kept, _ = lookup(target)
          if kept ~= nil then was = kept end
        end
        if Config.restarts(was, diff) and owner.busy_of(target) then
          return false, "session #" .. tostring(target) .. " is working: approve once its turn ends"
        end
        local lines, why = reconfigure(target, diff)
        if lines == nil then
          status, note = "failed", why
        else
          note = table.concat(lines, "; ")
        end
      elseif one.kind == "restart" then
        -- The request is left now; the watcher ends the turns first, and this answer's own with them.
        local done, why = d.restart(one.task)
        if done ~= nil then note = done else status, note = "failed", why end
      elseif one.kind == "project" then
        -- A project, and its meta session, which starts at once so its page is there.
        local make = d.new_project
        local p, why: integer?, string = nil, "this server makes no project"
        if make ~= nil then p, why = make(one.task) end
        if p == nil then
          status, note = "failed", why
        else
          local meta, meta_why = start_child("", 0, nil, { role = META_ROLE }, p)
          note = "made project " .. tostring(p) ..
            (if meta ~= nil then ", its meta session #" .. tostring(meta) else "; its meta session did not start: " .. meta_why end)
        end
      else
        -- In the project of the meta session that asked.
        local started, why = start_child(one.task, one.session, nil, diff)
        if started == nil then
          status, note = "failed", why
        else
          note = "started #" .. tostring(started)
        end
      end
    end
    local done, done_why = resolve(id, status, note)
    if not done then return false, done_why end
    -- The meta session that asked is told, and the card in its log answers: the root's, or another project's.
    local line = Json.encode({ type = "proposal", id = id, status = status, note = note })
    local answer = "[proposal #" .. tostring(id) .. "] " .. status .. (if note ~= "" then ": " .. note else "" end)
    local asker = tells[one.session]
    if one.session ~= owner.root() and asker ~= nil then
      if line ~= nil then owner.feed_of(one.session, line) end
      local _, _ = asker(assert(Json.encode({ type = "prompt", text = answer })))
    elseif one.session ~= owner.root() then
      -- Another project's meta session that went to sleep since it asked: it starts again with the answer as its first
      -- prompt, as a `tell` to it would, not the root's (whose log has no such card).
      local _, why = start_child(answer, 0, one.session)
      if why ~= "" then
        say("serve: the answer to proposal #" .. tostring(id) .. " did not reach #" .. tostring(one.session) .. ": " .. why)
      end
    else
      if line ~= nil then owner.feed(line) end
      report(answer)
    end
    return true, ""
  end

  --- Passes a `spawn` or `tell` line of any session of the tree to `asked`, in a task of its own.
  hand_on = function(line: string)
    if line:find('"spawn"', 1, true) == nil and line:find('"tell"', 1, true) == nil then return end
    local kind = Children.kind_of(line)
    if kind == "spawn" or kind == "tell" then
      Poll.spawn(function() Events.guarded(d.events, kind, nil, function() asked(line) end) end)
    end
  end

  return {
    start = start_child, spawn = spawn, reconfigure = reconfigure, decide = decide, hand_on = hand_on,
    close = function()
      for _, one in ipairs(children) do
        one.close()
      end
    end,
    stop = function()
      for _, one in ipairs(children) do
        one.stop()
      end
    end,
  }
end

return Children
