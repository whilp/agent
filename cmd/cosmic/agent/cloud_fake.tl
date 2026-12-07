--- A fake of the invented cloud sessions service (doc/guides/cloud-sessions.proto), for tests and live checks of
--- `cosmic agent cloud`: sessions in memory, and an agent that answers by script. A prompt that starts "run "
--- calls the tool Bash with the rest as its command and asks for approval; any other prompt is echoed back, a word
--- at a time. [`CloudFake.handle`] is a [`cosmic.http.server`] handler; `cosmic agent cloud-fake` serves it.
---
---     local fake = CloudFake.new({ token = "t" })
---     local s = CloudFake.create(fake, "haiku")
---     CloudFake.prompt(fake, s, "hello", "c1")
---     assert(#fake.sessions[s].events == 6 and fake.sessions[s].events[6].kind == "turn_ended")

local Clock = require("cosmic.clock")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Json = require("cosmic.json")
local type Failure = require("cosmic.failure")
local Server = require("cosmic.http.server")
local Stream = require("cosmic.stream")

local type Event = CloudWire.Event

local record CloudFake
  record Approval
    mut id: string
    mut call: string
    mut command: string
  end

  record Held
    mut session: CloudWire.Session
    mut events: mut {Event}
    --- The prompts sent during a turn, waiting for it to end.
    mut queue: mut {string}
    --- The client message ids taken, so a retry adds nothing.
    mut seen: mut {string: boolean}
    --- How each approval was resolved, by its id, so a retry of the same answer adds nothing.
    mut resolved: mut {string: string}
    mut approval?: Approval
    mut running: boolean
    mut turns: integer
  end

  --- An agent that answers in place of the script ([`cmd.cosmic.agent.cloud_serve`]: cosmic's own). The service
  --- has pushed the prompt and turn_started when `turn` is called; the agent pushes what it says with
  --- [`CloudFake.event`] and ends the turn with [`CloudFake.finish`], at once or later from a task of its own.
  record Agent
    turn: function(sid: string, text: string)
    --- Stop the turn under way: the agent finishes it as "interrupted".
    interrupt: function(sid: string)
  end

  record Options
    --- In place of the scripted agent.
    mut agent?: Agent
    --- The bearer token every call must carry; nil takes any.
    mut token?: string
    --- Ends each Watch stream with UNAVAILABLE after this many events, as a load balancer cutting it would.
    mut drop_after?: integer
    --- How often a quiet Watch stream beats.
    mut beat_ns?: integer
    --- The time in milliseconds; nil for the clock.
    mut now_ms?: function(): integer
  end

  record Fake
    mut sessions: mut {string: Held}
    mut order: mut {string}
    mut options: Options
    mut next_id: integer
    --- The calls taken, "Method session" each, for tests.
    mut calls: mut {string}
    --- The session each CreateSession request_id made: the same id again gets the same session.
    mut made: mut {string: string}
  end
end

local type Fake = CloudFake.Fake
local type Held = CloudFake.Held

function CloudFake.new(options?: CloudFake.Options): Fake
  return { sessions = {}, order = {}, options = options or {}, next_id = 1, calls = {}, made = {} }
end

local function now_ms(f: Fake): integer
  local clock = f.options.now_ms
  if clock ~= nil then return clock() end
  return Clock.now_ns() // 1000000
end

local function id(f: Fake, prefix: string): string
  local n = f.next_id
  f.next_id = n + 1
  return prefix .. "_" .. tostring(n)
end

local function push(f: Fake, h: Held, e: Event)
  e.seq = #h.events + 1
  e.at_ms = now_ms(f)
  e.turn_id = "turn_" .. tostring(h.turns)
  h.events[#h.events + 1] = e
  h.session.last_seq = e.seq
  h.session.updated_at_ms = e.at_ms
end

local function set_state(h: Held, state: string)
  h.session.state = state
end

--- A new session: its id.
function CloudFake.create(f: Fake, model?: string, title?: string): string
  local sid = id(f, "ses")
  local at = now_ms(f)
  f.sessions[sid] = { session = { id = sid, title = title or "", model = model or "fake-1", state = "idle",
    created_at_ms = at, updated_at_ms = at, last_seq = 0 }, events = {}, queue = {}, seen = {}, resolved = {}, running = false,
    turns = 0 }
  f.order[#f.order + 1] = sid
  return sid
end

local function finish(f: Fake, h: Held, status: string, why?: string)
  push(f, h, { seq = 0, at_ms = 0, kind = "turn_ended", status = status, error = why, input_tokens = 1200,
    output_tokens = 40, cache_read_tokens = 3000 })
  h.running = false
  set_state(h, if status == "failed" then "failed" else "idle" end)
end

local function start(f: Fake, h: Held, text: string, client: string)
  h.turns = h.turns + 1
  h.running = true
  set_state(h, "running")
  push(f, h, { seq = 0, at_ms = 0, kind = "user_message", message_id = id(f, "msg"), client_message_id = client,
    content = { { text = text } } })
  push(f, h, { seq = 0, at_ms = 0, kind = "turn_started" })
  local agent = f.options.agent
  if agent ~= nil then
    agent.turn(h.session.id, text)
    return
  end
  local mid = id(f, "msg")
  local command = text:match("^run%s+(.+)$")
  if command ~= nil then
    local call = id(f, "call")
    local input, _ = Json.encode({ command = command, description = "Run " .. command })
    push(f, h, { seq = 0, at_ms = 0, kind = "assistant_text", message_id = mid, text = "I will run it." })
    push(f, h, { seq = 0, at_ms = 0, kind = "tool_call", message_id = mid, call_id = call, name = "Bash",
      input_json = input })
    local approval = id(f, "apr")
    h.approval = { id = approval, call = call, command = command }
    push(f, h, { seq = 0, at_ms = 0, kind = "approval_request", approval_id = approval, call_id = call,
      tool = "Bash", input_json = input })
    set_state(h, "awaiting_approval")
    return
  end
  for word in text:gmatch("%S+%s*") do
    push(f, h, { seq = 0, at_ms = 0, kind = "text_delta", message_id = mid, text = word })
  end
  push(f, h, { seq = 0, at_ms = 0, kind = "assistant_text", message_id = mid, text = "You said: " .. text })
  if h.session.title == "" then
    h.session.title = text:sub(1, 40)
    push(f, h, { seq = 0, at_ms = 0, kind = "session_updated", session = h.session })
  end
  finish(f, h, "completed")
end

local function next_turn(f: Fake, h: Held)
  local queued = table.remove(h.queue, 1)
  if queued ~= nil then
    local client, text = queued:match("^([^\n]*)\n(.*)$")
    start(f, h, text or "", client or "")
  end
end

--- Takes a prompt for session `sid`: it runs now, or after the turn under way. False where the client's id was
--- taken before (a retry).
function CloudFake.prompt(f: Fake, sid: string, text: string, client: string): boolean
  local h = assert(f.sessions[sid])
  if client ~= "" and h.seen[client] == true then return false end
  h.seen[client] = true
  if h.running then
    h.queue[#h.queue + 1] = client .. "\n" .. text
  else
    start(f, h, text, client)
  end
  return true
end

--- Answers the ask waiting in `sid`: false where none has that id. The same answer again (a retry after a lost
--- reply) is true and adds nothing.
function CloudFake.resolve(f: Fake, sid: string, approval: string, decision: string, message?: string, by?: string): boolean
  local h = assert(f.sessions[sid])
  local waiting = h.approval
  if waiting == nil or waiting.id ~= approval then return h.resolved[approval] == decision end
  h.approval = nil
  h.resolved[approval] = decision
  set_state(h, "running")
  push(f, h, { seq = 0, at_ms = 0, kind = "approval_resolved", approval_id = approval, decision = decision,
    message = message, by = by or "client" })
  if decision == "allow" then
    push(f, h, { seq = 0, at_ms = 0, kind = "tool_result", call_id = waiting.call, output = "ran: " .. waiting.command })
  else
    push(f, h, { seq = 0, at_ms = 0, kind = "tool_result", call_id = waiting.call, is_error = true,
      output = "denied: " .. (message or "") })
  end
  if by == "interrupt" then return true end
  push(f, h, { seq = 0, at_ms = 0, kind = "assistant_text", message_id = id(f, "msg"), text = "Done." })
  finish(f, h, "completed")
  next_turn(f, h)
  return true
end

--- Adds `e` to session `sid`'s events, numbered and timed: what an [`Agent`] says.
function CloudFake.event(f: Fake, sid: string, e: Event)
  push(f, assert(f.sessions[sid]), e)
end

--- Names session `sid` `title`, saying so to its watchers (session_updated).
function CloudFake.titled(f: Fake, sid: string, title: string)
  local h = assert(f.sessions[sid])
  h.session.title = title
  push(f, h, { seq = 0, at_ms = 0, kind = "session_updated", session = h.session })
end

--- A fresh id for a message or a call of session events, as the service numbers them.
function CloudFake.id(f: Fake, prefix: string): string
  return id(f, prefix)
end

--- Ends the turn under way in `sid` with `status` ("completed", "failed", "interrupted"), then starts the prompt
--- that waited for it, if one did.
function CloudFake.finish(f: Fake, sid: string, status: string, why?: string)
  local h = assert(f.sessions[sid])
  if not h.running then return end
  finish(f, h, status, why)
  next_turn(f, h)
end

--- Interrupts the turn under way in `sid`, denying an ask that waits.
function CloudFake.interrupt(f: Fake, sid: string)
  local h = assert(f.sessions[sid])
  if not h.running then return end
  local agent = f.options.agent
  if agent ~= nil then
    agent.interrupt(sid)
    return
  end
  local waiting = h.approval
  if waiting ~= nil then
    CloudFake.resolve(f, sid, waiting.id, "deny", "interrupted", "interrupt")
  end
  finish(f, h, "interrupted")
  next_turn(f, h)
end

-- The Watch reply's body: frames of the events after `cursor`, a beat while there are none, and the end where the
-- fake drops streams.
local record Watcher is Stream.Reader
  fake: Fake
  held: Held
  mut cursor: integer
  mut sent: integer
  mut closed: boolean
end

local function watch_read(self: Watcher, _max?: integer): (string | false) | (nil, Failure)
  if self.closed then return false end
  local beat_ns = self.fake.options.beat_ns or Clock.seconds(5)
  local waited = 0
  while true do
    local events = self.held.events
    if self.cursor < #events then
      local out: mut {string} = {}
      local drop = self.fake.options.drop_after
      while self.cursor < #events do
        if drop ~= nil and self.sent >= drop then
          self.closed = true
          out[#out + 1] = CloudWire.trailers({ code = 14, message = "stream reset" })
          break
        end
        self.cursor = self.cursor + 1
        self.sent = self.sent + 1
        out[#out + 1] = CloudWire.frame(CloudWire.event(events[self.cursor]!))
      end
      return table.concat(out)
    end
    if waited >= beat_ns then
      return CloudWire.frame(CloudWire.event({ seq = 0, at_ms = now_ms(self.fake), kind = "heartbeat" }))
    end
    local step = Clock.seconds(1) // 50
    local _, _ = Clock.sleep(step)
    waited = waited + step
    if self.closed then return false end
  end
end

local function watch_close(self: Watcher): (true) | (nil, Failure)
  self.closed = true
  return true
end

local function reply(message: string): Server.Reply
  return { status = 200, headers = { ["Content-Type"] = "application/grpc-web+proto" },
    body = CloudWire.frame(message) .. CloudWire.trailers({ code = 0, message = "" }) }
end

local function refuse(code: integer, message: string): Server.Reply
  -- A reply of trailers alone: the status in the headers.
  return { status = 200, headers = { ["Content-Type"] = "application/grpc-web+proto",
    ["grpc-status"] = tostring(code), ["grpc-message"] = message } }
end

--- Answers one gRPC-Web request.
function CloudFake.handle(f: Fake, req: Server.Request): Server.Reply
  local method = req.path:match("^/agentcloud%.v1%.Sessions/(%a+)$")
  if req.method ~= "POST" or method == nil then
    return { status = 404, body = "no such method\n" }
  end
  local token = f.options.token
  if token ~= nil and req.headers["authorization"] ~= "Bearer " .. token then
    return refuse(16, "a bearer token is needed")
  end
  local body, why = Stream.read_all(req.body)
  if body == nil then return refuse(3, tostring(why)) end
  local split, _ = CloudWire.frames(body, 16 * 1024 * 1024)
  local one = if split ~= nil then split.frames[1] else nil end
  local first = if one ~= nil then one.data else nil end
  if first == nil then return refuse(3, "no request message") end
  local r, bad = CloudWire.read_request(method, first)
  if r == nil then return refuse(3, bad) end
  f.calls[#f.calls + 1] = method .. " " .. (r.session_id or "")
  if method == "CreateSession" then
    local key = r.request_id or ""
    local sid = if key ~= "" then f.made[key] else nil end
    if sid == nil then
      sid = CloudFake.create(f, r.model, r.title)
      if key ~= "" then f.made[key] = sid end
    end
    return reply(CloudWire.session(f.sessions[sid]!.session))
  elseif method == "ListSessions" then
    local list: mut {CloudWire.Session} = {}
    for _, sid in ipairs(f.order) do
      list[#list + 1] = f.sessions[sid]!.session
    end
    return reply(CloudWire.sessions(list))
  end
  local h = f.sessions[r.session_id or ""]
  if h == nil then return refuse(5, "no session " .. tostring(r.session_id)) end
  local sid = h.session.id
  if method == "GetSession" then
    return reply(CloudWire.session(h.session))
  elseif method == "SendMessage" then
    local text: mut {string} = {}
    for _, b in ipairs(r.content or {}) do
      local t = b.text
      if t ~= nil then text[#text + 1] = t end
    end
    local queued = h.running
    CloudFake.prompt(f, sid, table.concat(text, "\n"), r.client_message_id or "")
    local w = require("cosmic.protobuf").writer()
    if queued then w:bool(2, true) end
    return reply((assert(w:encode())))
  elseif method == "ResolveApproval" then
    if not CloudFake.resolve(f, sid, r.approval_id or "", r.decision or "deny", r.message, "client") then
      return refuse(9, "nothing waits for approval " .. tostring(r.approval_id))
    end
    return reply("")
  elseif method == "Interrupt" then
    CloudFake.interrupt(f, sid)
    return reply("")
  elseif method == "Watch" then
    local watcher: Watcher = { fake = f, held = h, cursor = r.after_seq or 0, sent = 0, closed = false,
      read = watch_read, close = watch_close }
    return { status = 200, headers = { ["Content-Type"] = "application/grpc-web+proto" }, body = watcher,
      until_gone = true }
  end
  return refuse(12, "unimplemented " .. method)
end

return CloudFake
