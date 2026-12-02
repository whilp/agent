--- What the providers' APIs say of spend and what is left, read with fixed replies: OpenRouter's key and credits,
--- Anthropic's organization cost (the analytics API, its pages, the older report it falls back to), the connection
--- each credential makes, and the paths a raw read may take.

local Budget = require("cosmic.agent.budget")
local Test = require("cosmic.test")

Test.policy{}

local function env_of(values: {string: string}): function(string): string?
  return function(name: string): string? return values[name] end
end

--- A getter that answers each URL whose start `replies` names, and notes each URL and its headers.
local function fake(replies: {string: Budget.Reply}, asked: mut {string}, sent?: mut {{string: string}}): Budget.Get
  return function(url: string, headers: {string: string}): Budget.Reply?, string
    asked[#asked + 1] = url
    if sent ~= nil then sent[#sent + 1] = headers end
    local best: string? = nil
    for prefix in pairs(replies) do
      if url:sub(1, #prefix) == prefix and (best == nil or #prefix > #best) then best = prefix end
    end
    if best == nil then return nil, "no route to " .. url end
    return replies[best], ""
  end
end

local function test_openrouter_reads_the_key_and_the_credits()
  local asked: mut {string} = {}
  local sent: mut {{string: string}} = {}
  local get = fake({
    ["https://openrouter.ai/api/v1/key"] = { status = 200, body = '{"data":{"label":"sk-or-v1-abc","usage":12.5,' ..
        '"usage_daily":1.25,"usage_weekly":"3.5","usage_monthly":9,"limit":20,"limit_remaining":7.5,"is_free_tier":false}}' },
    ["https://openrouter.ai/api/v1/credits"] = { status = 200, body = '{"data":{"total_credits":50,"total_usage":12.5}}' },
  }, asked, sent)
  local r = Budget.openrouter(env_of({ OPENROUTER_API_KEY = "sk-or-secret" }), get)
  assert(r.provider == "openrouter" and r.connection == "key" and r.note == "", r.note)
  assert(r.spent == 12.5 and r.daily == 1.25 and r.weekly == 3.5 and r.monthly == 9)
  assert(r.limit == 20 and r.left == 7.5 and r.free == false and r.label == "sk-or-v1-abc")
  assert(r.credits == 50 and r.used == 12.5 and r.balance == 37.5)
local function test_openrouter_says_why_the_credits_are_missing()
local function test_no_credential_reads_nothing_and_says_how()
local function test_anthropic_sums_the_cost_over_pages_in_dollars()
local function test_anthropic_falls_back_to_the_older_report_and_splits_long_ranges()
local function test_anthropic_says_why_a_refusal_stopped_it()
local function test_a_raw_read_takes_only_the_usage_paths()
local function test_read_names_the_providers()
local function test_a_reading_goes_as_json_and_back()
  local Json = require("cosmic.json")
  if value == nil then error(tostring(bad)) end
