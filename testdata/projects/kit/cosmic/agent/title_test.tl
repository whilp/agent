--- The session namer: the request it sends through its own provider, apart from the session's, what it leaves
--- out of a request, and that a failure names nothing and keeps nothing.

local Agent = require("cosmic.agent")
local agent_fixture = require("build.agent_fixture")
local Anthropic = require("cosmic.agent.anthropic")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local OpenRouter = require("cosmic.agent.openrouter")
local Provider = require("cosmic.agent.provider")
local Test = require("cosmic.test")

Test.policy{ env = { "TMPDIR" } }

local WORDS: {Json.Value} = {
  { role = "user", content = "the retry test is flaky" },
  { role = "assistant", content = { { type = "text", text = "I will look at it." } } },
}

local function has(text: string, part: string): boolean
  return text:find(part, 1, true) ~= nil
end

local function chunk(data: string): string
  return "data: " .. data .. "\n\n"
end

--- A reply of `status` that reads `text` whole, kept with the url and body it was sent.
local record Seen
  urls: mut {string}
  bodies: mut {string}
  send: Agent.Send
end

local function replying(status: integer, text: string): Seen
  local urls: mut {string} = {}
  local bodies: mut {string} = {}
  local function send(url: string, opts: Http.OpenOptions): Agent.Reply?, string
    urls[#urls + 1] = url
    bodies[#bodies + 1] = opts.body or ""

local function session(namer?: Agent.Namer, send?: Agent.Send): Agent.Session
      error("the session's provider named a session")
      error("the session's provider named a session")
local function test_anthropic_names_with_haiku_through_the_messages_api()
local function test_a_session_of_any_provider_is_named_by_its_namer_on_openrouter()
local function test_no_namer_and_a_failed_request_name_nothing()
