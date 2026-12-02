--- The Model Context Protocol, revision 2026-07-28: the types its
--- messages carry, its error codes, and the rules both ends share.
--- [`cosmic.mcp.server`] speaks it as a server and [`cosmic.mcp.client`]
--- as a client, each over stdio (one JSON-RPC message a line) or
--- Streamable HTTP (one POST a message).
---
--- This revision is stateless: there is no `initialize` and no
--- session. Every request names its protocol version and the client's
--- capabilities in its `_meta`, and a server handles each one on its
--- own. A peer that speaks only an earlier revision (2025-11-25 or
--- before) cannot talk to these: the server refuses its `initialize`
--- naming the version it speaks, and the client fails on such a server
--- with the reply it got.
---
--- The records here use the protocol's own field names (`inputSchema`,
--- `mimeType`, `isError`), so a field reads as the specification
--- writes it. A JSON value of no fixed shape -- a tool's schemas, its
--- structured result -- is a [`Json.Value`].
---
---     local tool: Mcp.Tool = {
---       name = "add",
---       description = "Adds two integers.",
---       inputSchema = Mcp.object_schema({ a = { type = "integer" }, b = { type = "integer" } }, { "a", "b" }),
---     }
---     local said = Mcp.text("3")
---     assert(said.type == "text" and said.text == "3")
--- @public

local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local String = require("cosmic.string")

local record Mcp
  --- Who a message is from in a prompt, or who content is for.
  enum Role
    "user"
    "assistant"
  end

