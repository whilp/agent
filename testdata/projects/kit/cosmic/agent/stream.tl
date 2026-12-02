--- @public
--- A streamed reply of the Messages API (`"stream": true`), read as
--- server-sent events and put back together as the message the API
--- sends without a stream: its content blocks whole, a tool call's
--- input decoded, the usage of its start and its end in one.
---
---     local message, why = Stream.message(read, function(piece) first = Clock.now_ns() end)

local Json = require("cosmic.json")
local Sse = require("cosmic.sse")

local record Stream
  --- Reads the next bytes of the stream: nil and "" at its end, nil and
  --- why where it failed.
  type Read = function(): string?, string

  --- One piece of a content block as it streams in.
  record Piece
    --- The index of the block it belongs to.
    index: integer
    --- The API's type of the piece, such as "text_delta", "input_json_delta" or "thinking_delta".
    kind: string
    --- The words of a "text_delta"; nil for any other piece.
    text?: string
  end
end

--- A copy of `v`, an object, that may be changed; empty where `v` is none.
local function copy(v?: Json.Value): mut {string: Json.Value}
  local out: mut {string: Json.Value} = {}
  local from, _ = Json.to_object(v)
  for k, x in pairs(from or {}) do
    out[k] = x
  end
  return out
end

--- The message streamed by `read`, or nil and why. `delta` is told of
--- each piece of content ([`Stream.Piece`]) as it comes, the first of them first.
function Stream.message(read: Stream.Read, delta?: function(piece: Stream.Piece)): {string: Json.Value}?, string
  --- Acts on one event's data: false and why where the stream says it failed.
  local function act(data: string): boolean, string
