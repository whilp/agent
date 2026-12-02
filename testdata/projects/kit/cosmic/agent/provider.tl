--- @public
--- Where `cosmic agent` sends its conversation: a provider says how one
--- request to a model's API is made and how its streamed reply is read.
--- The conversation itself is kept in the Messages API's form whichever
--- provider serves it, so a session goes on across providers.
---
--- A provider gives:
---
--- - `body`, the request's JSON, from an [`Provider.Input`];
--- - `headers`, the request's headers, from those a credential signs with;
--- - `message`, a streamed reply read as one Messages API message (its
---   content blocks whole, a tool call's input decoded, its usage); and
--- - `explain`, what a failed request's status and body say to the
---   person (or the model) who must act on them.
---
--- [`cosmic.agent.anthropic`] is the Messages API and
--- [`cosmic.agent.openrouter`] is OpenRouter, which serves many models
--- through OpenAI's chat completions API. `cosmic agent` picks one with
--- `--provider`; a program sets `provider` of [`cosmic.agent.Options`].
---
---     local Agent = require("cosmic.agent")
---     local OpenRouter = require("cosmic.agent.openrouter")
---     local sign = assert(OpenRouter.sign(Env.get))
---     local agent = Agent.new({ provider = OpenRouter.provider, sign = sign, cwd = ".",
---       model = "anthropic/claude-haiku-4.5" })

local Json = require("cosmic.json")
local Stream = require("cosmic.agent.stream")

local record Provider
  --- What one request is made from.
  record Input
    --- The model, as the provider names it.
    model: string
    --- How hard it thinks: low, medium, high, xhigh or max.
    effort: string
    --- The system prompt, which every session with the same project reads alike.
    system: string
    --- What follows the system prompt: the working directory and the MCP servers; "" for none.
    where: string
