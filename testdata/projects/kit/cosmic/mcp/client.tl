--- A Model Context Protocol client ([`cosmic.mcp`], revision 2026-07-28):
--- it lists and calls a server's tools, reads its resources and gets
--- its prompts, over stdio ([`McpClient.spawn`], [`McpClient.stdio`]) or
--- Streamable HTTP ([`McpClient.http`]).
---
---     local Child = require("cosmic.child")
---     local McpClient = require("cosmic.mcp.client")
---
---     local session = assert(McpClient.spawn({ "./adder" }, { timeout_ns = Child.FOREVER }))
---     for _, tool in ipairs(assert(session:tools())) do print(tool.name) end
---     local said = assert(session:call("add", { a = 1, b = 2 }))
---     print(assert(said.content[1]).text)
---     assert(session:close())
---
--- The protocol is stateless, so there is no handshake: each request
--- carries the protocol version and the client's capabilities, and a
--- session is only where requests go. A server that speaks another
--- revision responds to the first request with the versions it speaks,
--- which the failure names.
---
--- Every fallible call returns its value, or nil and a [`Failure`]:
--- `code` holds the JSON-RPC code where the server refused the request
--- ([`Mcp.METHOD_NOT_FOUND`], [`Mcp.UNSUPPORTED_VERSION`]), and nil where
--- the request never got a response (a pipe closed, a connection
--- refused, a timeout).
---
--- A tool's result, a resource's text and a prompt are what the server
--- says, and a model reads them: treat them as untrusted input, as the
--- tools' descriptions and annotations are. A server started with
--- [`McpClient.spawn`] runs with this program's rights unless
--- `opts.sandbox` holds it to less ([`cosmic.sandbox`]): start one you
--- did not write under a policy that grants what it needs and no more.
--- @public

local Child = require("cosmic.child")
local Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local JsonSchema = require("cosmic.jsonschema")
local Mcp = require("cosmic.mcp")
local McpOAuth = require("cosmic.mcp.oauth")
local Net = require("cosmic.net")
local Stream = require("cosmic.stream")
local String = require("cosmic.string")
local Url = require("cosmic.url")
local wire = require("cosmic.mcp.wire")
  -- TODO: once Failure has a kind (the API audit's finding 2), give a
