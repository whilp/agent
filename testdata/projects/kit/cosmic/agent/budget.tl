--- @public
--- What a provider's own API says of what is spent and what is left, for the agent to read on its user's behalf
--- ([`cosmic.agent.host`]'s Host.budget and Host.provider_get). Each provider shows a different part:
---
--- - OpenRouter, with the OPENROUTER_API_KEY the agent signs with: GET /key gives the key's spend (in all, today,
---   this week, this month), its limit and what is left of it; GET /credits gives the account's credits bought and
---   used, which OpenRouter may keep for a management key. GET /activity (a management key) gives each day's spend
---   by model.
--- - Anthropic, with an Admin API key (ANTHROPIC_ADMIN_KEY, `sk-ant-admin...`, made in the Console): the
---   organization's cost in USD, by model and other groups, from the Usage and Cost Analytics API (or the older
---   cost report where that is not offered). Its data lags by up to a day. No Anthropic API gives a prepaid balance,
---   and a plain API key or a sign-in token reads no cost at all: what such a connection shows is the rate limits
---   on each reply's headers, which sessions.db keeps ([`cosmic.agent.history`]'s History.limits).
---
--- The HTTP is the caller's (a [`Budget.Get`]), so each part here can be tested with fixed replies; the credential is
--- read from `env` and never returned.
---
---     local Budget = require("cosmic.agent.budget")
---     local env = function(name: string): string? if name == "OPENROUTER_API_KEY" then return "k" end end
---     local get = function(url: string, _: {string: string}): Budget.Reply?, string
---       if url:match("/key$") then return { status = 200, body = '{"data":{"usage":1.5,"limit":10,"limit_remaining":8.5}}' }, "" end
---       return { status = 403, body = '{"error":{"message":"management key needed"}}' }, ""
---     end
---     print(Budget.openrouter(env, get).left) -- 8.5

local Clock = require("cosmic.clock")
local Json = require("cosmic.json")
local String = require("cosmic.string")
local Time = require("cosmic.time")

local record Budget
  --- An HTTP reply: its status and body.
  record Reply
    --- The HTTP status.
    status: integer
    --- The body, as it came.
    body: string
  end

  --- What sends a GET of `url` with `headers`: the reply, or nil and why where none came.
--- The value of `name` in `env`, where it is set and not blank.
local function set_in(env: function(string): string?, name: string): string?
--- The number at `name` of `object`: a JSON number or a numeric string; nil where it is neither.
local function number_at(object: {string: Json.Value}, name: string): number?
--- The words of a refusal's body (`error.message`, or `error` itself where it is a string), or its status.
local function refused(reply: Budget.Reply): string
--- The decoded body of a GET of `url`, or why there is none: it failed, was refused or is not JSON.
local function got_object(get: Budget.Get, url: string, headers: {string: string}): Got
--- OpenRouter's API root, from OPENROUTER_BASE_URL where set.
local function openrouter_root(env: function(string): string?): string
--- The Admin API key in `env`: ANTHROPIC_ADMIN_KEY, or ANTHROPIC_API_KEY where it is one.
local function admin_key(env: function(string): string?): string?
