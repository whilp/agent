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
