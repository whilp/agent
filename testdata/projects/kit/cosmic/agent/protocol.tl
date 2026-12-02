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

local function encoded(object: {string: Json.Value}): string

local function strings(list?: {string}): {Json.Value}?

local function strings_of(v?: Json.Value): {string}?
  local object: mut {string: Json.Value} = { type = e.type }
  local function put(key: string, value?: Json.Value)
