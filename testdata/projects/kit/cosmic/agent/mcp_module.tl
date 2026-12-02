--- @public
--- The module a snippet of cosmic agent's `run` tool requires to call an MCP server's tools as typed functions: for the
--- server `notes`, `require("mcp.notes")`. Each tool is a function of the module, its arguments a record made of the
--- tool's `inputSchema`, and its result a record made of its `outputSchema` where it lists one that a record can
--- hold, or else a [`Host.Result`]:
---
---     local notes = require("mcp.notes")
---     print(notes.search({ query = "teal" }).text)
---
--- A wrong argument is refused before the snippet runs, as any type error is; a call that fails raises, as
--- [`Host.tool`] does. [`Host.declaration`] shows a server's
--- module. The worker makes it at the first snippet that requires it, from the tools the server lists then.
---
--- A schema of a shape a record cannot hold is read as [`Json.Value`]: a member whose name is no Teal name, `anyOf`,
--- `oneOf`, `allOf`, `$ref`, or a list of types other than one and "null". A member of an output that may be null is
--- optional, as the client reads a null: absent. A schema of `properties` and no `type` is an object's.

local Json = require("cosmic.json")

local record McpModule
  --- What [`McpModule.made`] makes of a server's tools.
  record Made
    --- The name a snippet requires: "mcp." and the server's name.
    module: string
    --- The Teal the checker reads of the module: its records and functions, with no code.
    teal: string
    --- Each function of the module, in the order the server listed its tool.
    functions: {Function}
  end

  --- A function of a module: its name, the tool it calls, and how.
  record Function
    --- Its name in the module: the tool's, each byte Teal cannot name with turned into `_`.
    name: string
    --- The name of the tool it calls, as the server lists it.
    tool: string
    --- Whether it returns the tool's `structuredContent` ([`Host.structured`]), not a [`Host.Result`] ([`Host.tool`]).
    structured: boolean
    --- The tool's `inputSchema`, which [`McpModule.shaped`] reads its arguments by.
    input: {string: Json.Value}
--- Whether `name` can name a member or a function.
local function teal_name(name: string): boolean
--- `text` on one line: its runs of white space each a space.
local function one_line(text: string): string
--- The doc comment of `schema`'s description, at `indent`, or "" for none.
local function doc_of(schema: {string: Json.Value}, indent: string): string
--- `name` as a type's name: each part between `_` begun with a capital.
local function pascal(name: string): string
--- A name for a record from `base` that no record of `records` took.
local function fresh(records: Records, base: string): string
--- `properties` and no type is an object's.
local function one_type(schema: {string: Json.Value}): (string?, boolean)
--- after a reserved word.
local function function_name(name: string): string
--- The Teal of the module `local_name` of the MCP server `server`, holding `body`: its records and its functions.
local function module_of(server: string, local_name: string, body: string): string
