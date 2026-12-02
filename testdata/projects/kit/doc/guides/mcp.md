# MCP servers and clients

<!-- policy: loopback = { "127.0.0.1" }, profiles = { "cosmic" }, grants = { { path = "o/bin", letters = "rx" } } -->

The Model Context Protocol (MCP) lets a program offer tools, resources and
prompts to a model's host, and lets a host ask for them. [`cosmic.mcp.server`]
serves them and [`cosmic.mcp.client`] asks a server for them, over stdio or
Streamable HTTP. Both speak revision 2026-07-28 only. That revision is
stateless: there is no `initialize` and no session, and each request names
its version and the client's capabilities in its `_meta`.

This guide builds `notes`, a server that keeps short notes, tests it, asks it
from the shell, and then shows a sandboxed tool and a server behind OAuth.

## a server

A server is a spec given to [`McpServer.new`]. A tool is its listing and a
handler. The server checks the arguments against the tool's `inputSchema`
before the handler runs, so the handler can trust them. A tool with an
`outputSchema` returns [`Mcp.structured`], and the server checks that
too. A resource template names a family of resources, and `read` reads one
of them by its URI. A prompt fills in messages from its arguments, and
`complete` suggests values for an argument while a person types it.

```teal file=notes.tl
--- An MCP server of notes: a tool to add one and a tool to count them, each note a resource, and a prompt that
--- completes its argument.

local Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local McpServer = require("cosmic.mcp.server")

local record Notes
  --- A server that keeps its notes in memory, for as long as it runs.
  new: function(): McpServer.Instance
end

local STYLES <const>: {string} = { "brief", "bullets", "detailed" }

