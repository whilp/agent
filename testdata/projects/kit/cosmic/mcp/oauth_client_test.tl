--- [`cosmic.mcp.oauth`] through [`McpClient.http`]: a client signs in to a resource server at a fake authorization
--- server on the worker's loopback, with PKCE and a redirect to its own listener; it refreshes a refused token, steps
--- up for a tool that needs more scopes, and refuses a redirect whose state is not its own.

local Client = require("cosmic.mcp.client")
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Http = require("cosmic.http")
local HttpServer = require("cosmic.http.server")
local Jose = require("cosmic.jose")
local Json = require("cosmic.json")
local Key = require("cosmic.key")
local Mcp = require("cosmic.mcp")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Server = require("cosmic.mcp.server")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")
local Url = require("cosmic.url")

Test.policy{ loopback = { "127.0.0.1" } }

local WAIT <const> = Clock.seconds(20)

local signer = Key.generate("p256")
local published = assert(Jose.key(Jose.jwk(signer.public, "k")))

local function instance(): Server.Instance
  return Server.new{ info = { name = "guarded", version = "1" }, tools = {
    {
      tool = { name = "read", inputSchema = Mcp.object_schema({}) },
      scopes = { "files:read" },
      call = function(_: {string: Json.Value}, call: Server.Call): (Mcp.ToolResult) | (nil, Failure)
        return Mcp.result({ "read for " .. assert(call.grant).subject })
      end,
    },
    {
      tool = { name = "write", inputSchema = Mcp.object_schema({}) },

local function json_reply(status: integer, value: {string: Json.Value}): HttpServer.Reply
--- A fake authorization server at `base` beside an MCP endpoint at `base .. "/mcp"`.
local function serving(base: string, seen: Seen): function(HttpServer.Request): HttpServer.Reply
    end } }
  local function issue(scope: string, refreshing?: boolean): {string: Json.Value}
--- `tamper` changing the redirect first where given; `opened` counts the sign-ins shown.
local function client(resource: string, opened: mut {integer}, tamper?: function(string): string): Client.Session
local function test_a_client_signs_in_refreshes_and_steps_up()
