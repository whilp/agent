--- The lines of `cosmic agent rpc`: one JSON object a line each way. A program (serve, an eval) writes a command
--- line to the session's standard input; the session writes event lines to its standard output. Its own events
--- (the session it is, a turn's end, an error, a new model or effort, a cleared context, a name, a session it
--- starts or tells, a proposal) are [`Protocol.Event`]s; a turn's events ([`cosmic.agent.show`]'s JSON lines of the
--- agent's events: text, delta, tool, result, message, request) come between them. Each line's `type` says what it
--- is.
---
---     local Protocol = require("cosmic.agent.protocol")
---     local line = Protocol.encode_command({ type = "prompt", text = "hi" })
---     print(line) -- {"text":"hi","type":"prompt"}
---     local e = assert(Protocol.decode_event('{"type":"end","ok":false,"error":"stopped"}'))
---     print(e.type, e.ok, e.error) -- end false stopped
--- @public

local Json = require("cosmic.json")

local record Protocol
  --- What a command asks: a turn of a prompt (`prompt`; `steer` while a turn runs, which goes into it; `follow_up`),
  --- the model or effort of the next turn (`model`, `effort`, each its `text`), the turn stopped (`abort`), the
  --- last turn resumed (`resume`), or the context emptied into an archived session (`clear`).
  enum CommandKind "prompt" "steer" "follow_up" "model" "effort" "abort" "resume" "clear" end

  --- A command to the session.
  record Command
    --- What it asks.
    type: CommandKind
    --- The prompt, or the model's or effort's name.
    text?: string
    --- A prompt's pictures, each `{"data": "<base64>"}`.
    images?: {Json.Value}
  end

  --- What an event tells. The session's own:
  ---
  --- - `session`: the session it is (`id`, `model`), and whether its last turn was cut short (`unfinished`); first.
  --- - `end`: a turn ended, well (`ok`) or not (`error`).
  --- - `error`: a command it refused (`error`).
  --- - `model`, `effort`: the next turn's (`model`, `effort`).
  --- - `cleared`: the context of `id` is empty again; what it held is session `into`.
  --- - `name`: session `id` is named `name`.
  --- - `spawn`: session `id` was made to do `task`; the reader runs it.
  --- - `tell`: session `from` (ref `from_ref`) tells session `id` `text`.
  --- - `propose`: proposal `id` asks the person to approve a `kind` of thing (see [`Protocol.ProposalKind`]).
  --- - `pin`: session `id` is pinned to the top of its list (`on`), or not.
  --- - `archive`: session `id` is archived (`on`), or brought back.
  --- - `project`: project `id` changed: renamed (`name`), or archived or brought back (`on`).
  ---
  --- And the reader's (serve's), in the same log: `proposal` (proposal `id` was answered: `status`, `note`),
  --- `large` (an event of type `of` was `bytes` long, too long to keep) and `exit` (the session's process ended:
  --- `why`).
  enum EventKind "session" "end" "error" "model" "effort" "cleared" "name" "spawn" "tell" "propose" "proposal"
    "large" "exit" "pin" "archive" "project" end

  --- What a proposal asks: a restart onto `task` (a tool's path; "" for the same), a project named `task`, a change
  --- to the config of session `target`, or a new session to do `task`.
  enum ProposalKind "restart" "project" "change" "new" end

  --- An event of the session, or of its reader. Each kind ([`Protocol.EventKind`]) has some of the fields.
  record Event
    --- What it tells.
    type: EventKind
    --- The session (session, cleared, name, spawn, tell) or the proposal (propose, proposal).
    id?: integer
    --- session: its last turn was cut short.
    unfinished?: boolean
    --- session, model: the model.
    model?: string
    --- effort: the effort.
    effort?: string
    --- end: the turn went well.
    ok?: boolean
    --- end, error: what went wrong.
    error?: string
    --- cleared: the archived session that holds what the context held.
    into?: integer
    --- name: the session's name.
    name?: string
    --- spawn, propose: the task.
    task?: string
    --- tell: the session that tells.
    from?: integer
    --- tell: its ref ("web/2").
    from_ref?: string
    --- tell: what it tells.
    text?: string
    --- propose: what it asks.
    kind?: ProposalKind
    --- propose: the session whose config changes; 0 for none.
    target?: integer
    --- propose: why.
    reason?: string
    --- propose: the change, a line each.
    lines?: {string}
    --- propose: what the change lets the session do that it could not, a line each.
    wider?: {string}
    --- proposal: approved, denied or failed.
    status?: string
    --- proposal: what came of it.
    note?: string
    --- large: the type of the event cut.
    of?: string
    --- large: its length.
    bytes?: integer
    --- exit: why the process ended.
    why?: string
    --- pin, archive, project: pinned or archived (true), or not.
    on?: boolean
  end

  encode_command: function(c: Command): string
  decode_command: function(line: string): Command?, string
  encode_event: function(e: Event): string
  decode_event: function(line: string): Event?, string
  event_of: function(object: {string: Json.Value}): Event?
  kind: function(line: string): string
end

local COMMANDS <const>: {string: Protocol.CommandKind} = {
  prompt = "prompt", steer = "steer", follow_up = "follow_up", model = "model", effort = "effort", abort = "abort",
  resume = "resume", clear = "clear",
}

local EVENTS <const>: {string: Protocol.EventKind} = {
  session = "session", ["end"] = "end", error = "error", model = "model", effort = "effort", cleared = "cleared",
  name = "name", spawn = "spawn", tell = "tell", propose = "propose", proposal = "proposal", large = "large",
  exit = "exit", pin = "pin", archive = "archive", project = "project",
}

local PROPOSALS <const>: {string: Protocol.ProposalKind} = {
  restart = "restart", project = "project", change = "change", new = "new",
}

local function encoded(object: {string: Json.Value}): string
  local text, why = Json.encode(object)
  return text or assert(Json.encode({ type = "error", error = "not encoded: " .. tostring(why) }))
end

local function strings(list?: {string}): {Json.Value}?
  if list == nil then return nil end
  local out: mut {Json.Value} = {}
  for _, s in ipairs(list) do
    out[#out + 1] = s
  end
  return Json.array(out)
end

local function strings_of(v?: Json.Value): {string}?
  local list = Json.array_of(v)
  if list == nil then return nil end
  local out: mut {string} = {}
  for _, one in ipairs(list) do
    local s = Json.string_of(one)
    if s ~= nil then out[#out + 1] = s end
  end
  return out
end

--- The line of command `c`.
function Protocol.encode_command(c: Protocol.Command): string
  local object: mut {string: Json.Value} = { type = c.type }
  local text, images = c.text, c.images
  if text ~= nil then object["text"] = text end
  if images ~= nil then object["images"] = Json.array(images) end
  return encoded(object)
end

--- The command `line` holds, or nil and why: where it is no JSON object, names no command, or has a `text` that is
--- no string or `images` that are no list.
function Protocol.decode_command(line: string): Protocol.Command?, string
  local object, bad = Json.decode_object(line)
  if object == nil then return nil, "not a JSON object: " .. tostring(bad) end
  local kind = COMMANDS[Json.string_of(object["type"]) or ""]
  if kind == nil then
    return nil, "not a command: prompt, steer, follow_up, model, effort (each with text), abort, resume or clear"
  end
  local text, images = object["text"], object["images"]
  if text ~= nil and not (text is string) then return nil, kind .. ": text is a string" end
  local list = Json.array_of(images)
  if images ~= nil and list == nil then return nil, "images is a list" end
  return { type = kind, text = if text is string then text else nil end, images = list }, ""
end

--- The line of event `e`.
function Protocol.encode_event(e: Protocol.Event): string
  local object: mut {string: Json.Value} = { type = e.type }
  local function put(key: string, value?: Json.Value)
    if value ~= nil then object[key] = value end
  end
  put("id", e.id)
  put("unfinished", e.unfinished)
  put("model", e.model)
  put("effort", e.effort)
  put("ok", e.ok)
  put("error", e.error)
  put("into", e.into)
  put("name", e.name)
  put("task", e.task)
  put("from", e.from)
  put("from_ref", e.from_ref)
  put("text", e.text)
  put("kind", e.kind)
  put("target", e.target)
  put("reason", e.reason)
  put("lines", strings(e.lines))
  put("wider", strings(e.wider))
  put("status", e.status)
  put("note", e.note)
  put("of", e.of)
  put("bytes", e.bytes)
  put("why", e.why)
  put("on", e.on)
  return encoded(object)
end

--- The event a decoded line holds; nil where its `type` is no [`Protocol.EventKind`] (a turn's event). A field of the
--- wrong JSON type is left out.
function Protocol.event_of(object: {string: Json.Value}): Protocol.Event?
  local kind = EVENTS[Json.string_of(object["type"]) or ""]
  if kind == nil then return nil end
  return {
    type = kind,
    id = Json.integer_of(object["id"]),
    unfinished = Json.boolean_of(object["unfinished"]),
    model = Json.string_of(object["model"]),
    effort = Json.string_of(object["effort"]),
    ok = Json.boolean_of(object["ok"]),
    error = Json.string_of(object["error"]),
    into = Json.integer_of(object["into"]),
    name = Json.string_of(object["name"]),
    task = Json.string_of(object["task"]),
    from = Json.integer_of(object["from"]),
    from_ref = Json.string_of(object["from_ref"]),
    text = Json.string_of(object["text"]),
    kind = PROPOSALS[Json.string_of(object["kind"]) or ""],
    target = Json.integer_of(object["target"]),
    reason = Json.string_of(object["reason"]),
    lines = strings_of(object["lines"]),
    wider = strings_of(object["wider"]),
    status = Json.string_of(object["status"]),
    note = Json.string_of(object["note"]),
    of = Json.string_of(object["of"]),
    bytes = Json.integer_of(object["bytes"]),
    why = Json.string_of(object["why"]),
    on = Json.boolean_of(object["on"]),
  }
end

--- The event `line` holds, or nil and why: where it is no JSON object, or a turn's event (its `type` no
--- [`Protocol.EventKind`]).
function Protocol.decode_event(line: string): Protocol.Event?, string
  local object, bad = Json.decode_object(line)
  if object == nil then return nil, "not a JSON object: " .. tostring(bad) end
  local e = Protocol.event_of(object)
  if e == nil then return nil, "not an event of the session: " .. tostring(object["type"]) end
  return e, ""
end

--- The `type` of any line, a command, an event or a turn's event; "" where it has none.
function Protocol.kind(line: string): string
  local object, _ = Json.decode_object(line)
  return if object ~= nil then Json.string_of(object["type"]) or "" else "" end
end

return Protocol
