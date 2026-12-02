--- A streamed reply put back together into the message it streams.

local Json = require("cosmic.json")
local Streamed = require("cosmic.agent.stream")
local Test = require("cosmic.test")

Test.policy{}

local function test_a_streamed_reply_is_put_back_together()
  local function reading(text: string): Streamed.Read
    local left: string? = text
    return function(): string?, string
      local piece = left
      left = nil
      return piece, ""
    end
  end
  local wire = "event: message_start\r\ndata: {\"type\":\"message_start\",\"message\":{\"id\":\"m\"," ..
    "\"usage\":{\"input_tokens\":5}}}\r\n\r\n" ..
    "data: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\n" ..
    "event: ping\ndata: {\"type\":\"ping\"}\n\n" ..
    "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"citations_delta\"," ..
    "\"citation\":{\"cited_text\":\"c\"}}}\n\n" ..
    "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"hé\"}}\n\n" ..
    "data: {\"type\":\"content_block_stop\",\"index\":0}\n\n" ..
    "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"},\"usage\":{\"output_tokens\":2}}\n\n" ..
    "data: {\"type\":\"message_stop\"}\n\n"
  local deltas = 0
  local words: mut {string} = {}
  local m = assert(Streamed.message(reading(wire), function(piece: Streamed.Piece)
    deltas = deltas + 1
    local w = piece.text
    if w ~= nil then words[#words + 1] = w end
  end))
  -- Only a text delta carries words; a citation's delta carries none.
  assert(#words == 1 and words[1] == "hé", table.concat(words, "|"))
  local text = assert(Json.encode(m))
  assert(deltas == 2 and text == '{"content":[{"citations":[{"cited_text":"c"}],"text":"hé","type":"text"}],' ..
      '"id":"m","stop_reason":"end_turn","usage":{"input_tokens":5,"output_tokens":2}}', text)
  local failed, why = Streamed.message(reading(wire:sub(1, 200) .. "\n\ndata: {\"type\":\"error\",\"error\":" ..
