--- The Messages API provider: the request it writes.

local Anthropic = require("cosmic.agent.anthropic")
local Json = require("cosmic.json")
local Test = require("cosmic.test")

Test.policy{}

local function body_of(model: string): {string: Json.Value}
  return Anthropic.provider.body({ model = model, effort = "low", system = "", where = "",
    tools = Json.array({}), messages = Json.array({}), max_tokens = 5, stream = false })
end

local function test_a_claude_before_4_6_gets_no_adaptive_thinking_nor_effort()
  for _, model in ipairs({ "claude-haiku-5-5", "claude-opus-4-6", "claude-sonnet-4-6", "claude-fable-5-2" }) do
    local out = body_of(model)
    assert(out["thinking"] ~= nil and out["output_config"] ~= nil, model)
  end
  for _, model in ipairs({ "claude-haiku-4-5", "claude-sonnet-4-5", "claude-opus-4-1", "claude-sonnet-4",
      "claude-3-5-sonnet-20241022", "claude-3-7-sonnet-latest" }) do
    local out = body_of(model)
    assert(out["thinking"] == nil and out["output_config"] == nil and out["context_management"] == nil, model)
  end
end
