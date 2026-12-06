--- `cosmic agent cloud --serve PORT`: cosmic's own agent behind the cloud sessions API (doc/guides/cloud-sessions.proto),
--- so the cloud kind (`cosmic agent cloud`) drives a cosmic on another machine as it would a service. The service's
--- part (sessions, numbered events, Watch, idempotent calls) is the fake's ([`CloudFake`]); the agent is cosmic's: each
--- service session is a session of sessions.db, whose turns ([`Session.turn`]) run in a task of their own, their
--- events told to watchers as the API's (text_delta, assistant_text, tool_call, tool_result, turn_ended).
---
--- It listens on 127.0.0.1 alone: the agent runs code. Reach it from elsewhere through a tunnel that signs its
--- callers (tailscale serve, ssh -L), with AGENTCLOUD_TOKEN set on both sides.

local Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local CloudFake = require("cmd.cosmic.agent.cloud_fake")
local type CloudWire = require("cmd.cosmic.agent.cloud_wire")
local type Flags = require("cosmic.flags")
local Json = require("cosmic.json")
local Name = require("cmd.cosmic.agent.name")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Server = require("cosmic.http.server")
local Session = require("cmd.cosmic.agent.session")
local type Agent = require("cosmic.agent")

local record CloudServe
  --- One service session's agent: the prompts waiting for it and whether its turn is to stop.
  record Worker
    mut inbox: mut {string}
    mut stop: boolean
    mut task?: Poll.Task
  end
end

--- The API's events for one message the agent kept ([`Agent.MessageEvent`]): an assistant's words and tool calls,
--- the results of those calls. The person's prompt is the service's own event already, so a user message of
--- words gives none.
function CloudServe.events_of(message: Json.Value, id: function(prefix: string): string): {CloudWire.Event}
  local out: mut {CloudWire.Event} = {}
  local m = Json.object_of(message)
  if m == nil then return out end
  local role = m["role"]
  local blocks = Json.array_of(m["content"]) or {}
  local mid = id("msg")
  for _, b in ipairs(blocks) do
    local block = Json.object_of(b) or {}
    local kind = block["type"]
    if role == "assistant" and kind == "text" then
      out[#out + 1] = { seq = 0, at_ms = 0, kind = "assistant_text", message_id = mid,
        text = Json.string_of(block["text"]) or "" }
    elseif role == "assistant" and kind == "tool_use" then
      local given = block["input"]
      local input: string? = "{}"
      if given ~= nil then input = (Json.encode(given)) end
      out[#out + 1] = { seq = 0, at_ms = 0, kind = "tool_call", message_id = mid,
        call_id = Json.string_of(block["id"]) or id("call"), name = Json.string_of(block["name"]) or "",
        input_json = input or "{}" }
    elseif role == "user" and kind == "tool_result" then
      local content = block["content"]
      local text = Json.string_of(content)
      if text == nil then
        local parts: mut {string} = {}
        for _, c in ipairs(Json.array_of(content) or {}) do
          local said = Json.string_of((Json.object_of(c) or {})["text"])
          if said ~= nil then parts[#parts + 1] = said end
        end
        text = table.concat(parts, "\n")
      end
      out[#out + 1] = { seq = 0, at_ms = 0, kind = "tool_result",
        call_id = Json.string_of(block["tool_use_id"]) or "", output = text,
        is_error = block["is_error"] == true }
    end
  end
  return out
end

--- The service's agent: cosmic's, one session of sessions.db for each service session, made on its first prompt;
--- and what ends every session's task (a test's end).
function CloudServe.agent(r: Base.Run, f: CloudFake.Fake, model?: string): (CloudFake.Agent, function())
  local workers: mut {string: CloudServe.Worker} = {}
  local closed = false
  local function run_worker(sid: string, w: CloudServe.Worker)
    local values: mut {string: string} = {}
    if model ~= nil then values["--model"] = model end
    local got: Flags.Parsed = { set = { ["--new"] = true }, values = values, integers = {}, all = {}, given = {},
      words = {} }
    local code = Session.with_session(r, "cloud", got, function(s: Agent.Session): integer
      while not closed do
        local text = table.remove(w.inbox, 1)
        if text == nil then
          local _, _ = Clock.sleep(Clock.ms(20))
        else
          w.stop = false
          local function on(e: Agent.Event)
            if e.kind == "delta" and e.calls ~= true then
              CloudFake.event(f, sid, { seq = 0, at_ms = 0, kind = "text_delta", message_id = "live", text = e.text })
            elseif e.kind == "message" then
              for _, ev in ipairs(CloudServe.events_of(e.message, function(prefix: string): string
                return CloudFake.id(f, prefix)
              end)) do
                CloudFake.event(f, sid, ev)
              end
            end
          end
          local ok, why = Session.turn(r, s, on, Session.prompting(text), function(): boolean
            return w.stop
          end)
          local stopped = not ok and s.stopped
          CloudFake.finish(f, sid, if stopped then "interrupted" elseif ok then "completed" else "failed" end,
            if ok or stopped then nil else why end)
          -- The service's title: the namer's, after the first turn that went well.
          local h = f.sessions[sid]
          if ok and h ~= nil and h.session.title == "" and #s.messages > 0 then
            local said, _ = s:title()
            if said ~= nil and Name.ok(said) then
              CloudFake.titled(f, sid, said:match("^%s*(.-)%s*$") or said)
            end
          end
        end
      end
      return Base.OK
    end, nil, {})
    -- The session could not be opened, or the service ends: a turn still marked under way fails.
    CloudFake.finish(f, sid, "failed", "the agent's session ended (" .. tostring(code) .. ")")
  end
  local agent: CloudFake.Agent = {
    turn = function(sid: string, text: string)
      local w = workers[sid]
      if w == nil then
        local made: CloudServe.Worker = { inbox = {}, stop = false }
        workers[sid] = made
        made.task = Poll.spawn(function() run_worker(sid, made) end)
        w = made
      end
      w.inbox[#w.inbox + 1] = text
    end,
    interrupt = function(sid: string)
      local w = workers[sid]
      if w ~= nil then w.stop = true end
    end,
  }
  return agent, function()
    closed = true
    for _, w in pairs(workers) do
      w.stop = true
      local task = w.task
      if task ~= nil then local _, _ = task:join() end
    end
  end
end

--- Serves cosmic's agent on 127.0.0.1:`port` (0 picks one) until the process ends, saying the URL to start chats
--- against; the token where AGENTCLOUD_TOKEN is set.
function CloudServe.run(r: Base.Run, got: Flags.Parsed, port_text: string): integer
  local port = math.tointeger(tonumber(port_text))
  if port == nil or port < 0 or port > 65535 then
    r.complain("cloud: --serve takes a port (0 picks one), not " .. port_text)
    return Base.REFUSED
  end
  local token = Base.env_of(r)("AGENTCLOUD_TOKEN")
  local f = CloudFake.new({ token = if token ~= nil and token ~= "" then token else nil end })
  local agent, _ = CloudServe.agent(r, f, got.values["--model"])
  f.options.agent = agent
  local ok, why = Server.serve({
    listeners = { Net.tcp("127.0.0.1", port) },
    handle = function(req: Server.Request): Server.Reply return CloudFake.handle(f, req) end,
    on_ready = function(addresses: {Net.Address}, _: Net.Server)
      local first = addresses[1]
      if first ~= nil then
        r.io.out("AGENTCLOUD_URL=http://127.0.0.1:" .. tostring(first.port) .. "  (cosmic's agent; Ctrl-C ends it)")
      end
    end,
  })
  if not ok then
    r.complain("cloud: serving: " .. tostring(why))
    return Base.FAILED
  end
  return Base.OK
end

return CloudServe
