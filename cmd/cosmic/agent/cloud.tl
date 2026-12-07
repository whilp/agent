--- `cosmic agent cloud`: an agent that runs on a remote service (the invented API of
--- doc/guides/cloud-sessions.proto), drawn by a frontend as the bridge's chats are. There is no local agent
--- process: the chat is a session of the service, which keeps the conversation. Cosmic watches the session's event
--- stream (Watch, from the last seq it saw, again where the stream breaks), turns each event into the chat's
--- messages ([`CloudState.take`]) and writes the view; each line the person types becomes a call of the service
--- ([`CloudState.typed`]). A resumed chat watches from seq 0, so the service's own record gives the
--- conversation back: no transcript or answers file is kept here.
---
--- Where the service is: AGENTCLOUD_URL. Its token: AGENTCLOUD_TOKEN, from the environment, else as
--- `cosmic agent login agentcloud` (or the chat's /login) kept it (the kind's `secrets`).

local Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local CloudClient = require("cmd.cosmic.agent.cloud_client")
local ChatState = require("cmd.cosmic.agent.chat_state")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local Attach = require("cmd.cosmic.agent.attach")
local CloudState = require("cmd.cosmic.agent.cloud_state")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local CloudFake = require("cmd.cosmic.agent.cloud_fake")
local CloudServe = require("cmd.cosmic.agent.cloud_serve")
local Defaults = require("cmd.cosmic.agent.defaults")
local Flags = require("cosmic.flags")
local Fronts = require("cmd.cosmic.agent.fronts")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Net = require("cosmic.net")
local Server = require("cosmic.http.server")
local Login = require("cmd.cosmic.agent.login")
local Poll = require("cosmic.poll")
local Rand = require("cosmic.rand")

local record Cloud
  --- The longest wait between two tries of a stream that broke.
  MOST_BACKOFF_NS: integer
end

Cloud.MOST_BACKOFF_NS = Clock.seconds(30)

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

--- `cosmic agent cloud --fake PORT`: serves the fake service ([`CloudFake`]) on 127.0.0.1:PORT (0 picks one) until
--- the process ends, saying the AGENTCLOUD_URL to start chats against: a live check of the cloud kind in herdr with
--- no real service. Its agent echoes prompts, and `run <command>` asks to run Bash.
function Cloud.serve_fake(r: Base.Run, port_text: string): integer
  local port = math.tointeger(tonumber(port_text))
  if port == nil or port < 0 or port > 65535 then
    r.complain("cloud: --fake takes a port (0 picks one), not " .. port_text)
    return REFUSED
  end
  local fake = CloudFake.new()
  local ok, why = Server.serve({
    listeners = { Net.tcp("127.0.0.1", port) },
    handle = function(req: Server.Request): Server.Reply return CloudFake.handle(fake, req) end,
    on_ready = function(addresses: {Net.Address}, _: Net.Server)
      local first = addresses[1]
      if first ~= nil then
        r.io.out("AGENTCLOUD_URL=http://127.0.0.1:" .. tostring(first.port) .. "  (any token; Ctrl-C ends it)")
      end
    end,
  })
  if not ok then
    r.complain("cloud: serving the fake: " .. tostring(why))
    return FAILED
  end
  return Base.OK
end

--- The service's sessions (AGENTCLOUD_URL), newest first, or nil and why: what `--list` prints and `--resume`
--- takes, and the kind's sessions hook (`cosmic agent herdr sessions` lists them where no pane holds them).
function Cloud.sessions(r: Base.Run): {CloudWire.Session}?, string
  local env = Base.env_of(r)
  local base = env("AGENTCLOUD_URL")
  if base == nil or base == "" then return nil, "AGENTCLOUD_URL names no service" end
  local client = CloudClient.new(base, env("AGENTCLOUD_TOKEN"))
  local reply, status = CloudClient.call(client, "ListSessions", CloudWire.request("ListSessions", { page_size = 50 }))
  if reply == nil then return nil, status.message end
  local list, bad = CloudWire.read_sessions(reply)
  if list == nil then return nil, bad end
  local sorted: mut {CloudWire.Session} = {}
  for _, one in ipairs(list) do
    sorted[#sorted + 1] = one
  end
  table.sort(sorted, function(a: CloudWire.Session, b: CloudWire.Session): boolean
    return a.updated_at_ms > b.updated_at_ms
  end)
  return sorted, ""
end

--- `cosmic agent cloud [--resume id | --key key] [--model m] [prompt...]`.
function Cloud.chat(r: Base.Run, got: Flags.Parsed): integer
  local env = Base.env_of(r)
  local fake_port = got.values["--fake"]
  if fake_port ~= nil then return Cloud.serve_fake(r, fake_port) end
  local serve_port = got.values["--serve"]
  if serve_port ~= nil then return CloudServe.run(r, got, serve_port) end
  local base = env("AGENTCLOUD_URL")
  if base == nil or base == "" then
    r.complain("cloud: AGENTCLOUD_URL names no service")
    return REFUSED
  end
  local client = CloudClient.new(base, env("AGENTCLOUD_TOKEN"))
  if got.set["--list"] == true then
    -- The service's sessions, newest first, a line each: what `--resume` takes, its state and its title. No
    -- frontend: this reads the service alone.
    local sorted, why = Cloud.sessions(r)
    if sorted == nil then
      r.complain("cloud: listing the sessions: " .. why)
      return FAILED
    end
    for _, one in ipairs(sorted) do
      r.io.out(one.id .. "  " .. one.state .. "  " .. (if one.title ~= "" then one.title else "(untitled)" end))
    end
    return Base.OK
  end
  -- The chat is known here by a key of its own before the service names its session: the frontend opens with
  -- it, and the session is made on the first link with it as CreateSession's request_id, which the service makes
  -- once. So a chat started again before its session was made still finds the one session.
  local resume = got.values["--resume"]
  local key = got.values["--key"]
  if resume == nil and key == nil then
    local made, why = Rand.uuid()
    if made == nil then
      r.complain("cloud: " .. tostring(why))
      return FAILED
    end
    key = made
  end
  local model = got.values["--model"]
  local again_argv: mut {string} = { Base.tool_program(), "agent", "cloud" }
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
  local view, front_why = Fronts.open(r, again_argv, nil, Kinds.CLOUD.app)
  if view == nil then
    r.complain("cloud: " .. (if front_why ~= "" then front_why else "no frontend reads this chat" end))
    return REFUSED
  end
  local chat = view
  local nonce, _ = Rand.uuid()
  local s = CloudState.new(resume or "", nonce)
  s.model = model
  s.login = function(line: string): string
    return if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
  end
  -- The service as a backend of the chat loop: each link is one watch of the session's stream, again each time
  -- it breaks; a line typed is calls of the service.
  local connect_of = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    -- The session: made (once, by the key) where this chat has none yet, else asked for, so one that is gone says
    -- so before any line is typed.
    -- The token as kept now: a /login since the last link is taken.
    client.token = env("AGENTCLOUD_TOKEN")
    local method = if s.session == "" then "CreateSession" else "GetSession" end
    local request: CloudWire.Request = if s.session == "" then { model = model, request_id = key } else
      { session_id = s.session } end
    local reply, status = CloudClient.call(client, method, CloudWire.request(method, request))
    if reply == nil then
      return nil, (if method == "CreateSession" then "creating a session: " else "finding the session: " end) ..
        status.message
    end
    local found, bad = CloudWire.read_session(reply)
    if found == nil then return nil, "reading the session: " .. bad end
    local made = s.session == ""
    s.session = found.id
    local sid = found.id
    -- The session is the service's now: the chat starts again by it, so its key need not outlive the service's
    -- memory of request ids.
    if made then io.again({ Base.tool_program(), "agent", "cloud", "--resume", sid }) end
    local closed = false
    local watcher: Poll.Task? = nil
    local link: ChatLoop.Link = {
      typed = function(line: string): boolean
        local calls = CloudState.typed(s, line, nil, Attach.read)
        io.changed("view")
        for _, call in ipairs(calls) do
          local why = make(client, call)
          if why ~= nil then
            -- Not sent: the prompt goes back off the view; the person may send it again.
            if call.method == "SendMessage" then ChatState.take_back(s) end
            s.note = call.method .. " failed: " .. why
            io.changed("view")
          end
        end
        return true
      end,
      -- The stream, watched from the last seq taken, again each time it breaks, until the link ends or the
      -- service refuses it.
      pump = function(): string?
        local refused: string? = nil
        local task = Poll.spawn(function()
          local tries = 0
          while not closed do
            local before = s.seq
            local ended_with = CloudClient.watch(client, sid, s.seq, function(e: CloudWire.Event): boolean
              local changed = CloudState.take(s, e)
              if s.link ~= nil then
                s.link = nil
                if changed == "" then changed = "view" end
              end
              io.changed(changed)
              return not closed
            end)
            if closed then break end
            if FINAL[ended_with.code] == true then
              refused = "the service refused the stream: " .. ended_with.message
              s.link = nil
              break
            end
            if s.seq > before then tries = 0 end
            tries = tries + 1
            local lost = s.link
            s.link = { state = "reconnecting", since = if lost ~= nil then lost.since else Clock.now_ns() // Clock.seconds(1) end,
              said = "Reconnecting to the service" .. (if tries > 1 then " (try " .. tostring(tries) .. ")" else "" end) ..
                ": " .. ended_with.message }
            io.changed("view")
            local _, _ = Clock.sleep(Cloud.backoff(tries))
          end
        end)
        watcher = task
        local _, _ = task:join()
        return refused
      end,
      close = function(): string?
        closed = true
        local task = watcher
        if task ~= nil then task:cancel() end
        return nil
      end,
    }
    return link, ""
  end
  local b: ChatLoop.Backend = { kind = Kinds.CLOUD, state = s, restart_note = "type to watch the session again",
    connect = connect_of }
  return ChatLoop.run(r, b, chat, again_argv,
    { first = if #got.words > 0 then table.concat(got.words, " ") else nil end })
end

return Cloud
