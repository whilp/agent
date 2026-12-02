--- @public
--- OpenRouter as a [`cosmic.agent.provider`]: many vendors' models behind
--- one key, through OpenAI's chat completions API with tool calls. Use
--- it with `cosmic agent --provider openrouter --model anthropic/claude-haiku-4.5`, or
--- another model of the form `maker/model` (the models are listed at
--- https://openrouter.ai/models; a model must support tools).
---
--- It signs with OPENROUTER_API_KEY, sent as a bearer token and never
--- kept or shown. OPENROUTER_BASE_URL, where set, replaces
--- https://openrouter.ai/api/v1.
---
--- The conversation stays in the Messages API's form. A request shows
--- it as chat messages: the system prompt first, a tool's result as a
--- message of role tool, a thinking block left out. A reply's chunks are
--- put back together as one message: its text, then each tool call with
--- its input decoded. The usage is OpenRouter's own: its `cost` (USD) is
--- the request's cost, so any model has one. --effort goes as the
--- request's reasoning effort (xhigh and max as high). There is no
--- server-side compaction, so a conversation that outgrows the model's
--- context fails with the provider's own words, and there is no cache
--- warming: the provider's cache is its own.

local Auth = require("cosmic.agent.auth")
local Json = require("cosmic.json")
local Sse = require("cosmic.sse")
local Provider = require("cosmic.agent.provider")
local Stream = require("cosmic.agent.stream")

local record OpenRouter
  --- OpenRouter's chat completions API.
  provider: Provider
  --- The API's root, from OPENROUTER_BASE_URL in the environment `env` reads, else the default.
  base_url: function(env: function(string): string?): string
  --- What signs requests, from the environment `env` reads: nil and why where it has no key.
  sign: function(env: function(string): string?): Auth.Sign?, string
  models: function(reply_body: string): {Json.Value}?, string
end

local ROOT <const> = "https://openrouter.ai/api/v1"
local NO_INPUT <const>: {string: Json.Value} = {}
--- What signs every request with `headers`.
local function fixed(headers?: {string: string}): Auth.Sign
--- The text of a message's content, which is a string or blocks.
local function blocks_of(content?: Json.Value): {Json.Value}
--- The text a tool result holds: a string, or the text of its blocks.
local function result_text(content?: Json.Value): string
--- The data URL of an image block's `source` (base64 bytes and their type), or nil for any other source.
local function image_url(source?: Json.Value): string?
--- The conversation as chat messages.
local function chat_messages(input: Provider.Input): {Json.Value}
--- The tools as chat completions' functions.
local function functions(tools: Json.Value): {Json.Value}

local function body(input: Provider.Input): {string: Json.Value}

local function headers(signed: {string: string}): {string: string}

local function count(v?: Json.Value): integer
--- What an error object says, as the provider wrote it.
local function said(e?: Json.Value): string
