--- @public
--- The MCP servers cosmic agent reaches for the snippets its `run` tool runs ([`cosmic.agent.host`]): read from a
--- config, started on the first call to each, and ended with the session. A snippet calls a server's tool through the
--- agent, which holds the session to the server, so the worker's sandbox stays as it is.
---
--- The config is JSON, a server a key of `servers`:
---
---     {"servers": {
---       "notes": {"command": ["/usr/local/bin/notes-mcp", "--dir", "/home/me/notes"],
---                 "policy": {"grants": [{"path": "/home/me/notes", "letters": "r"}]}},
---       "docs":  {"url": "https://docs.example.com/mcp"},
---       "mine":  {"command": ["/home/me/bin/my-server"], "sandbox": "off"}
---     }}
---
--- A program is named by its absolute path, and one in the session's working directory, which the tools write, is
--- not run. A server with a `command` runs under a sandbox by default: the "system" profile, a /tmp of its own and its own
--- program, merged with the `policy` given ([`PolicyJson.decode`]'s fields: grants, connect, env, ...).
--- So it reaches no file of the user's, no host and no key of the environment but those its policy names. `"sandbox":
--- "off"` runs it with the agent's rights and its whole environment, the API key too: only for a server the user
--- trusts as the agent itself. A server with a `url` is reached over Streamable HTTP from the agent. A name is
--- lower-case letters, digits and `_`, from a letter. `description` says what the server is for, which the model
--- reads.
---
--- What a server replies is untrusted input, as its tools' descriptions are: the snippet and the model read it. So is
--- the end of its standard error, which a call that gets no reply tells, with the values of the environment variables
--- its policy passes put as their names.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local type Mcp = require("cosmic.mcp")
local McpClient = require("cosmic.mcp.client")
local Poll = require("cosmic.poll")
local PolicyJson = require("cosmic.policy")
local Sandbox = require("cosmic.sandbox")
local String = require("cosmic.string")

--- The policy a server with a command runs under, before its config's.
local function default_policy(): Sandbox.Policy
--- The server `name` the config's `entry` says, or nil and why it says none.
local function server_of(name: string, entry: Json.Value): AgentMcp.Server?, string
--- The servers the config `text` names, or why it names none: a key it does not know, a name or a policy it refuses.
local function decode(text: string): ({AgentMcp.Server}) | (nil, Failure)
--- The session to the server `name` of `set`, started where none is.
local function session_of(set: AgentMcp.Set, name: string): (McpClient.Session) | (nil, Failure)
--- stderr while its stdout is read, up to its capture limit; this keeps the end alone, and reads on while a call is out.
local function draining(set: AgentMcp.Set, name: string, f?: function(), wait_ns?: integer)
  if raised ~= nil then error(raised, 0) end
--- brackets, and each control byte but a newline and a tab taken out: what a crashed server printed may hold its key.
local function told_of(server: AgentMcp.Server?, text: string): string
--- read until it ends or LAST_READ passes: a server that ended has said why there. What it wrote is untrusted input.
local function unanswered(set: AgentMcp.Set, name: string, why: string): string
--- step, and the next starts it again.
local function ended(set: AgentMcp.Set, name: string)
--- `value`, a record or a list of records the client got, as the text of its JSON.
local function json_text(value: any): (string) | (nil, Failure)
--- the new one's. Calls out after the reader's ended read none until the next starts: the child queues it meanwhile.
local function out_to(set: AgentMcp.Set, name: string, session: McpClient.Session, f: function())
  if not ok then error(err, 0) end
