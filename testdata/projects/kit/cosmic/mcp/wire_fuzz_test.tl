--- Fuzz properties for what [`cosmic.mcp`] reads from a peer it does not trust: [`wire.message`] and the decoders of
--- each result, the event stream splitter, the `Bearer` challenge parser, and a server's reply to any text. Each is
--- total, returning for whatever it is handed and never raising, and the splitter gives the events a stream holds
--- however it is cut. `FUZZ_SEED` and `FUZZ_ITERS` pick the inputs (cosmic/fuzz.tl).

local Failure = require("cosmic.failure")
local Fuzz = require("cosmic.fuzz")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local Server = require("cosmic.mcp.server")
local wire = require("cosmic.mcp.wire")

--- Messages as a peer sends them, to mutate.
local MESSAGES <const>: {string} = {
  '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"},' ..
    '"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}',
  '{"jsonrpc":"2.0","id":"a","result":{"tools":[{"name":"echo","inputSchema":{"type":"object"}}],"nextCursor":"2"}}',
  '{"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"bad","data":{"x":[1,2]}}}',
  '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":"p","progress":1,"total":2}}',
  '{"jsonrpc":"2.0","id":3,"result":{"resultType":"input_required","inputRequests":{"k":{"method":"elicitation/create",' ..
    '"params":{"mode":"form","message":"name?","requestedSchema":{"type":"object","properties":{"n":{"type":"string"}}}}}},' ..
    '"requestState":"s"}}',
}

--- Results as a server sends them, to mutate and hand each decoder.
local RESULTS <const>: {string} = {
  '{"tools":[{"name":"echo","description":"d","inputSchema":{"type":"object"},"outputSchema":{"type":"object"},' ..
    '"annotations":{"readOnlyHint":true}}],"nextCursor":"c"}',
  '{"content":[{"type":"text","text":"hi"},{"type":"image","data":"AA==","mimeType":"image/png"}],' ..
    '"structuredContent":{"a":1},"isError":false}',
  '{"contents":[{"uri":"file:///a","mimeType":"text/plain","text":"x"},{"uri":"file:///b","blob":"AA=="}]}',
  '{"description":"p","messages":[{"role":"user","content":{"type":"text","text":"hi"}}]}',
  '{"serverInfo":{"name":"s","version":"1"},"supportedVersions":["2026-07-28"],"capabilities":{"tools":{}}}',
  '{"resultType":"input_required","inputRequests":{"k":{"method":"elicitation/create","params":{"mode":"url",' ..
    '"message":"go","url":"https://example.com/x"}}},"requestState":"s"}',
  '{"action":"accept","content":{"n":"ada","ok":true,"k":3}}',
  '{"completion":{"values":["python","perl"],"total":2,"hasMore":false}}',
  '{"ref":{"type":"ref/resource","uri":"repo://{owner}/{name}"},"argument":{"name":"name","value":"co"},' ..
    '"context":{"arguments":{"owner":"will"}}}',
}
--- Whether a refusal says why.
local function said(why?: Failure): boolean

local function fuzz_message_is_total(): Fuzz.Target

local function fuzz_decoders_are_total(): Fuzz.Target
--- piece of size 0 is an empty chunk.
local function split(text: string, cuts: {integer}): {string}?
local function test_events_are_read_as_the_format_has_them()
local function test_events_are_read_as_the_format_has_them()
  local function same(a: {string}, b: {string}): boolean
