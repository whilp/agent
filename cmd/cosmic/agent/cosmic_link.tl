--- Cosmic's own agent as a backend of the chat loop ([`ChatLoop.Backend`]): the agent runs in this process, so the
--- link is no child or stream but a task that runs each prompt as a turn of the open session ([`Session.turn`]),
--- turning its events into the neutral chat ([`ChatState`]) as a bridge turns Claude Code's lines. A line typed
--- while a turn runs steers it (the session takes it beside the next tool result); one that names files waits for
--- the turn to end. While idle the task keeps the prompt cache warm. The session owns the conversation: the chat's
--- messages follow it, and the title and the summary line are kept in its database.

local Agent = require("cosmic.agent")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local type ChatFiles = require("cmd.cosmic.agent.chat_files")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local ChatState = require("cmd.cosmic.agent.chat_state")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Defaults = require("cmd.cosmic.agent.defaults")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Login = require("cmd.cosmic.agent.login")
local Session = require("cmd.cosmic.agent.session")
local Sessions = require("cosmic.agent.sessions")
local Usage = require("cmd.cosmic.agent.web.usage")

local record CosmicLink
  --- A prompt for a turn of its own: the line as typed (its files read when the turn takes it) and the key it
  --- waits under in the chat; nil `line` resumes the turn the session left unfinished.
  record Queued
    line?: string
    key: string
  end

  --- The chat of cosmic's agent: the neutral chat, and what the link keeps beside it.
  record State is ChatState.Chat
    --- Prompts for the turns after this one, oldest first.
    mut queued: mut {Queued}
    --- Lines that steer the turn under way, as the session takes them ([`Session.turn`]), and their keys.
    mut steers: mut {string}
    mut steer_keys: mut {string}
    --- The key of the prompt the turn under way took, until the session shows it.
    mut taking?: string
    --- Whether the person asked the turn under way to stop.
    mut stop: boolean
    mut next_key: integer
    --- The title and summary line as last kept in the session's database.
    mut kept_title?: string
    mut kept_summary?: string
  end

  --- What [`CosmicLink.backend`] needs beyond the session.
  record Options
    --- How long the cache is kept warm while idle ([`Session.warm_for`]); 0 never.
    keep: integer
    --- The frontend's chat, for one perf line a turn.
    chat?: ChatFiles.Chat
  end
end

local type State = CosmicLink.State

--- The state of a chat on `s`: its messages, with the times its database kept, its name and its summary line.
function CosmicLink.state(s: Agent.Session): State
  local c: State = { messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, state = "idle", context = 0,
    stopping = false, running = false, asked = {}, asked_changed = false, waiting = {}, dropped = 0, named = false,
    naming = false, title_changed = false, summing = false, queued = {}, steers = {}, steer_keys = {}, stop = false,
    next_key = 1 }
  c.model = s.model
  local db, id = s.db, s.id
  local kept_ats: {integer} = {}
  if db ~= nil and id ~= nil then
    local loaded, _ = Sessions.load(db, id)
    if loaded ~= nil then kept_ats = loaded.ats or {} end
    -- A chat going on starts from the context its last request filled, not from empty.
    local last, _ = db:rows("SELECT context FROM requests WHERE session = ?1 AND context > 0 ORDER BY id DESC LIMIT 1",
      { { integer = id } })
    local row = if last ~= nil then last[1] else nil end
    if row ~= nil then c.context = row:integer(1) end
    local named, _ = db:rows("SELECT name FROM sessions WHERE id = ?1", { { integer = id } })
    local named_row = if named ~= nil then named[1] else nil end
    if named_row ~= nil and not named_row:is_null(1) then
      c.title = named_row:text(1)
      c.named, c.kept_title = true, c.title
    end
    c.summary = Sessions.doing(db, id)
    c.kept_summary = c.summary
  end
  for i, m in ipairs(s.messages) do
    c.messages[#c.messages + 1] = m
    -- Messages kept with no time (older sessions) have none: 0.
    c.ats[#c.ats + 1] = kept_ats[i] or 0
  end
  return c
end

local function now_seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- Drops from the chat's waiting prompts the one under `key`.
local function unwait(c: State, key: string)
  for i = #c.waiting, 1, -1 do
    if c.waiting[i]!.key == key then table.remove(c.waiting, i) end
  end
end

--- Brings the chat's messages up to the session's: each new one at the time it is first seen. The prompts the
--- session took leave the waiting ones.
function CosmicLink.follow(c: State, s: Agent.Session)
  if #s.messages < #c.messages then
    -- The session's conversation shrank (compacted): the chat starts again from it.
    c.messages, c.ats, c.placed = {}, {}, {}
  end
  local grew = #s.messages > #c.messages
  local at = now_seconds()
  local from = #c.messages + 1
  for i = #c.messages + 1, #s.messages do
    local m = s.messages[i]!
    c.messages[#c.messages + 1] = m
    c.ats[#c.ats + 1] = at
  end
  local taking = c.taking
  -- The prompts the new messages hold are those taken, in order: the turn's, then the lines that steered it.
  local took: mut {string} = {}
  if grew and taking ~= nil then
    unwait(c, taking)
    c.taking = nil
    took[#took + 1] = taking
  end
  -- The session takes every steering line at once.
  if #c.steers == 0 and #c.steer_keys > 0 then
    for _, key in ipairs(c.steer_keys) do
      unwait(c, key)
      took[#took + 1] = key
    end
    c.steer_keys = {}
  end
  if grew and #took > 0 then ChatState.place(c, from, took) end
end

--- Takes one line the person typed ([`ChatState.typed`]): a prompt steers the turn under way, or waits for its
--- own; /stop stops the turn and drops what waits.
function CosmicLink.typed(c: State, line: string)
  local key = "p" .. tostring(c.next_key)
  c.next_key = c.next_key + 1
  -- A frontend's key is the prompt's; one that came before does nothing ([`ChatView.key_of`]).
  local given = ChatView.key_of(line)
  if given ~= nil then
    if ChatState.seen(c, given) then return end
    line, key = ChatView.unkeyed(line), given
  end
  local bare_line = ChatState.bare(line)
  -- /later waits for the turn to end, never steering it.
  if bare_line:sub(1, 7) == "/later " then
    line = bare_line:sub(8)
    if line:match("^%s*$") then return end
    c.queued[#c.queued + 1] = { line = line, key = key }
    local _, after_files = Attach.split(line)
    local _, words = Attach.split_points(after_files)
    local at = now_seconds()
    c.waiting[#c.waiting + 1] = { content = words, at = at, key = key }
    if not c.running then c.state = "working" end
    c.summary, c.summing, c.error, c.note = nil, false, nil, nil
    return
  end
  local intent = ChatState.typed(c, Kinds.COSMIC, line, nil, nil, key)
  if intent.act == "stop" then
    if not c.running and #c.queued > 0 then
      -- A prompt not yet begun: it goes, and nothing ran to stop.
      c.queued, c.steers, c.steer_keys, c.waiting = {}, {}, {}, {}
      c.stopping, c.note = false, ChatView.STOPPED
      if c.state == "working" then c.state = "idle" end
      return
    end
    if c.running then
      c.stop = true
      -- Stop stops what waits too, as Claude Code's interrupt does in bridge mode: the mod puts their words back
      -- in the line.
      c.queued, c.steers, c.steer_keys = {}, {}, {}
      local taking = c.taking
      c.waiting = {}
      if taking ~= nil then c.waiting[1] = { content = "", at = 0, key = taking } end
    end
    return
  end
  if intent.act ~= "prompt" then return end
  local bare = ChatState.bare(line)
  -- The view shows a waiting prompt without the lines that name files or comments, read only when it is taken.
  local _, after_files = Attach.split(bare)
  local _, text = Attach.split_points(after_files)
  local last = table.remove(c.waiting)
  if last ~= nil then c.waiting[#c.waiting + 1] = { content = text, at = last.at, key = key } end
  if c.running and not Attach.carries(bare) then
    c.steers[#c.steers + 1] = bare
    c.steer_keys[#c.steer_keys + 1] = key
  else
    c.queued[#c.queued + 1] = { line = bare, key = key }
  end
end

--- The backend of a chat on the open session `s` ([`ChatLoop.Backend`]).
function CosmicLink.backend(r: Base.Run, s: Agent.Session, c: State, o: CosmicLink.Options): ChatLoop.Backend
  c.login = function(line: string): string
    return if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
  end
  if s:unfinished() then
    c.queued[#c.queued + 1] = { key = "resume" }
  end
  local db, id = s.db, s.id
  local chat = o.chat
  -- Nil and why where it cannot: never here, the session is open already.
  local connect = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    local function on(e: Agent.Event)
      if e.kind == "delta" and e.calls == true then
        c.writing = true
        io.changed("view")
      elseif e.kind == "delta" then
        ChatState.delta(c, e.text)
        io.changed("live")
      elseif e.kind == "message" then
        c.live, c.writing = {}, false
        CosmicLink.follow(c, s)
        io.changed("view")
      elseif e.kind == "request" then
        local q = e.request
        local used = (q.input_tokens or 0) + (q.cache_read or 0) + (q.cache_write_5m or 0) + (q.cache_write_1h or 0)
        if used > 0 then c.context = used end
      end
    end
    local function turn(item: CosmicLink.Queued)
      local started = Clock.monotonic_ns()
      c.running, c.stop, c.state, c.error, c.writing = true, false, "working", nil, false
      c.summary, c.summing, c.live = nil, false, {}
      c.taking = item.key
      -- A turn resumed from a session that kept no times: its last message counts from now, so "Thinking" counts
      -- up from here rather than from 1970.
      local n = #c.ats
      if n > 0 and c.ats[n] == 0 then
        local at = now_seconds()
        table.remove(c.ats)
        c.ats[#c.ats + 1] = at
      end
      if chat ~= nil then local _ = chat.perf() end
      io.changed("view")
      local go: Session.Go = Session.resuming
      local line = item.line
      if line ~= nil then
        -- Files the mod attached, and images commented on, are read here, where the chat runs: the mod sends paths.
        local text, images = Attach.expand(line, Attach.read)
        go = Session.prompting(text, images)
      end
      s.stopped = false
      local ok, trouble = Session.turn(r, s, on, go, function(): boolean return c.stop end, c.steers)
      local halted = not ok and s.stopped
      CosmicLink.follow(c, s)
      local taking = c.taking
      if taking ~= nil then unwait(c, taking) end
      c.taking = nil
      -- Steering lines the turn never took go on as a turn of their own.
      for i, steer in ipairs(c.steers) do
        c.queued[#c.queued + 1] = { line = steer, key = c.steer_keys[i] or "" }
      end
      c.steers, c.steer_keys = {}, {}
      if halted then
        c.stopping = true
        c.queued, c.waiting = {}, {}
      end
      ChatState.turn_ended(c, if ok or halted then nil else trouble end)
      if #c.queued > 0 then c.state = "working" end
      c.stop = false
      if chat ~= nil then
        -- One perf line a turn: how long it took, and what writing its views cost.
        local fields: mut {string: Json.Value} = chat.perf()
        fields["kind"], fields["ok"] = "turn", ok or halted
        fields["turn_ms"] = (Clock.monotonic_ns() - started) / 1e6
        fields["messages"], fields["context"] = #s.messages, c.context
        chat.note(fields)
      end
      io.changed("view")
    end
    local link: ChatLoop.Link = {
      typed = function(line: string): boolean
        CosmicLink.typed(c, line)
        return true
      end,
      pump = function(): string?
        local idle = Clock.now_ns()
        while not io.ending() do
          local item = table.remove(c.queued, 1)
          if item ~= nil then
            turn(item)
            idle = Clock.now_ns()
          else
            -- Idle: the cache kept warm, as `ask` and the terminal's chat keep it ([`Session.next_line`]).
            local now, sent = Clock.now_ns(), s.sent_ns
            if sent ~= nil and o.keep > 0 and now - idle < o.keep and now - sent >= Session.WARM_EVERY then
              local before = s.on
              s.on = nil
              local warmed, why = s:warm()
              s.on = before
              if not warmed then
                c.note = "keeping the cache warm: " .. why
                io.changed("view")
              end
            end
            local _, _ = Clock.sleep(Clock.ms(20))
          end
        end
        return nil
      end,
      close = function(): string?
        c.stop = true
        return nil
      end,
    }
    return link, ""
  end
  local function helper(name: string, _: string, _: string): string?
    if name == "name" then
      local said, _ = s:title()
      return said
    elseif name == "summarize" then
      local said, _ = s:summary()
      return said
    end
    return nil
  end
  -- The title and the summary line outlive the process in the session's database.
  local function save()
    if db == nil or id == nil then return end
    local title = c.title
    if title ~= nil and title ~= c.kept_title then
      local renamed, _ = Sessions.rename(db, id, title)
      if renamed then c.kept_title = title end
    end
    local summary = c.summary
    if summary ~= nil and summary ~= "" and summary ~= c.kept_summary then
      local _, _ = Sessions.keep_doing(db, id, summary)
      c.kept_summary = summary
    end
  end
  return { kind = Kinds.COSMIC, state = c, connect = connect, effort = s.effort,
    target = Usage.target(Base.env_of(r)("CONTEXT_TARGET")), helper = helper, save = save, session = id }
end

return CosmicLink
