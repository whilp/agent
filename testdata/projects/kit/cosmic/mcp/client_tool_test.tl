--- [`Client.spawn`] with a server that is a process of this program,
--- run `--standalone` ([`build.standalone`]) on a script that serves
--- stdio.

local Child = require("cosmic.child")
local Client = require("cosmic.mcp.client")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")
local _ = require("build.standalone")
--- What the server script requires, as the standalone run loads it.
local type _ = require("cosmic.mcp.server")

--- The next line of `lines`: raises where they ended or failed.
local function line_of(lines: Stream.Lines): string
  local line, why = lines:read()
  if line == nil then error(tostring(why), 2) end
  if line == false then error("the lines ended", 2) end
  return line
end

Test.policy{ profiles = { "cosmic" }, loopback = { "127.0.0.1" } }

local function test_a_spawned_server_is_asked_and_ended(tmp: string)
  local script = tmp .. "/server.tl"
  assert(Fs.write(script, [[
local Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local Server = require("cosmic.mcp.server")
return function(_: {string}): integer
  local server = Server.new{
    info = { name = "spawned", version = "1" },
    tools = { {
      tool = { name = "twice", inputSchema = Mcp.object_schema({ n = { type = "integer" } }, { "n" }) },
      call = function(args: {string: Json.Value}, _: Server.Call): (Mcp.ToolResult) | (nil, Failure)
        local n = math.tointeger(args["n"])
        if n == nil then return nil, Failure.new("n must be an integer") end
        return Mcp.result({ tostring(n * 2) })
local function test_a_main_serves_http_with_a_token_from_the_environment(tmp: string)
local Server = require("cosmic.mcp.server")
