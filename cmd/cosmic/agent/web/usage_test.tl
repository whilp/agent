--- The composer bar's budget ([`cmd.cosmic.agent.web.usage`]) of what OpenRouter says, as [`Budget.openrouter`] reads it.
local Budget = require("cosmic.agent.budget")
local Usage = require("cmd.cosmic.agent.web.usage")

local KEY <const> = '{"data":{"label":"sk-or-v1-abc...xyz","usage":12.5,"usage_daily":1.25,"usage_weekly":4,' ..
  '"usage_monthly":12.5,"limit":50,"limit_remaining":37.5,"is_free_tier":false,"rate_limit":{"requests":-1,"interval":"10s"}}}'
local CREDITS <const> = '{"data":{"total_credits":100.5,"total_usage":25.25}}'

--- What OpenRouter says where /key answers `key` and /credits answers `credits` (a 403 where nil).
local function reading(key: string, credits?: string): Budget.Reading
  local env = function(name: string): string?
    if name == "OPENROUTER_API_KEY" then return "k" end
    return nil
  end
  return Budget.openrouter(env, function(url: string, _: {string: string}): Budget.Reply?, string
    if url:match("/key$") ~= nil then return { status = 200, body = key }, "" end
    if credits ~= nil then return { status = 200, body = credits }, "" end
    return { status = 403, body = '{"error":{"message":"Only management keys can fetch credits"}}' }, ""
  end)
end

local function test_the_short_form_is_what_is_left_then_the_balance_then_the_spend()
  assert(Usage.short(reading(KEY, CREDITS)) == "$37.50 left")
  local open = '{"data":{"label":"k","usage":3,"limit":null,"limit_remaining":null,"is_free_tier":true}}'
  assert(Usage.short(reading(open, CREDITS)) == "$75.25 left")
  local alone = reading(open)
  assert(Usage.short(alone) == "$3.00 spent" and alone.note:find("management keys", 1, true) ~= nil, alone.note)
  assert(Usage.short({ provider = "openrouter", connection = "key", exposes = "", note = "", spent = 0.0123 }) ==
      "$0.0123 spent")
  assert(Usage.short({ provider = "openrouter", connection = "none", exposes = "", note = "" }) == "")
end

local function test_target_reads_tokens_with_a_unit_and_defaults_to_250k()
  assert(Usage.target(nil) == 250000 and Usage.target("") == 250000 and Usage.target("x") == 250000)
  assert(Usage.target("0") == 250000 and Usage.target("-5") == 250000)
  assert(Usage.target("300000") == 300000 and Usage.target(" 128k ") == 128000 and Usage.target("1.5M") == 1500000)
end

local function test_percent_is_the_keys_limit_else_the_accounts_credits()
  assert(Usage.percent(reading(KEY, CREDITS)) == 25)
  local open = '{"data":{"label":"k","usage":3,"limit":null}}'
  assert(Usage.percent(reading(open, CREDITS)) == 25)
  assert(Usage.percent(reading(open)) == nil)
end
