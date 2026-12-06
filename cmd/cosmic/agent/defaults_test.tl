--- cmd.cosmic.agent.defaults: /default words, and the command line `cosmic agent new` stands for.

local Defaults = require("cmd.cosmic.agent.defaults")

local function test_words_name_a_kind_a_model_and_an_effort_in_any_order()
  local c = assert(Defaults.parse({ "high", "claude-opus-4-5", "Bridge" }))
  assert(c.kind == "bridge" and c.model == "claude-opus-4-5" and c.effort == "high" and not c.clear)
  assert(assert(Defaults.parse({ "clear" })).clear)
end

local function test_words_that_say_one_thing_twice_are_refused()
  assert(Defaults.parse({ "cosmic", "bridge" }) == nil)
  assert(Defaults.parse({ "opus", "sonnet" }) == nil)
  assert(Defaults.parse({ "clear", "opus" }) == nil)
  assert(Defaults.parse({ "no such model!" }) == nil)
end

local function test_new_starts_the_chosen_kind_with_its_model_and_effort()
  assert(table.concat(Defaults.argv({}, {}), " ") == "agent chat --new")
  assert(table.concat(Defaults.argv({ model = "haiku", effort = "low" }, { "-x", "y" }), " ") ==
      "agent chat --new --model haiku --effort low -- -x y")
  -- Claude Code cannot use an OpenRouter model: bridge mode leaves it out.
  assert(table.concat(Defaults.argv({ kind = "bridge", model = "openai/gpt-5", effort = "max" }, {}), " ") ==
      "agent bridge --effort max")
end

local function test_a_setting_that_is_not_one_counts_as_none()
  local env: {string: string} = { AGENT_KIND = "codex", AGENT_MODEL = "sonnet", AGENT_EFFORT = "huge" }
  local chosen = Defaults.chosen(function(name: string): string? return env[name] end)
  assert(chosen.kind == nil and chosen.model == "sonnet" and chosen.effort == nil)
  assert(Defaults.said(chosen) == "cosmic · sonnet · default effort")
end
