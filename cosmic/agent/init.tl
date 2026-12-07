--- The loop of `cosmic agent`, as pi's agent loop: send the conversation to
--- the Messages API, show what the model says, run each tool it calls
--- and send back the results, until it ends its turn. The conversation
--- is a session's, so a chat goes on from one prompt to the next.
---
--- Each message, and each tool's output, is kept before it is shown,
--- so a run that ends in the middle of a turn loses nothing it showed:
--- [`Agent.Session.resume`] takes the turn up again where it was left.
---
---     local sign = assert(Auth.from(Env.get, "https://api.anthropic.com"))
---     local agent = Agent.new({ sign = sign, cwd = cwd, model = Agent.MODELS.sonnet })
---     agent.on = Show.text(print, print)
---     local ok, why = agent:prompt("what is in this directory?")
---     agent:close()
---
--- An agent is a value with fields: what [`Agent.new`] gives each is a
--- default to read and to change between prompts (the model, the effort,
--- the tools, the system prompt, the sandbox), and `on`, `steering` and `stopping`
--- are how a program of its own hears the agent and steers it
--- ([`Agent.Event`], [`cosmic.agent.show`]).
---
--- `before` and `after` are the agent's own policy over each tool call
--- the model makes, and each call a snippet of run makes of the agent
--- (history, git, github, mcp, use): `before` may block a call, with a reason the model
--- reads (or the snippet, raised), and `after` may change a result
--- before it is kept or read
--- ([`Agent.Before`], [`Agent.After`], [`cosmic.agent.check`]). They are
--- one layer, over what a call means to do: the sandbox holds what the
--- code that runs can do, and what a snippet does with no call of the
--- agent (its Host helpers, fetch through the relay) only the sandbox
--- sees.
---
---     agent.before = Check.all({ Check.only({ "run", "history" }), Check.budget({ run = 20 }) })
---
--- How the agent works, which is how pi works:
---
--- 1. the prompt joins the conversation, as the user's
--- 2. the conversation, the system prompt and the tools go to the
---    Messages API, cached as one prefix; the reply is streamed, and
---    put back together whole
--- 3. the reply is kept, then the model's text is printed, and each
---    tool it calls is run
--- 4. the results go back as the next user message, and it goes to 2
--- 5. when the model ends its turn, the prompt is done
---
--- The model's replies are kept as they came, thinking included, so
--- the next request continues them. There is no limit on turns, no
--- approval of tool calls.
---
--- A conversation has no length limit either: past 150k tokens of
--- input, the server sums up what came before into a compaction block
--- at the head of its reply (server-side compaction). cosmic agent keeps
--- and sends the whole conversation still, and the server reads it
--- from the last compaction block on, so a request after one costs
--- what the summary and the turns since cost. What the summary leaves
--- out is still in sessions.db, where Host.history in run finds it.
---
--- Each request asks the API (beta headers): to fall back to another
--- model where one refuses (server-side-fallback-2026-07-01); to say
--- why the cache missed, against the reply before
--- (cache-diagnosis-2026-04-07: requests.cache_miss); and to compact
--- (compact-2026-01-12). A credential may add its own (oauth).
---
--- Each message, and each tool's whole output, is kept in sessions.db
--- before it is shown (`cosmic docs cosmic.agent.sessions`). So a run that ends in
--- the middle of a turn loses nothing it showed, and `cosmic agent resume`
--- (or ask or chat, which go on with the newest session) takes the turn up where it was:
--- each tool call that ended gets its kept output as its result, one
--- that never ended gets a result of interrupted, not run again, and the
--- request the run was in is sent again. A turn is started again at
--- most 5 times; after that, a new prompt goes on.
---
--- Ctrl-C stops the turn: the tool running is ended, the rest are
--- given a result of stopped, and the turn is kept as stopped, not to be
--- resumed; SIGTERM ends the agent once the turn is kept. A turn the
--- model ended, refused or ran out of tokens is not resumed either.
--- In chat at a terminal, a line typed while the model works
--- steers it: it goes to the model after the tool call running, and
--- the calls after it are skipped. /later <prompt> waits for the turn
--- to end, as a prompt of its own.

local Json = require("cosmic.json")
local Loop = require("cosmic.agent.loop")
local Request = require("cosmic.agent.request")
local Types = require("cosmic.agent.types")

local record Agent
  --- An open reply: its status and headers, and its body read a piece at a time.
  type Reply = Types.Reply
  --- Opens one request: Http.open's work, so a test can stand in.
  type Send = Types.Send
  --- See [`Types.Budget`].
  type Budget = Types.Budget
  --- See [`Types.Namer`].
  type Namer = Types.Namer
  --- See [`Types.Options`].
  type Options = Types.Options
  --- The kind of a [`Agent.TextEvent`].
  type TextKind = Types.TextKind
  --- The kind of a [`Agent.ToolEvent`].
  type ToolKind = Types.ToolKind
  --- The kind of a [`Agent.ResultEvent`].
  type ResultKind = Types.ResultKind
  --- The kind of a [`Agent.MessageEvent`].
  type MessageKind = Types.MessageKind
  --- The kind of a [`Agent.DeltaEvent`].
  type DeltaKind = Types.DeltaKind
  --- The kind of a [`Agent.RequestEvent`].
  type RequestKind = Types.RequestKind
  --- The model said `text`.
  type TextEvent = Types.TextEvent
  --- The model called the tool `name` with `input`.
  type ToolEvent = Types.ToolEvent
  --- The tool `name` gave `result`.
  type ResultEvent = Types.ResultEvent
  --- See [`Types.DeltaEvent`].
  type DeltaEvent = Types.DeltaEvent
  --- `message` was added to the conversation.
  type MessageEvent = Types.MessageEvent
  --- A request to the API ended, as it was kept: its tokens, cost and time.
  type RequestEvent = Types.RequestEvent
  --- See [`Types.Caller`].
  type Caller = Types.Caller
  --- The kind of a [`Agent.BlockedEvent`].
  type BlockedKind = Types.BlockedKind
  --- See [`Types.BlockedEvent`].
  type BlockedEvent = Types.BlockedEvent
  --- See [`Types.Call`].
  type Call = Types.Call
  --- See [`Types.Before`].
  type Before = Types.Before
  --- See [`Types.After`].
  type After = Types.After
  --- See [`Types.Event`].
  type Event = Types.Event
  --- See [`Types.Price`].
  type Price = Types.Price
  --- See [`Types.Session`].
  type Session = Types.Session
  --- The models to choose from: the latest Opus, Sonnet and Haiku.
  type Models = Types.Models
  --- The models `--model` names, the latest of each.
  MODELS: Models
  --- The model, unless one is named.
  MODEL: string
  --- The effort, unless one is named, of a model [`Agent.effort`] names none for.
  EFFORT: string
  --- See [`Types.effort`].
  effort: function(model: string): string
  --- See [`Types.BUDGET_SPENT`].
  BUDGET_SPENT: string
  --- What `usage` costs on `model`, in USD: nil for a model with no price.
  cost: function(model: string, usage: {string: Json.Value}): number?
  --- What `usage` is billed on its models, the declined attempts too: nil where an attempt's model has no price.
  billed: function(model: string, usage: {string: Json.Value}): number?
  --- What a session's namer is told ([`Agent.Session.title`]): answer with the name alone.
  TITLE_SYSTEM: string
  --- What a session's namer reads of `messages` (a conversation as the API takes it), so another program (bridge
  --- mode asks Claude Code) names a chat as a session is named; nil where it has no words yet.
  title_words: function(messages: {Json.Value}): string?
  --- What a session's summary reads of `messages`: as [`title_words`], but the conversation's end.
  recent_words: function(messages: {Json.Value}): string?
  --- What a session's namer is told for its summary ([`Agent.Session.summary`]): one status line.
  SUMMARY_SYSTEM: string
end

Agent.MODELS = Types.MODELS
Agent.MODEL = Types.MODEL
Agent.EFFORT = Types.EFFORT
Agent.effort = Types.effort
Agent.BUDGET_SPENT = Types.BUDGET_SPENT
Agent.cost = Types.cost
Agent.billed = Types.billed
Agent.TITLE_SYSTEM = Request.TITLE_SYSTEM
Agent.title_words = Request.title_words
Agent.recent_words = Request.recent_words
Agent.SUMMARY_SYSTEM = Request.SUMMARY_SYSTEM

--- A new agent, from `options`: a session kept where `options.db` is, or
--- nowhere. A kept session's tool calls left without results are not settled
--- here: call `settle` before its next prompt.
---
---     local agent = Agent.new({ sign = sign, cwd = "/src", effort = "low", system = "Be brief." })
---     print(agent.model, agent.effort) -- claude-sonnet-5-5  low
function Agent.new(options: Agent.Options): Agent.Session
  return Loop.new(options)
end

return Agent
