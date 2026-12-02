--- [`McpServer.command`]: a tool that is this program run on a script under a policy, which reads what the policy
--- grants and nothing else of the server's. Every call starts a child under a policy, which a host with no sandbox
--- to give cannot: the module is skipped where Linux refuses it.

local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local McpServer = require("cosmic.mcp.server")
local Proc = require("cosmic.proc")
local Sandbox = require("cosmic.sandbox")
local Test = require("cosmic.test")
local ChildPolicy = require("build.child_policy_fixture")
local searchable = require("build.searchable")

Test.policy{
  profiles = { "cosmic" },
  grants = { { path = "o/bin", letters = "rx" } },
  env = { "TMPDIR" },
  requires = { "sandbox" },
}

--- The tool's script: it reads the file its arguments name and prints it, or says it cannot.
local TOOL <const> = [[
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Stream = require("cosmic.stream")
return function(_: {string}): integer
  local text = assert(Stream.read_all(Stream.from_fd(Fs.stdin)))
  local args = assert(Json.decode_object(text))
  local path = args["path"]
  if not path is string then return 2 end
  local got, _ = Fs.read(path)
  if got == nil then
    local _, _ = Fs.put(Fs.stderr, "cannot read " .. path)
    return 3
  end
  local _, _ = Fs.put(Fs.stdout, got)
  return 0
--- A directory every user may write, with the tool's script and a file it may read in it, and a secret beside it.
local function laid_out(tmp: string): string
--- The tool over `work`, held to reading and writing there.
local function tool(work: string, policy?: Sandbox.Policy, timeout_ns?: integer): McpServer.ToolSpec
--- A call made here, not for a client: no progress to send, never cancelled.
local function bare(): McpServer.Call
--- What the tool returns for `path`; skips the test where the host gives no sandbox.
local function called(spec: McpServer.ToolSpec, path: string): Mcp.ToolResult
    error("Test.skip ends the test where it is called")

local function text_of(r: Mcp.ToolResult): string
local function test_a_tool_reads_what_its_policy_grants_and_nothing_else(tmp: string)
local function test_a_server_calls_the_command_for_a_client(tmp: string)
local function test_a_call_past_its_time_is_an_error(tmp: string)
local function test_a_spec_it_cannot_run_raises()
local function test_a_failed_start_gives_its_place_back(tmp: string)
local function test_what_a_tool_prints_is_held_to_text_and_a_limit(tmp: string)
local Fs = require("cosmic.fs")
local Stream = require("cosmic.stream")
local function test_the_program_sees_none_of_the_servers_environment(tmp: string)
