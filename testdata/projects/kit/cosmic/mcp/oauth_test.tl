--- [`cosmic.mcp.server`] as an OAuth 2.1 resource server over HTTP on the worker's loopback: its protected
--- resource metadata, the 401 that points a client at it, a JWT access token for this endpoint and no other, and
--- the 403 that names the scopes a tool needs.

local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local HttpServer = require("cosmic.http.server")
local Jose = require("cosmic.jose")
local Json = require("cosmic.json")
local Key = require("cosmic.key")
local Mcp = require("cosmic.mcp")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Server = require("cosmic.mcp.server")
local Test = require("cosmic.test")

Test.policy{ loopback = { "127.0.0.1" } }

local WAIT <const> = Clock.seconds(20)
local ISSUER <const> = "https://auth.example.com"

local signer = Key.generate("p256")
local published = assert(Jose.key(Jose.jwk(signer.public, "k")))

--- An access token from the issuer for `audience`, granting `scope`, of `typ` "at+jwt" unless `typ` says otherwise.
local function token(audience: string, scope: string, issuer?: string, typ?: string, life?: integer): string
  local now = Clock.now_ns() // 1000000000
  return Jose.sign(signer, { iss = issuer or ISSUER, sub = "ada", aud = audience, scope = scope, exp = now + (life or 300),
    iat = now }, { typ = typ or "at+jwt", kid = "k" })
end

local function instance(): Server.Instance
  return Server.new{ info = { name = "guarded", version = "1" }, tools = {
    {
      tool = { name = "read", inputSchema = Mcp.object_schema({}) },
      call = function(_: {string: Json.Value}, call: Server.Call): (Mcp.ToolResult) | (nil, Failure)
        local grant = assert(call.grant)
        return Mcp.result({ "read for " .. grant.subject })
      end,
--- A hand-written call of `tool` to `url` with `bearer`, where given; with `progress`, asked for as a stream.
local function call(url: string, tool: string, bearer?: string, progress?: boolean): Http.Body
local function test_a_resource_server_points_at_its_metadata_and_takes_only_its_tokens()
local function test_a_resource_server_that_does_not_hold_raises()
  local verify = Server.jwt{ issuer = ISSUER, keys = { published } }
  local function raises(oauth: Server.OAuth, says: string)
