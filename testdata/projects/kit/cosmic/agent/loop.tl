--- One session's turns: the loop of requests and tool calls, stopping, budgets, prompt and resume, and the
--- session [`cosmic.agent`] makes.

local type AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Anthropic = require("cosmic.agent.anthropic")
local Audio = require("cosmic.agent.audio")
local Auth = require("cosmic.agent.auth")
local Clock = require("cosmic.clock")
local type Failure = require("cosmic.failure")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Prompt = require("cosmic.agent.prompt")
local Provider = require("cosmic.agent.provider")
local Request = require("cosmic.agent.request")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Tools = require("cosmic.agent.tools")
local Types = require("cosmic.agent.types")
local Worker = require("cosmic.agent.worker")

local record Loop
end

local told = Request.told
local tell = Request.tell
local held_policy = Request.held_policy
local code_paths = Request.code_paths
local blocked = Request.blocked
local afterward = Request.afterward
local add = Request.add
local mark = Request.mark
local settle = Request.settle
local keep_call = Request.keep_call
local request_of = Request.request_of
local call = Request.call
local keep_request = Request.keep_request
local warm = Request.warm
--- Whether the user stopped the turn, by `s.stopping`.
local function stopped(s: Types.Session): boolean
--- where nothing asks.
local function steering(s: Types.Session): {string}
--- Ends the turn for good, so it is not resumed: `ok` and `why`.
local function finish(s: Types.Session, ok: boolean, why: string): boolean, string
--- Ends the turn as the user stopped it.
local function stop(s: Types.Session): boolean, string
--- Adds request `r` to `spent`.
local function spend(spent: Spent, r: Sessions.Request)
--- each limit of its budget is still ahead.
local function spent_why(s: Types.Session, spent: Spent): string?
--- `usd` as the budget notes show it: cents, or tenths of a cent below a dime.
local function dollars(usd: number): string
--- The limits of budget `b`, each with what `spent` used of it where given: "2 of 6 requests, $0.04 of $0.25".
local function budget_text(b: Types.Budget, spent?: Spent): string
  local parts: mut {string} = {}
  local function put(used: string?, most: string)
--- What the model reads at the start of a turn with budget `b`, so it plans to finish within it.
local function budget_note(b: Types.Budget): string
--- the last), else nil.
local function nearly_spent(s: Types.Session, spent: Spent): string?
  local near = false
  local function over(used: number, most?: number)
--- it was.
local function lay_out_runs(s: Types.Session, content?: {Json.Value}): {Json.Value}?
--- its budget is spent.
local function loop(s: Types.Session): boolean, string
