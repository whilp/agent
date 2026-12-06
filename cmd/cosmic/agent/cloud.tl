--- `cosmic agent cloud`: an agent that runs on a remote service (the invented API of
--- doc/guides/cloud-sessions.proto), drawn by a frontend as the bridge's chats are. There is no local agent
--- process: the chat is a session of the service, which keeps the conversation. Cosmic watches the session's event
--- stream (Watch, from the last seq it saw, again where the stream breaks), turns each event into the chat's
--- messages ([`CloudState.take`]) and writes the view; each line the person types becomes a call of the service
--- ([`CloudState.typed`]). A resumed chat watches from seq 0, so the service's own record gives the
--- conversation back: no transcript or answers file is kept here.
---
--- Where the service is: AGENTCLOUD_URL. Its token: AGENTCLOUD_TOKEN, from the environment.

local Base = require("cmd.cosmic.agent.base")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local Clock = require("cosmic.clock")
local CloudClient = require("cmd.cosmic.agent.cloud_client")
local CloudState = require("cmd.cosmic.agent.cloud_state")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Defaults = require("cmd.cosmic.agent.defaults")
local Flags = require("cosmic.flags")
local Front = require("cmd.cosmic.agent.front")
local Fronts = require("cmd.cosmic.agent.fronts")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Login = require("cmd.cosmic.agent.login")
local Poll = require("cosmic.poll")
local Rand = require("cosmic.rand")
local TermInput = require("cmd.cosmic.agent.term_input")
local Upgrade = require("cmd.cosmic.agent.upgrade")

local record Cloud
  --- The longest wait between two tries of a stream that broke.
  MOST_BACKOFF_NS: integer
end

Cloud.MOST_BACKOFF_NS = Clock.seconds(30)

local OK = Base.OK
local FAILED = Base.FAILED
local REFUSED = Base.REFUSED

--- gRPC codes a try again cannot fix: the call is wrong, or the person must act (sign in, a session that is gone).
local FINAL <const>: {integer: boolean} = { [3] = true, [5] = true, [7] = true, [9] = true, [12] = true, [16] = true }

--- The wait before try `n` (from 1) of a broken stream: 0.5 s doubling, at most [`Cloud.MOST_BACKOFF_NS`].
---
---     assert(Cloud.backoff(1) == Clock.seconds(1) // 2 and Cloud.backoff(20) == Cloud.MOST_BACKOFF_NS)
function Cloud.backoff(n: integer): integer
  local ns = (Clock.seconds(1) // 2) << math.min(n - 1, 10)
  return math.min(ns, Cloud.MOST_BACKOFF_NS)
end

--- Makes `call`, trying again (three tries in all) where the network or the service failed for now: nil where
--- it went, else why not.
local function make(client: CloudClient.Client, call: CloudState.Call): string?
  local why = ""
  for try = 1, 3 do
    local _, status = CloudClient.call(client, call.method, CloudWire.request(call.method, call.request))
    if status.code == 0 then return nil end
    why = status.message
    if FINAL[status.code] == true then return why end
    local _, _ = Clock.sleep(Cloud.backoff(try))
  end
  return why
end

--- `cosmic agent cloud [--resume id] [--model m] [prompt...]`.
function Cloud.chat(r: Base.Run, got: Flags.Parsed): integer
  local env = Base.env_of(r)
  local base = env("AGENTCLOUD_URL")
  if base == nil or base == "" then
    r.complain("cloud: AGENTCLOUD_URL names no service")
    return REFUSED
  end
  local client = CloudClient.new(base, env("AGENTCLOUD_TOKEN"))
  local session = got.values["--resume"]
  if session == nil then
    -- The service names the session, and `again` must hold its name, so the session is made before the frontend
    -- is found: a failure here is said on standard error alone, where herdr shows nothing.
    local key, _ = Rand.uuid()
    local reply, status = CloudClient.call(client, "CreateSession", CloudWire.request("CreateSession",
      { model = got.values["--model"], request_id = key }))
    if reply == nil then
      r.complain("cloud: creating a session: " .. status.message)
      return FAILED
    end
    local made, bad = CloudWire.read_session(reply)
    if made == nil then
      r.complain("cloud: creating a session: " .. bad)
      return FAILED
    end
    session = made.id
  end
  local sid: string = session
  local program = Base.tool_program()
  local again_argv: {string} = { program, "agent", "cloud", "--resume", sid }
  local view, front_why = Fronts.open(r, again_argv)
  if view == nil then
    r.complain("cloud: " .. (if front_why ~= "" then front_why else "no frontend reads this chat" end))
    return REFUSED
  end
  local chat: ChatFiles.Chat = view
  local here = Base.cwd(r)
  local nonce, _ = Rand.uuid()
  local s = CloudState.new(sid, nonce)
  s.model = got.values["--model"]
  s.login = function(line: string): string
    return if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
  end
  local function show(now: boolean)
    local messages, ats = CloudState.shown(s)
    local ask = s.asks[1]
    local ask_of = Kinds.CLOUD.ask
    chat.show({ terminal = chat.name, cwd = here, model = s.model, state = if s.state == "blocked" then "working" else
      s.state end, error = s.error, note = s.note, live = if #s.live > 0 then table.concat(s.live) else nil end,
      messages = messages, ats = ats, asked = s.asked, title = s.title, context = s.context,
      ask = if ask ~= nil and ask_of ~= nil then ask_of(ask.tool, ask.input, ask.n, false, #s.asks) else nil end,
      program = program, kind = Kinds.CLOUD }, now)
  end
  local reported = ""
  local function status()
    local state: Front.State = if s.state == "ended" then "clear" elseif s.state == "blocked" then "blocked" elseif
      s.state == "working" then "working" elseif s.state == "error" then "error" else "idle" end
    if state ~= reported then
      reported = state
      chat.front.status(state, if state == "error" then s.error else nil end)
    end
  end
  chat.front.resume(0)
  local term = TermInput.open()
  status()
  show(true)
  local ended, by_person, upgrading = false, false, false
  local watch = Upgrade.watch(program)
  local upgrade_path = program
  Poll.run(function()
    local signals = Poll.spawn(function()
      TermInput.signals(function(signal: integer)
        if signal == 15 then
          ended = true
        else
          for _, call in ipairs(CloudState.typed(s, "/stop")) do
            local _ = make(client, call)
          end
        end
      end, function(): boolean return not ended end, Clock.seconds(1))
    end)
    -- The stream: watched from the last seq taken, again each time it breaks, until the chat ends.
    local watcher = Poll.spawn(function()
      local tries = 0
      while not ended do
        local before = s.seq
        local ended_with = CloudClient.watch(client, sid, s.seq, function(e: CloudWire.Event)
          local changed = CloudState.take(s, e)
          local note = s.note
          if note ~= nil and note:match("^reconnecting") ~= nil then s.note = nil end
          status()
          if changed ~= "" then show(changed ~= "live") end
          return not ended
        end)
        if ended then break end
        if FINAL[ended_with.code] == true then
          s.state, s.error = "error", "the service refused the stream: " .. ended_with.message
          status()
          show(true)
          break
        end
        if s.seq > before then tries = 0 end
        tries = tries + 1
        s.note = "reconnecting: " .. ended_with.message
        show(true)
        local _, _ = Clock.sleep(Cloud.backoff(tries))
      end
    end)
    local function deliver(line: string)
      local calls = CloudState.typed(s, line)
      status()
      show(true)
      for _, call in ipairs(calls) do
        local why = make(client, call)
        if why ~= nil then
          if call.method == "SendMessage" then
            -- Not sent: the prompt goes back off the view; the person may send it again.
            table.remove(s.waiting)
            if #s.waiting == 0 and s.state == "working" then s.state = "idle" end
          end
          s.note = call.method .. " failed: " .. why
          status()
          show(true)
        end
      end
    end
    local first = if #got.words > 0 then table.concat(got.words, " ") else nil end
    if first ~= nil then deliver(first) end
    local function settled(): boolean
      return s.state == "idle" and #s.waiting == 0 and #s.asks == 0 and not TermInput.typing(term)
    end
    while not ended do
      local input = TermInput.next(term, function(): boolean
        local w = watch
        if not ended and w ~= nil and settled() and Upgrade.due(w) then
          local ready, why = Upgrade.ready(program)
          if ready ~= nil then
            upgrading, upgrade_path = true, ready
          else
            Upgrade.seen(w)
            s.note = "could not upgrade: " .. why
            show(true)
          end
        end
        return not ended and not upgrading
      end)
      if upgrading then
        break
      elseif input == nil or input:match("^%s*/exit%s*$") ~= nil then
        by_person = term.lost == nil
        break
      elseif input:match("^%s*/upgrade%s*$") ~= nil then
        if watch ~= nil then watch.asked = true end
      elseif input == "\27" then
        deliver("/stop")
      elseif input ~= "" then
        deliver(input)
      end
    end
    ended = true
    watcher:cancel()
    local _, _ = watcher:join()
    local _, _ = signals:join()
  end)
  TermInput.raw(term, false)
  if upgrading then
    -- The session goes on at the service: the new cosmic watches it again from the start.
    local run: {string} = { upgrade_path, table.unpack(again_argv, 2) }
    local why_not = Upgrade.restart(run, watch)
    s.note = "could not upgrade: " .. why_not
  end
  if by_person then chat.front.forget() end
  s.state = "ended"
  status()
  show(true)
  return OK
end

return Cloud
