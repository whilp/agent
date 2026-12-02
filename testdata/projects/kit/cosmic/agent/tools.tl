--- @public
--- The tool of `cosmic agent`: run, which checks and runs a program of cosmic, a snippet, in the session's worker
--- (`cosmic docs cosmic.agent.worker`), under the session's sandbox. The model has no other: it reads, edits and writes
--- files, and runs programs where the session lets it, through the snippet's Host (`cosmic docs cosmic.agent.host`):
--- one environment, not a tool for each thing.
---
---     run    code, timeout?, output_bytes?
---       what it printed, its start and end past 4KB, and the JSON of
---       what it returned; a refused snippet's result is the checker's
---       lines; 120 seconds unless the model says, after which the
---       worker ends
---
--- Each call's whole output is kept in sessions.db (`cosmic agent help
--- files`). Where a call's text is cut, the model reads the id of the
--- whole, so it pulls back what it needs and no more, in a snippet of
--- run: with Host.output, or with Host.history, a read-only query that
--- can use substr() or FTS5 (MATCH, snippet()) over every session's outputs.
---
--- A tool is a value ([`Tools.Tool`]): an agent's `tools` is the list it offers, [`Tools.all`] by default, and a
--- program of its own may add one, for the model or for code to call ([`Host.use`]).
---
---     local agent = Agent.new({ sign = sign, cwd = cwd, tools = Tools.all() })
---
--- A tool that fails says why to the model, which goes on from there.

local AgentMcp = require("cosmic.agent.mcp")
local Clock = require("cosmic.clock")
local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local AgentGithub = require("cosmic.agent.github")
local type AgentEdit = require("cosmic.edit")
local Json = require("cosmic.json")
local RunText = require("cosmic.agent.run_text")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Worker = require("cosmic.agent.worker")

local function ok(text: string): Tools.Result

local function fail(text: string): Tools.Result

local function count(input: Tools.Object, name: string): integer?, string

local function text_of(input: Tools.Object, name: string): string?, string
--- Why `seconds`, a timeout, is past [`MOST_SECONDS`]; "" where it is not.
local function too_long(seconds?: integer): string
--- `total` bytes written were cut; and whether it was cut. `start` and `ending` are `text` but where the worker cut it.
local function run_shown(text: string, start: string, ending: string, total: integer, most: integer): string, boolean
--- `session`, where there is one, and any other parameter is NULL.
local function session_values(statement: Sqlite.Statement, session?: integer): {Sqlite.Param}
--- The sessions database of `context`, opened again read-only, so a query cannot change what is kept; or why it is not.
local function reader_of(context: Tools.Context, limit_ns?: integer): (Sqlite.Handle) | (nil, string)
local MAX_REPLY <const> = 512 * 1024
--- the time `db` was given, or that Ctrl-C stops, fails ([`Sqlite.Handle.time_limit`]).
local function objects_of(db: Sqlite.Handle, query: string, session: integer?, over: function(): boolean):
  local bytes = 2
  local function refused(trouble: string): (nil, Failure)
  end
  local function too_many(): (nil, Failure)
    return refused("the rows are more than the " .. String.counted(MAX_REPLY, "byte") .. " of JSON a reply holds, " ..
        if #cell > MAX_REPLY then return too_many() end
    if bytes > MAX_REPLY then return too_many() end
--- under `key` (no value lets it go), and a `store.get` call gets what is kept, null for nothing.
local function stored(context: Tools.Context, name: string, given: {string: Json.Value}): (Json.Value) | (nil, Failure)
--- under its policy, with no program runnable but this one, for the time the snippet has left; as Host.Ran.
local function ran_cosmic(context: Tools.Context, given: {string: Json.Value}, budget: Worker.Budget):
--- lets the snippet read the working directory alone (--sandbox read). Nil where it lets it write.
local function read_alone(context: Tools.Context, name: string): Failure?
--- snippet write the working directory (--sandbox read).
local function served_git(context: Tools.Context, name: string, given: {string: Json.Value}): (Json.Value) | (nil, Failure)
--- credential is set, or where the policy does not let the snippet write the working directory (--sandbox read).
local function served_github(context: Tools.Context, name: string, given: {string: Json.Value}):
--- The refusal of a call the agent does not serve, naming every call it does, `also` after them.
local function unserved(name: string, also: {string}): Failure
--- read-only query of sessions.db), store, git's add, commit, branch and push, GitHub's pull requests, and the MCP servers.
local function served_unguarded(context: Tools.Context): Worker.Serve
    if #text > MAX_REPLY then
          String.counted(MAX_REPLY, "byte") .. " a reply holds")
--- snippet reads, or nil and why. An amend that raises, or returns no text, makes the call fail.
local function amended(context: Tools.Context, name: string, given: Tools.Object, result: Tools.Result):
  if #text > MAX_REPLY then
        String.counted(MAX_REPLY, "byte") .. " a reply holds")
--- and given to the amend after, by the tool's own name, as the model's calls of it are.
local function used(context: Tools.Context, args: Json.Value, budget: Worker.Budget): (Json.Value) | (nil, Failure)
  if #result.text > MAX_REPLY then
        String.counted(MAX_REPLY, "byte") .. " a reply holds")
--- tool's own name. A call of no other name is refused before either is asked.
local function served(context: Tools.Context): Worker.Serve
--- The changes an answer of the worker names (`{path, edits = {{old, new}}}` or `{path, lines}`); nil for none.
local function changes_in(given?: Json.Value): {Tools.Change}?

local function run(input: Tools.Object, context: Tools.Context): Tools.Result

local function string_field(about: string): Json.Value

local function integer_field(about: string): Json.Value

local function schema(properties: {string: Json.Value}, required: {string}): Tools.Object
--- set (a prefix that starts no bullet is said on standard error, so a typo is not read as an ablation).
local function run_description(): string
