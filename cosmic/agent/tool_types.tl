--- The types of a tool of `cosmic agent` ([`cosmic.agent.tools`], which names each of them): what a tool is, where it
--- runs, and what it returns. Apart, so the module that serves a snippet's calls ([`cosmic.agent.served`]) names them
--- without requiring the tools.

local type AgentEdit = require("cosmic.edit")
local AgentMcp = require("cosmic.agent.mcp")
local AgentGithub = require("cosmic.agent.github")
local type Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local Sandbox = require("cosmic.sandbox")
local Sqlite = require("cosmic.sqlite")
local Worker = require("cosmic.agent.worker")

local record ToolTypes
  --- What serves the terminal calls (terminal.*) of a chat whose frontend gives terminals: the answer to call `name`
  --- with `args`, or nil and why; a wait ends where `stopped` says the person stopped the turn.
  type Terminals = function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)
  --- A JSON object.
  type Object = {string: Json.Value}

  --- Who may call a tool: the model, code (a snippet of run, by [`Host.use`]), or both.
  enum Callers
    "model"
    "code"
    "both"
  end

  --- What a tool returns: the text the model reads, and whether it is
  --- an error.
  record Result
    --- What the model reads.
    mut text: string
    --- Whether it is an error.
    is_error: boolean
    --- The whole output, where `text` holds less of it: it is what the
    --- sessions database keeps, and the model is told its id.
    mut raw?: string
    --- The files a snippet of run changed through Host.edit and Host.write, in order, for a person to see: the model
    --- reads none of it. A snippet stopped, or past its time, answers none.
    mut changes?: {Change}
    --- What a snippet of run gave by [`Host.reply`], where it ran to its end: the turn ends with it, as the model's
    --- reply, and no request asks the model for one.
    mut answer?: string
  end

  --- A file a snippet changed: an edit's replacements (the lines they change, with one of context, each cut to 4KB), or
  --- the lines a write wrote. It is for a person to see, not a record of every write.
  record Change
    --- The file, as the snippet named it.
    path: string
    --- An edit's replacements; nil for a write.
    edits?: {AgentEdit.Replacement}
    --- How many lines a write wrote; nil for an edit.
    lines?: integer
    --- How many changes more the answer had no room for, in a last Change of no path.
    more?: integer
  end

  --- Where a tool runs: the working directory, the database of the
  --- sessions kept and the current one's id (nil where none is). The
  --- sandbox is not put on a tool from outside: a tool of your own that
  --- reads or writes a path makes it absolute from `context.cwd` and acts
  --- through `Sandbox.dir(context.policy, path, action, context.cwd)`,
  --- which checks it and opens its directory with no link followed, so
  --- the program cannot swap a link in between.
  record Context
    --- The working directory, which a relative path is from.
    cwd: string
    --- The sessions database, for a snippet's history and output calls; nil for none.
    db?: Sqlite.Handle
    --- The session's id: `?1` to a history query.
    session?: integer
    --- What the tools are held to (cosmic.agent.policy); nil for nothing.
    policy?: Sandbox.Policy
    --- The worker run sends its snippets to (cosmic.agent.worker); nil for none.
    worker?: Worker.Set
    --- The MCP servers a snippet may call (cosmic.agent.mcp); nil for none.
    mcp?: AgentMcp.Set
    --- What pushes the working directory's branches to its origin on GitHub and opens pull requests of them
    --- (cosmic.agent.github), for git.push and github.pr; nil for no GitHub credential.
    github?: AgentGithub.Forge
    --- What serves session.start (`{task}`: a child session, its id) and session.send (`{id, text}`: a prompt to a
    --- child), which the program that runs the agent does (rpc under serve, [`cosmic.agent.Options`] `sessions`); nil for
    --- none, and a snippet's call fails.
    sessions?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves budget (`{provider, since?, before?, by?, bucket?}`: what the provider's API says is spent and
    --- left, [`cosmic.agent.budget`]) and provider.get (`{provider, path}`: one read-only GET of its usage API), with
    --- the credentials the agent holds; nil for none, and a snippet's call fails.
    accounts?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves terminal.list, terminal.read, terminal.start, terminal.send, terminal.wait (which ends where
    --- `stopped` says so) and terminal.hc: the terminals around a chat, which its host asks its frontend
    --- for; nil where no frontend gives them, and a snippet's call fails.
    terminals?: Terminals
    --- Whether the user stopped the turn: a tool that waits asks it, and
    --- ends its wait when it says so.
    stopped?: function(): boolean
    --- When the turn's time runs out ([`Clock.monotonic_ns`]), where its
    --- budget limits it: a command that waits is ended then. Nil for no limit.
    deadline_ns?: integer
    --- Whether a snippet of run may run programs ([`Worker.Options`] `commands`, by Host.bash). Nil is false. A run
    --- whose commands differ from those its worker was started with starts a new one.
    commands?: boolean
    --- What a snippet of run may load code from ([`Worker.Options`] `modules`); nil is [`Worker.MODULES`].
    modules?: {string}
    --- The tools the agent offers; every tool ([`Tools.all`]) where nil.
    --- A tool's hints name only tools offered.
    tools?: {Tool}
    --- What a snippet's call of the agent is asked first (the agent's
    --- `before`, as a call by code): nil lets it run, a string is why
    --- not, raised in the snippet; a raise blocks it too. `name` is the
    --- call's (one the agent serves: `cosmic help agent` lists them, from history to mcp.call), or the name of a tool
    --- code may call ([`Tools.for_code`])
    --- that the snippet called by [`Host.use`], a name the snippet chose
    --- only among those. `input` is
    --- the arguments it sent, `{}` where they are no object, unchecked:
    --- history's `{query}`, git.add's `{paths}`, git.commit's
    --- `{message}`, git.branch's `{name}`, git.push's `{branch}`, github.pr's `{branch, title, body?, base?, draft?}`,
    --- git.fetch's and git.pull's `{branch?}`, github.comment's `{number, body}`, github.comments' and
    --- github.pr_state's `{number}`, budget's `{provider, since?, before?, by?, bucket?}`, provider.get's
    --- `{provider, path}`,
    --- mcp's `{server?, tool?, arguments?}`.
    --- Calls may come at once, from a snippet's tasks, and while its
    --- time runs.
    guard?: function(name: string, input: Object): string?
    --- What a snippet's call of the agent that ran is given to before
    --- the snippet reads it (the agent's `after`): its result as JSON
    --- text (escaped as JSON is), or its failure as an error result; the
    --- result it returns is what the snippet reads, as JSON where it is
    --- JSON, else as a string, and an error result raises in the
    --- snippet. `raw` is not read. A raise fails the call.
    amend?: function(name: string, input: Object, result: Result): Result
    --- What a snippet gave by [`Host.reply`] as its answer to the user, where it gave one: the turn ends with it.
    mut answered?: string
    --- Why a reply the snippet gave is held back: a cosmic program it ran (its tests, a rename) did not pass, so the
    --- model reads what happened before it says it is done.
    mut doubt?: string
  end

  --- A path a call touches, and how: one of [`Sandbox.permits`]'s actions.
  --- A call that does more than one thing to a path touches it once for each.
  record Touch
    --- The absolute path, with no `.` or `..` in it, but its links not
    --- followed: check it with [`Sandbox.permits`], which follows them.
    path: string
    --- "read", "write", "run", "create" or "remove".
    action: string
  end

  --- One tool: what the model reads of it, and what does it. Make one of
  --- your own to give an agent a tool of its own.
  ---
  ---     local none: {string: Json.Value} = {}
  ---     local now: Tools.Tool = { name = "now", snippet = "Say the time", guidelines = {},
  ---       description = "The time, in seconds since 1970.", schema = { type = "object", properties = none },
  ---       run = function(_: Tools.Object, _: Tools.Context): Tools.Result
  ---         return { text = tostring(Clock.now_ns() // Clock.seconds(1)), is_error = false }
  ---       end }
  record Tool
    --- The name the model calls it by: unique among an agent's tools, of
    --- letters, digits, `_` and `-`, at most 64 (as the API takes it).
    name: string
    --- Its line in the system prompt's list of tools.
    snippet: string
    --- What it adds to the system prompt's rules.
    guidelines: {string}
    --- What the model reads of it in the request.
    description: string
    --- The JSON schema of its input.
    schema: Object
    --- Does it, in `context`. It never raises: what goes wrong is a
    --- result marked as an error.
    run: function(input: Object, context: Context): Result
    --- The paths a call of it with `input` touches, from `cwd`, for a
    --- hook to check ([`Check.paths`]); nil for a tool that touches none
    --- the hook can see.
    paths?: function(input: Object, cwd: string): {Touch}
    --- Who may call it; "model" where nil. A tool code may call is called from a snippet of run with
    --- `Host.use(name, input)`, under the same `before` and `after` as the model's calls, as a call by code; one
    --- for code alone is not offered to the model, which reads of it only in the system prompt. A call by code
    --- runs in the agent, outside the snippet's sandbox, so the tool checks its paths itself ([`Sandbox.permits`]), as
    --- read does; it is held to the snippet's time (`stopped`, `deadline_ns`) and given no worker; and the tasks of
    --- one snippet may call it at once. A name of a host call (history, git.add, ...) is refused to code.
    callers?: Callers
  end

end

return ToolTypes
