--- @public
--- How `cosmic agent` signs its requests, in the order the SDKs look:
--- ANTHROPIC_API_KEY, else ANTHROPIC_AUTH_TOKEN, else Workload Identity
--- Federation, whose identity token (a JWT from the workload's identity
--- provider) is exchanged at /v1/oauth/token for a short-lived access
--- token, and exchanged again before that one expires.
---
--- cosmic agent calls the Claude API, signed with the first of these that
--- is set:
---
---     ANTHROPIC_API_KEY      an API key, sent as x-api-key
---     ANTHROPIC_AUTH_TOKEN   an OAuth token, sent as a bearer token
---     federation             Workload Identity Federation, below
---
--- Federation exchanges an identity token from the workload's identity
--- provider (a JWT) at /v1/oauth/token for a short-lived access token,
--- and exchanges again two minutes before that one expires. It needs:
---
---     ANTHROPIC_FEDERATION_RULE_ID    the rule (fdrl_...)
---     ANTHROPIC_ORGANIZATION_ID       the organization's UUID
---     ANTHROPIC_IDENTITY_TOKEN_FILE   the JWT's file, read at each exchange,
---       or ANTHROPIC_IDENTITY_TOKEN   the JWT itself
---     ANTHROPIC_WORKSPACE_ID          the workspace (wrkspc_...), where the
---                                     rule has more than one
---     ANTHROPIC_SERVICE_ACCOUNT_ID    the service account (svac_...), optional
---
--- ANTHROPIC_BASE_URL, where set, replaces https://api.anthropic.com.
---
--- A model named as OpenRouter names it, with its maker before a slash
--- (openai/gpt-5, anthropic/claude-sonnet-4.5), goes to OpenRouter
--- ([`cosmic.agent.openrouter`]), signed with OPENROUTER_API_KEY as a
--- bearer token ([`Auth.openrouter`]).
---
--- --model opus is claude-opus-5-5, --model sonnet (the default) is
--- claude-sonnet-5-5, and --model haiku is claude-haiku-5-5: the latest
--- of each. --effort is low for haiku and medium for the rest, unless it
--- says another.
--- Thinking is adaptive, and a refusal falls back to another model on
--- the server.

local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
--- Exchanges the identity token for an access token, or nil and why.
local function exchange(env: function(string): string?, base: string, send: Auth.Send): Held?, string
--- What signs every request with `headers`.
local function fixed(headers?: {string: string}): Auth.Sign
