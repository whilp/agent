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
    local left: string? = text
    return { status = status, headers = {}, close = function() end, read = function(): string?, string
      local piece = left
      left = nil
      return piece, ""
    end }, ""
  end
  return { urls = urls, bodies = bodies, send = send }
end

local function session(namer?: Agent.Namer, send?: Agent.Send): Agent.Session
  -- The session's own provider is one that must never be asked.
  local own: Provider = {
    name = "own", base_url = "https://own.test", path = "/x", betas = "", warms = false, diagnoses = false,
    reports_cost = false, takes_audio = false, headers = function(h: {string: string}): {string: string}
      return h
    end,
    body = function(_: Provider.Input): {string: Json.Value}
      error("the session's provider named a session")
    end,
    message = function(): {string: Json.Value}?, string
      error("the session's provider named a session")
    end,
    explain = function(_: integer, body: string): string return body end,
  }
  return Agent.new({ model = "expensive/model", sign = agent_fixture.keyed("own"), cwd = "/", provider = own,
    namer = namer, send = send, messages = WORDS, system = "" })
end

local function test_a_summary_reads_the_end_and_says_what_the_session_does_now()
  local api = agent_fixture.api({ agent_fixture.text_reply("\"looking at the flaky retry test.\"\nmore") })
  local s = session({ provider = Anthropic.provider, model = Agent.MODELS.haiku, sign = agent_fixture.keyed("k"),
    base_url = "https://api.test" }, api.send)
  local line, why = s:summary()
  assert(line == "looking at the flaky retry test", tostring(line) .. why)
  local sent = agent_fixture.sent(api, 1)
  local body = assert(Json.encode(sent))
  assert(sent["max_tokens"] == 80 and has(body, "one line alone"), body)
  -- The end of a long conversation, not its start.
  local long: {Json.Value} = { { role = "user", content = "first " .. string.rep("x", 7000) },
    { role = "assistant", content = "last words" } }
  local words = assert(Agent.recent_words(long))
  assert(has(words, "last words") and not has(words, "first "), words:sub(1, 40))
end

local function test_anthropic_names_with_haiku_through_the_messages_api()
  local api = agent_fixture.api({ agent_fixture.text_reply("  \"Fix the flaky retry test.\"\nmore") })
  local s = session({ provider = Anthropic.provider, model = Agent.MODELS.haiku, sign = agent_fixture.keyed("k"),
    base_url = "https://api.test" }, api.send)
  local name, why = s:title()
  assert(name == "Fix the flaky retry test", tostring(name) .. why)
  local sent = agent_fixture.sent(api, 1)
  assert(sent["model"] == Agent.MODELS.haiku and sent["max_tokens"] == 60, assert(Json.encode(sent)))
  for _, k in ipairs({ "tools", "thinking", "fallbacks", "diagnostics", "cache_control", "context_management" }) do
    assert(sent[k] == nil, k)
  end
  assert(has(agent_fixture.said(api, 1), "the retry test is flaky"))
  assert(#s.messages == 2 and #api.sent == 1)
end

local function test_a_session_of_any_provider_is_named_by_its_namer_on_openrouter()
  local wire = chunk('{"id":"g","model":"m","choices":[{"delta":{"content":"flaky retry"}}]}') ..
    chunk('{"choices":[{"delta":{"content":" test"},"finish_reason":"stop"}]}') ..
    chunk('{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":3,"cost":0.0001}}') .. "data: [DONE]\n\n"
  local seen = replying(200, wire)
  local sign = assert(OpenRouter.sign(function(n: string): string?
    if n == "OPENROUTER_API_KEY" then return "k" end
    return nil
  end))
  local s = session({ provider = OpenRouter.provider, model = "anthropic/claude-haiku-4.5", sign = sign,
    base_url = "https://or.test/api/v1" }, seen.send)
  local name, why = s:title()
  assert(name == "flaky retry test", tostring(name) .. why)
  assert(seen.urls[1] == "https://or.test/api/v1/chat/completions", seen.urls[1])
  local body = assert(seen.bodies[1])
  assert(has(body, '"model":"anthropic/claude-haiku-4.5"') and has(body, '"max_tokens":60'), body)
  assert(not has(body, "tools") and not has(body, "expensive"), body)
  assert(#s.messages == 2)
end

local function test_no_namer_and_a_failed_request_name_nothing()
  local none, why = session():title()
  assert(none == nil and has(why, "no namer"), why)
  local seen = replying(401, '{"error":{"message":"no"}}')
  local sign = assert(OpenRouter.sign(function(n: string): string?
    if n == "OPENROUTER_API_KEY" then return "k" end
    return nil
  end))
  local s = session({ provider = OpenRouter.provider, model = "x/y", sign = sign }, seen.send)
  local name, failed = s:title()
  assert(name == nil and has(failed, "OPENROUTER_API_KEY"), failed)
  -- A stream that is cut, and a reply with no words.
  local cut = session({ provider = OpenRouter.provider, model = "x/y", sign = sign },
    replying(200, chunk('{"choices":[{"delta":{"content":"x"}}]}')).send)
  assert(cut:title() == nil)
  local blank = session({ provider = Anthropic.provider, model = Agent.MODELS.haiku, sign = agent_fixture.keyed("k"),
    base_url = "https://api.test" }, agent_fixture.api({ agent_fixture.text_reply(" \" \" ") }).send)
  assert(blank:title() == nil)
  local empty = Agent.new({ sign = agent_fixture.keyed("k"), cwd = "/", system = "" })
  local nothing, empty_why = empty:title()
  assert(nothing == nil and has(empty_why, "no words"), empty_why)
end
