--- The JSON the protocol sends each record of [`cosmic.mcp`] as: a tool as `tools/list` lists it, a tool's result as
--- the server sends it for `tools/call`, and the rest, each a [`Json.Value`] for [`Json.encode`]. A program that
--- prints or keeps what a server sent writes it with these, as `cosmic mcp` does; [`cosmic.mcp.server`] sends the
--- same.
---
---     local tools = assert(session:tools())
---     print(assert(Json.encode(McpJson.list(tools, McpJson.tool))))
--- @public

local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local wire = require("cosmic.mcp.wire")

local record McpJson
end

--- `t` as `tools/list` lists it.
function McpJson.tool(t: Mcp.Tool): Json.Value
  return wire.tool(t)
end

--- `r` as the server sends it for `tools/call`.
function McpJson.tool_result(r: Mcp.ToolResult): Json.Value
  return wire.tool_result(r)
end

--- `r` as `resources/list` lists it.
function McpJson.resource(r: Mcp.Resource): Json.Value
  return wire.resource(r)
end

--- `t` as `resources/templates/list` lists it.
function McpJson.template(t: Mcp.ResourceTemplate): Json.Value
  return wire.template(t)
end

--- `c`, one of what the server sends for `resources/read`.
function McpJson.contents(c: Mcp.ResourceContents): Json.Value
  return wire.contents(c)
end
