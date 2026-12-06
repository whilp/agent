--- The types and the constants of [`cosmic.agent`], in one module so that the agent's parts (its requests,
--- its loop) can name them: [`cosmic.agent`] re-exports them under its own name.
--- @public

local type AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Audio = require("cosmic.agent.audio")
local Auth = require("cosmic.agent.auth")
local type Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Provider = require("cosmic.agent.provider")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local Tools = require("cosmic.agent.tools")
local Worker = require("cosmic.agent.worker")

local record Types
  --- An open reply: its status and headers, and its body read a piece at a time.
  record Reply
    --- The HTTP status.
    status: integer
    --- The reply's headers, by lowercase name.
    headers: {string: string}
    --- The next bytes of the body: nil and "" at its end, nil and why where it failed.
    read: function(): string?, string
    --- Ends the reply, its connection given back.
    close: function()
  end

  --- Opens one request: Http.open's work, so a test can stand in.
  type Send = function(url: string, opts: Http.OpenOptions): Reply?, string

  --- The most one turn ([`Types.Session.prompt`], or `resume`) may
  --- spend: each field nil for no limit. The first limit reached ends the
  --- turn for good, the tool calls of its last reply given results of
  --- stopped, with why ([`Types.BUDGET_SPENT`]). Tokens, cost and turns
  --- are counted when each request comes back, so the request that
  --- reaches a limit is the last; the time is counted from the turn's
  --- start, and a tool that runs past it is stopped as the user stops one. A turn resumed
  --- ([`Types.Session.resume`]) counts from nothing again. The model
  --- reads the limits beside the turn's prompt. Once a limit is mostly
  --- spent (a quarter left, or one request), a note with the tool results
  --- tells it to finish.
  record Budget
    --- Tokens new to each request of the turn: input, cache writes and
    --- output. Cache reads are left out: each counts the whole prefix
    --- again, which `cost` weighs at its price.
    tokens?: integer
    --- USD, at [`Types.cost`]'s prices; a model with no price counts nothing.
    cost?: number
    --- Requests: the model's turns.
    turns?: integer
    --- Seconds of wall clock.
    seconds?: number
  end

  --- What names a session: a cheap model of a provider, chosen apart from the session's own, so a session of
  --- any provider is named, and never by its own, dearer model.
  record Namer
    --- Where the request goes, as the session's `provider` ([`cosmic.agent.provider`]).
    provider: Provider
    --- The model, as the provider names it.
    model: string
    --- What signs the request.
    sign: Auth.Sign
    --- The API's root; the provider's where nil.
    base_url?: string
  end

  --- What [`cosmic.agent.new`] makes an agent with. Each field but `sign` and
  --- `cwd` has a default, and each is a field of the agent after.
  record Options
    --- What signs each request (cosmic.agent.auth).
    sign: Auth.Sign
    --- Where the tools run from.
    cwd: string
    --- The model, as the API names it; the latest Sonnet ([`Types.MODELS`]) by default.
    model?: string
    --- How hard it thinks: low, medium, high, xhigh or max; the model's ([`Types.effort`]) by default.
    effort?: string
    --- The API's root; the provider's by default.
    base_url?: string
    --- Where the conversation goes ([`cosmic.agent.provider`]): the Messages API ([`cosmic.agent.anthropic`])
    --- by default. `model` is named as the provider names it, and `sign` signs for it.
    provider?: Provider
    --- What names the session ([`Types.Session.title`]); nil for none, so the session stays unnamed.
    namer?: Namer
    --- The tools the model is offered (cosmic.agent.tools); [`Tools.all`]'s, run alone, by default.
    tools?: {Tools.Tool}
    --- The system prompt; [`Prompt.build`]'s for `cwd` and `tools` by default.
    system?: string
    --- What the system prompt is followed by, in a block past its cache mark; [`Prompt.where`]'s for `cwd` and
    --- the servers of `mcp` by default, "" for nothing. The working directory and the servers are here, not in
    --- `system`, so `system` is the same in each directory and for each set of servers, and read from the cache
    --- that a session elsewhere wrote.
    where?: string
    --- What opens a request; Http.open by default.
    send?: Send
    --- The layers the tools are held to (cosmic.agent.policy), each held stacked: only what every layer lets
    --- them do ([`Sandbox.intersect`]); nil or {} for nothing.
    sandbox?: {Sandbox.Policy}
    --- Whether a snippet may run programs (Host.bash; [`Worker.Options`] `commands`); false by default, so none runs
    --- where the sandbox holds it: on Linux, under a policy. With no sandbox, or on macOS, a snippet may still run one.
    commands?: boolean
    --- What a snippet may load code from ([`Worker.Options`] `modules`): nil is the standard library and the working
    --- directory's tree ([`Worker.MODULES`]), {} none.
    modules?: {string}
    --- The worker the run tool sends its snippets to (cosmic.agent.worker); nil for none.
    worker?: Worker.Set
    --- What lays out a run call's code before it is kept, shown and run, so all three are the same code (`cosmic agent`
    --- lays it out as `cosmic fix` does); it returns nil where it refuses the code. Nil keeps the code as the model wrote
    --- it.
    layout?: function(code: string): string?
    --- The MCP servers a snippet may call (cosmic.agent.mcp); nil for none.
    mcp?: AgentMcp.Set
    --- What pushes to the origin on GitHub and opens pull requests, for [`Host.git_push`] and [`Host.github_pr`]
    --- (cosmic.agent.github); nil for no GitHub credential.
    github?: AgentGithub.Forge
    --- What serves a snippet's session.start and session.send ([`Host.session_start`], [`Host.session_send`]), as
    --- [`Tools.Context`] `sessions`; nil for none.
    sessions?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves a snippet's budget and provider.get ([`Host.budget`], [`Host.provider_get`]), as
    --- [`Tools.Context`] `accounts`; nil for none.
    accounts?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves a snippet's terminal.* calls ([`cosmic.agent.host.terminals`] and the rest: the terminals around a chat
    --- whose frontend gives them), as [`Tools.Context`] `terminals`; nil for none.
    terminals?: function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)
    --- The build of cosmic, kept with each request.
    build?: string
    --- The conversation so far, each message as the API takes it; none by default.
    messages?: {Json.Value}
    --- The database the session is kept in (cosmic.agent.sessions); nil for one kept nowhere.
    db?: Sqlite.Handle
    --- The session's id in `db`.
    id?: integer
    --- How often its last turn was started again, as kept; 0 by default.
    restarts?: integer
    --- Whether its last turn ended for good, as kept; false by default, so a conversation that ends with the user's word is unfinished.
    ended?: boolean
    --- The most each turn may spend; nil for no limit.
    budget?: Budget
  end

  --- The kind of a [`Types.TextEvent`].
  enum TextKind "text" end
  --- The kind of a [`Types.ToolEvent`].
  enum ToolKind "tool" end
  --- The kind of a [`Types.ResultEvent`].
  enum ResultKind "result" end
  --- The kind of a [`Types.MessageEvent`].
  enum MessageKind "message" end
  --- The kind of a [`Types.DeltaEvent`].
  enum DeltaKind "delta" end
  --- The kind of a [`Types.RequestEvent`].
  enum RequestKind "request" end

  --- The model said `text`.
  record TextEvent
    --- "text".
    kind: TextKind
    --- What it said.
    text: string
    --- True where the message that holds it also calls a tool: words on
    --- the way, not the turn's answer.
    calls?: boolean
  end

  --- The model called the tool `name` with `input`.
  record ToolEvent
    --- "tool".
    kind: ToolKind
    --- The tool's name.
    name: string
    --- What the model gave it.
    input: Tools.Object
  end

  --- The tool `name` gave `result`.
  record ResultEvent
    --- "result".
    kind: ResultKind
    --- The tool's name.
    name: string
    --- What it gave.
    result: Tools.Result
  end

  --- The model is saying `text`, a piece of it as it streams in. Its
  --- pieces come before the message kept, the request's end and the
  --- [`Types.TextEvent`] that holds them whole. A request whose stream
  --- fails ends the turn after its pieces, with a "request" event that
  --- says so: a UI drops the partial words there. A later prompt or
  --- resume sends the request afresh.
  record DeltaEvent
    --- "delta".
    kind: DeltaKind
    --- The piece of the model's words.
    text: string
    --- The index of the content block it belongs to: it changes where
    --- the model starts another text block.
    index: integer
  end

  --- `message` was added to the conversation.
  record MessageEvent
    --- "message".
    kind: MessageKind
    --- The message, as the API takes it.
    message: Json.Value
  end

  --- A request to the API ended, as it was kept: its tokens, cost and time.
  record RequestEvent
    --- "request".
    kind: RequestKind
    --- The request.
    request: Sessions.Request
  end

  --- Who made a [`Types.Call`]: the model, or a snippet's code, through
  --- its host: history, git, github, mcp, or a tool by [`Host.use`], each asked
  --- as a call of its own.
  enum Caller "model" "code" end

  --- The kind of a [`Types.BlockedEvent`].
  enum BlockedKind "blocked" end

  --- The agent's `before` blocked a call `name`, for `reason`: a tool
  --- call of the model, which reads the reason as its result, or a
  --- snippet's call of the agent, which raises it in the snippet.
  record BlockedEvent
    --- "blocked".
    kind: BlockedKind
    --- The call's name ([`Types.Call`]'s).
    name: string
    --- Who made it.
    caller: Caller
    --- What it was given.
    input: Tools.Object
    --- Why: what `before` said, or what it raised.
    reason: string
  end

  --- A call, as `before` and `after` see it: a tool call of the model,
  --- or a snippet's call of the agent.
  record Call
    --- The tool's name (a snippet's [`Host.use`] too), or the snippet's
    --- call's: history, git.add, git.commit,
    --- git.branch, git.merge, git.rebase, git.push, github.pr, mcp.servers, mcp.tools or mcp.call.
    name: string
    --- What it was given, as the tool gets it: read it, and change none of it.
    input: Tools.Object
    --- Who made it.
    caller: Caller
    --- The agent's working directory.
    cwd: string
    --- The session's id where it is kept; nil where it is not.
    id?: integer
    --- The paths it touches, as the tool says ([`Tools.Tool`]'s `paths`);
    --- none for a tool that says none, which may touch any (run).
    paths: {Tools.Touch}
    --- Whether the user stopped the turn.
    stopped: function(): boolean
  end

  --- What runs before each tool call the model makes, and each call a
  --- snippet makes of the agent: nil lets it run, a string blocks it,
  --- and the model reads that string as the reason. A hook that raises
  --- blocks the call, with the error as the reason, so a bug fails
  --- closed; so does a tool's `paths` that raises. A call of a tool the
  --- agent does not offer is not asked: it gets a result of not found.
  --- cosmic.agent.check makes the common ones.
  ---
  --- A snippet's call has `caller` "code", its name the call's, its
  --- input the arguments the snippet sent, unchecked, and no paths
  --- ([`Tools.Context`] `guard` lists them); one of [`Host.use`] has the
  --- tool's name, input and paths, as the model's call would. A blocked
  --- one raises "host: <name>: Blocked: <reason>" in the snippet, which
  --- the model reads only as the snippet passes it on. Such calls may
  --- come at once, from a snippet's tasks, and while its time runs.
  type Before = function(call: Call): string?

  --- What runs after each call that ran, before its result is kept and
  --- the model reads it, or a snippet reads it (where nothing is kept):
  --- nil keeps the result, a result takes its place
  --- (to redact a secret, or cut it short). What is kept is `raw` where
  --- it is set, else `text`: redact both, or give a result with no `raw`.
  --- A snippet's call gives its result as JSON text, escaped as JSON is,
  --- or its failure as an error result; the text it is given back is
  --- read as JSON where it is JSON. A hook that raises makes the result
  --- an error that says so.
  type After = function(call: Call, result: Tools.Result): Tools.Result?

  --- What an agent tells its `on` as it goes, each after what it tells
  --- of is kept (but a "delta", which comes as the model's words arrive):
  --- `kind` tells them apart.
  ---
  ---     agent.on = function(e: Agent.Event)
  ---       if e.kind == "text" then print(e.text) elseif e.kind == "tool" then print("> " .. e.name) end
  ---     end
  type Event = TextEvent | ToolEvent | ResultEvent | BlockedEvent | MessageEvent | RequestEvent | DeltaEvent

  --- What a model costs, in USD a million tokens: a cache read, and
  --- input and output. A cache write is 1.25 times input for five
  --- minutes, 2 times for an hour.
  record Price
    --- USD a million input tokens.
    input: number
    --- USD a million output tokens.
    output: number
    --- USD a million tokens read from the cache.
    cache_read: number
  end

  --- An agent: one conversation, how it calls the API, and how it is
  --- heard. What [`cosmic.agent.new`] gave `model`, `effort`, `sign`,
  --- `base_url`, `tools`, `system`, `send`, `sandbox`, `commands`, `worker`, `mcp` and
  --- `build` is a default: change it between prompts. `on`, `steering`
  --- and `stopping` are the caller's to set. The rest is the agent's
  --- state, kept as it goes: read it, but leave it to the agent.
  interface Session
    --- The model, as the API names it.
    mut model: string
    --- How hard it thinks: low, medium, high, xhigh or max.
    mut effort: string
    --- What signs each request (cosmic.agent.auth).
    mut sign: Auth.Sign
    --- The API's root; the provider's where nil.
    mut base_url?: string
    --- Where the conversation goes ([`cosmic.agent.provider`]).
    mut provider: Provider
    --- What names the session ([`Types.Session.title`]); nil for none.
    mut namer?: Types.Namer
    --- The tools the model is offered, read at each request: a call to
    --- one not here gets a result of not found. The system prompt is not
    --- built again when they change: set `system` to
    --- `Prompt.build(cwd, Prompt.contexts(cwd), { tools = tools })` too.
    mut tools: {Tools.Tool}
    --- The system prompt, sent as a block with a cache mark of its own.
    mut system: string
    --- What follows the system prompt, past its cache mark: the working directory and the MCP servers; "" for nothing.
    mut where: string
    --- Where the tools run from.
    cwd: string
    --- What opens a request; Http.open where nil.
    mut send?: Send
    --- The layers the tools are held to (cosmic.agent.policy), stacked as [`Sandbox.intersect`] joins them at
    --- each call; nil or {} for nothing. A call is blocked when they do not join.
    mut sandbox?: {Sandbox.Policy}
    --- Whether a snippet may run programs (Host.bash): a worker started without them is started again with them. The
    --- system prompt says whether programs run, so one changed here is told the model only by a new `system`
    --- ([`Prompt.build`] with the same `commands`).
    mut commands: boolean
    --- What a snippet may load code from ([`Types.Options`] `modules`).
    mut modules?: {string}
    --- The worker the run tool sends its snippets to (cosmic.agent.worker); nil for none.
    mut worker?: Worker.Set
    --- What lays out a run call's code before it is kept ([`Types.Options`] `layout`).
    layout?: function(code: string): string?
    --- The MCP servers a snippet may call (cosmic.agent.mcp); nil for none.
    mut mcp?: AgentMcp.Set
    --- What pushes to the origin on GitHub and opens pull requests (cosmic.agent.github); nil for none.
    mut github?: AgentGithub.Forge
    --- What serves a snippet's session.start and session.send, as [`Types.Options`] `sessions`; nil for none.
    mut sessions?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves a snippet's budget and provider.get, as [`Types.Options`] `accounts`; nil for none.
    mut accounts?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    --- What serves a snippet's terminal.* calls, as [`Types.Options`] `terminals`; nil for none.
    mut terminals?: function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)
    --- The build of cosmic, kept with each request.
    mut build?: string
    --- Hears each [`Types.Event`]; nil for none. An error it raises does not
    --- end the turn: the event is lost, and the first error is `on_failed`.
    mut on?: function(event: Event)
    --- Asked before each call ([`Types.Before`]); nil lets each run.
    mut before?: Before
    --- Asked after each call that ran ([`Types.After`]); nil keeps each result.
    mut after?: After
    --- The first error `on` raised; nil where it raised none. Set it to
    --- nil to hear of the next.
    mut on_failed?: string
    --- What the user sent while the model worked: given to the model
    --- after the tool call that runs, and the calls after it skipped.
    mut steering?: function(): {string}
    --- Whether the user stops the turn: asked between steps, and while a
    --- tool waits. The caller sets it; the agent sets `stopped` after.
    mut stopping?: function(): boolean
    --- The conversation, each message as the API takes it.
    messages: mut {Json.Value}
    --- The database it is kept in (cosmic.agent.sessions);
    --- nil for a session kept nowhere.
    mut db?: Sqlite.Handle
    --- Its id in `db`.
    mut id?: integer
    --- How often its last turn was started again (`resume`).
    mut restarts: integer
    --- Whether its last turn ended for good: not to be resumed.
    mut ended: boolean
    --- Whether the user stopped the last turn this run ran (`stopping`
    --- said so): the agent sets it.
    mut stopped: boolean
    --- Whether the last turn this run ran ended as its budget was spent
    --- ([`Types.BUDGET_SPENT`]): the agent sets it.
    mut spent: boolean
    --- The id of the last reply, which the next request names for its
    --- cache diagnosis; nil until one came, or was read from where it is
    --- kept; "" where the API refused the one named, so none is named.
    mut last_reply?: string
    --- The words of the last reply, where the user stopped it as it
    --- streamed: what was shown is kept as the model's reply. Nil where no
    --- stop cut one short.
    mut cut?: string
    --- When the last request was sent ([`Clock.now_ns`]), one of `warm`'s
    --- too, where it came back whole and did not compact: the cache keeps
    --- what it read or wrote 5 minutes from then. Nil where none was, or
    --- the last failed or compacted, as `warm` would only repeat it.
    mut sent_ns?: integer
    --- The most each turn may spend ([`Types.Budget`]); nil for no limit.
    mut budget?: Budget

    --- Adds `text` as the user's, and runs the loop until the model ends
    --- its turn: true, or false and why. Why is the API's trouble, the
    --- model's refusal, or that the user stopped it; the conversation
    --- keeps what was said before it. A blank prompt is refused, as the
    --- API refuses it. With `images` ([`cosmic.agent.image`], at most
    --- 20), the model reads them with the words: a model that takes no
    --- image is refused by its provider, and the error says so. With
    --- `audio` ([`cosmic.agent.audio`], at most 5 clips) the model hears
    --- them; a provider that takes no audio (the Messages API) refuses
    --- them before anything is kept.
    prompt: function(Session, text: string, images?: {Image.Picture}, audio?: {Audio.Clip}): boolean, string
    --- Takes the unfinished turn up again, as `prompt` runs one: a
    --- request the run ended in the middle of is sent again. At most 5
    --- times a turn: false and why after that, or where no turn is
    --- unfinished.
    resume: function(Session): boolean, string
    --- Whether the last turn is unfinished: it did not end (the model
    --- ended it, refused, ran out, or the user stopped it), and the
    --- user's (a prompt or tool results) is the last word.
    unfinished: function(Session): boolean
    --- Gives each tool call of the last message a result, where that
    --- message is the model's and its calls have none (a run ended in the
    --- middle of its calls), so the API takes the conversation again. A
    --- call whose output was kept gets that output. One that never ended
    --- gets interrupted, and is not run again.
    settle: function(Session): boolean, string
    --- Sends the conversation as the last request sent it, to the user's
    --- last word, asking for no reply: the cache keeps it 5 minutes more,
    --- for 0.05x of its input price, where writing it again costs 1.25x.
    --- Call it while the user is idle, before 5 minutes pass from
    --- `sent_ns`: true, or false and why. Nothing is sent, and true
    --- comes back, where `sent_ns` is nil.
    warm: function(Session): boolean, string
    --- A name for the conversation in a few words, as the namer ([`Types.Namer`]) reads its words: the name,
    --- or nil and why (also where the session has no namer). The request is no part of the conversation: with
    --- no tools, a small reply, and not kept.
    title: function(Session): string?, string
    --- What the session does now, in one line the namer writes from the end of the conversation: the line, or nil
    --- and why. Like `title`, no part of the conversation and not kept.
    summary: function(Session): string?, string
    --- Ends the worker and the MCP servers. The database is the caller's to
    --- close. Safe to call more than once; the agent is not to be
    --- prompted after.
    close: function(Session)
  end

  --- The models to choose from: the latest Opus, Sonnet and Haiku.
  record Models
    --- The latest Opus.
    opus: string
    --- The latest Sonnet.
    sonnet: string
    --- The latest Haiku: the cheapest, for many short runs such as evals.
    haiku: string
  end
  --- The models `--model` names, the latest of each.
  MODELS: Models
  --- The model, unless one is named.
  MODEL: string
  --- The effort, unless one is named, of a model [`Types.effort`] names none for.
  EFFORT: string
  --- The effort of `model`, as the API names it, unless one is named: low for Haiku, which at medium spent a
  --- quarter more on the same evals and passed no more of them; [`Types.EFFORT`] for the rest.
  effort: function(model: string): string
  --- What a turn that spent its budget ends with, before a colon and
  --- the limit it reached.
  BUDGET_SPENT: string
end

Types.MODELS = { opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5" }
Types.MODEL = "sonnet"
Types.EFFORT = "medium"
-- Haiku 5.5, eval/agent with run only, 12 tasks x3 in two rounds (2026-11-25): medium $0.0013-0.0014 a run, low
-- $0.0010-0.0011, every run passed at both.
local EFFORTS <const>: {string: string} = { ["claude-haiku-5-5"] = "low" }
--- The effort of `model` unless one is named: low for Haiku, [`Types.EFFORT`] for the rest.
function Types.effort(model: string): string
  -- A haiku named through OpenRouter (anthropic/claude-haiku-4.5) is as quick as the direct one.
  if model:find("claude-haiku", 1, true) ~= nil then return "low" end
  return EFFORTS[model] or Types.EFFORT
end
Types.BUDGET_SPENT = "the turn's budget is spent"
-- The list prices, 2026-11 (`cosmic docs cosmic.agent.sessions` says how a request's cost is kept),
-- with the models `fallbacks = "default"` can serve in their place: Opus 5
-- and Opus 4.8 for Opus 5.5, Sonnet 5 for Sonnet 5.5.
--- The prices, by the model as the API names it.
local PRICES <const>: {string: Types.Price} = {
  ["claude-opus-5-5"] = { input = 4, output = 20, cache_read = 0.2 },
  ["claude-sonnet-5-5"] = { input = 2, output = 10, cache_read = 0.1 },
  ["claude-opus-5"] = { input = 5, output = 25, cache_read = 0.5 },
  ["claude-opus-4-8"] = { input = 5, output = 25, cache_read = 0.5 },
  ["claude-sonnet-5"] = { input = 2, output = 10, cache_read = 0.2 },
  ["claude-haiku-5-5"] = { input = 0.1, output = 0.5, cache_read = 0.01 },
}

--- What `usage` costs on `model`, in USD: nil for a model with no price.
function Types.cost(model: string, usage: {string: Json.Value}): number?
  local p = PRICES[model]
  if p == nil then return nil end
  local function n(v?: Json.Value): number return if v is number then v else 0 end end
  local input, output, read = n(usage["input_tokens"]), n(usage["output_tokens"]), n(usage["cache_read_input_tokens"])
  local five, hour = n(usage["cache_creation_input_tokens"]), 0.0
  local split, _ = Json.to_object(usage["cache_creation"])
  if split ~= nil then
    five, hour = n(split["ephemeral_5m_input_tokens"]), n(split["ephemeral_1h_input_tokens"])
  end
  return (input * p.input + output * p.output + read * p.cache_read + five * 1.25 * p.input + hour * 2 * p.input) / 1e6
end

--- What a reply's `usage` costs, in USD, where `model` sent it:
--- after a fallback, each attempt of `usage.iterations` at its own
--- model's price, the declined ones too (an upper bound: some declines
--- before any output are not billed). Nil where an attempt's model has
--- no price.
function Types.billed(model: string, usage: {string: Json.Value}): number?
  local attempts, _ = Json.to_array(usage["iterations"])
  if attempts == nil or #attempts == 0 then return Types.cost(model, usage) end
  local total = 0.0
  for _, a in ipairs(attempts) do
    local attempt, _ = Json.to_object(a)
    if attempt == nil then return nil end
    local named = attempt["model"]
    -- The attempt that replied is the top-level usage, whose split of
    -- cache writes (5m, 1h) an attempt may not carry.
    local priced: mut {string: Json.Value} = {}
    for k, v in pairs(attempt) do
      priced[k] = v
    end
    local split = usage["cache_creation"]
    if attempt["type"] == "fallback_message" and attempt["cache_creation"] == nil and split ~= nil then
      priced["cache_creation"] = split
    end
    local cost = Types.cost(if named is string then named else model end, priced)
    if cost == nil then return nil end
    total = total + cost
  end
  return total
end

return Types
