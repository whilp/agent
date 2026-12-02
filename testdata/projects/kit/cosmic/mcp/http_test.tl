--- [`cosmic.mcp.server`]'s Streamable HTTP handler under
--- [`cosmic.http.server`] on the worker's loopback, asked by
--- [`cosmic.mcp.client`] and by requests written by hand, in one run.

local Client = require("cosmic.mcp.client")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local HttpServer = require("cosmic.http.server")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Server = require("cosmic.mcp.server")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")

Test.policy{ loopback = { "127.0.0.1" } }

local WAIT <const> = Clock.seconds(20)
local TOKEN <const> = "0123456789abcdef-token"

local function count_tool(): Server.ToolSpec
  local schema: {string: Json.Value} = {
    type = "object",
    properties = { n = { type = "integer", ["x-mcp-header"] = "N" } },
  }
  return {
    tool = { name = "count", inputSchema = schema },
    call = function(_: {string: Json.Value}, _: Server.Call): (Mcp.ToolResult) | (nil, Failure)
      return Mcp.result({ "ok" })
    end,
  }
end

local function region_tool(): Server.ToolSpec
  local schema: {string: Json.Value} = {
    type = "object",
    properties = { region = { type = "string", ["x-mcp-header"] = "Region" }, query = { type = "string" } },
  }

local function server(): Server.Instance
--- URL, then stops.
local function serving(handle: function(HttpServer.Request): HttpServer.Reply, client: function(url: string))
local function test_the_client_calls_tools_over_http_with_its_token()
--- A hand-written POST to `url`.
local function post(url: string, body: string, headers: {string: string}): Http.Body
local function test_the_handler_refuses_what_the_transport_refuses()
    local count = '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"count","arguments":{"n":42},' .. META .. "}}"
    local function counted(header: string): integer
local function test_the_client_reads_a_response_sent_as_events()
local function test_a_header_the_protocol_sets_cannot_be_given()
local function test_headers_go_over_plain_http_only_to_a_loopback_host()
