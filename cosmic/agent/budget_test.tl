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
  assert(#asked == 2 and sent[1]!["authorization"] == "Bearer sk-or-secret")
end

local function test_openrouter_says_why_the_credits_are_missing()
  local get = fake({
    ["https://or.test/v1/key"] = { status = 200, body = '{"data":{"usage":1}}' },
    ["https://or.test/v1/credits"] = { status = 403, body = '{"error":{"message":"Only management keys can fetch credits"}}' },
  }, {})
  local r = Budget.openrouter(env_of({ OPENROUTER_API_KEY = "k", OPENROUTER_BASE_URL = "https://or.test/v1/" }), get)
  assert(r.spent == 1 and r.balance == nil)
  assert(r.note:find("/credits: HTTP 403: Only management keys", 1, true) ~= nil, r.note)
end

local function test_no_credential_reads_nothing_and_says_how()
  local asked: mut {string} = {}
  local get = fake({}, asked)
  local o = Budget.openrouter(env_of({}), get)
  assert(o.connection == "none" and o.note:find("/connect openrouter", 1, true) ~= nil)
  local a = Budget.anthropic(env_of({ ANTHROPIC_API_KEY = "sk-ant-api03-x" }), get)
  assert(a.connection == "api key" and a.cost == nil and a.note:find("ANTHROPIC_ADMIN_KEY", 1, true) ~= nil, a.note)
  assert(a.exposes:find("no API gives a prepaid balance", 1, true) ~= nil)
  assert(#asked == 0)
  assert(Budget.connection(env_of({ ANTHROPIC_AUTH_TOKEN = "t" })) == "sign-in token")
  assert(Budget.connection(env_of({ ANTHROPIC_API_KEY = "sk-ant-admin01-x" })) == "admin key")
end

local function test_anthropic_sums_the_cost_over_pages_in_dollars()
  local asked: mut {string} = {}
  local sent: mut {{string: string}} = {}
  local root = "https://api.anthropic.com/v1/organizations/analytics/cost?"
  local first = { status = 200, body = '{"data":[{"model":"claude-opus-5-5","amount":"1250.5","list_amount":"1300",' ..
      '"currency":"USD"}],"has_more":true,"next_page":"p2","data_refreshed_at":"2026-11-30T00:00:00Z"}' }
  local second = { status = 200, body = '{"data":[{"model":"claude-haiku-5-5","amount":50}],"has_more":false,"next_page":null}' }
  local get: Budget.Get = function(url: string, headers: {string: string}): Budget.Reply?, string
    asked[#asked + 1] = url
    sent[#sent + 1] = headers
    if url:sub(1, #root) ~= root then return nil, "unexpected " .. url end
    if url:find("&page=p2", 1, true) ~= nil then return second, "" end
    return first, ""
  end
  -- 2026-11-30 12:00 UTC: this month began 2026-11-01.
  local now = 1796040000
  local r = Budget.anthropic(env_of({ ANTHROPIC_ADMIN_KEY = "sk-ant-admin01-k" }), get, { by = { "model" } }, now)
  assert(r.connection == "admin key" and r.note == "", r.note)
  assert(#asked == 2, #asked)
  assert(asked[1]!:find("starting_at=2026-11-01T00%3A00%3A00Z", 1, true) ~= nil, asked[1])
  assert(asked[1]!:find("group_by%5B%5D=model", 1, true) ~= nil, asked[1])
  assert(sent[1]!["x-api-key"] == "sk-ant-admin01-k" and sent[1]!["anthropic-beta"] == Budget.ANALYTICS_BETA)
  local rows = r.rows!
  assert(#rows == 2 and rows[1]!.cost == 12.505 and rows[1]!.list == 13 and rows[1]!.group["model"] == "claude-opus-5-5")
  assert(math.abs(r.cost! - 13.005) < 1e-9 and r.refreshed == "2026-11-30T00:00:00Z", r.cost)
  assert(r.since == 1793491200 and r.before == now)
end

local function test_anthropic_falls_back_to_the_older_report_and_splits_long_ranges()
  local asked: mut {string} = {}
  local get = fake({
    ["https://api.anthropic.com/v1/organizations/analytics/cost"] = { status = 404, body = '{"error":{"message":"not found"}}' },
    ["https://api.anthropic.com/v1/organizations/cost_report"] = { status = 200, body = '{"data":[{"starting_at":' ..
        '"2026-10-01T00:00:00Z","ending_at":"2026-10-02T00:00:00Z","results":[{"amount":"200","description":"x"}]}],"has_more":false}' },
  }, asked)
  local since = 1790812800 -- 2026-10-01
  local r = Budget.anthropic(env_of({ ANTHROPIC_ADMIN_KEY = "a" }), get, { since = since, before = since + 40 * 86400 })
  -- Two spans of at most 31 days; the first falls back, and the second asks the older report at once.
  assert(#asked == 3, #asked)
  assert(asked[3]!:find("/cost_report?", 1, true) ~= nil, asked[3])
  assert(r.cost == 4 and #r.rows! == 2 and r.rows![1]!.group["starting_at"] == "2026-10-01T00:00:00Z")
  assert(r.rows![1]!.group["description"] == "x")
  assert(r.note:find("older cost report", 1, true) ~= nil)
end

local function test_anthropic_says_why_a_refusal_stopped_it()
  local get = fake({
    ["https://api.anthropic.com/"] = { status = 401, body = '{"error":{"message":"invalid x-api-key"}}' },
  }, {})
  local r = Budget.anthropic(env_of({ ANTHROPIC_ADMIN_KEY = "bad" }), get, nil, 1796040000)
  assert(r.cost == nil and r.note == "anthropic: HTTP 401: invalid x-api-key", r.note)
end

local function test_a_raw_read_takes_only_the_usage_paths()
  assert(Budget.allowed("openrouter", "/key"))
  assert(Budget.allowed("openrouter", "/generation?id=gen-1"))
  assert(Budget.allowed("anthropic", "/v1/organizations/analytics/usage?starting_at=x"))
  assert(Budget.allowed("anthropic", "/v1/organizations/usage_report/messages?x=1"))
  assert(not Budget.allowed("openrouter", "/keys"))
  assert(not Budget.allowed("openrouter", "/chat/completions"))
  assert(not Budget.allowed("anthropic", "/v1/organizations/api_keys"))
  assert(not Budget.allowed("anthropic", "/v1/organizations/analytics/cost/../../users"))
  assert(not Budget.allowed("gemini", "/key"))
  local asked: mut {string} = {}
  local get = fake({ ["https://openrouter.ai/api/v1/activity"] = { status = 200, body = '{"data":[{"model":"a/b","usage":1}]}' } }, asked)
  local value, why = Budget.fetch("openrouter", "/activity", env_of({ OPENROUTER_API_KEY = "k" }), get)
  assert(value ~= nil, why)
  local _, refused = Budget.fetch("anthropic", "/v1/organizations/cost_report", env_of({ ANTHROPIC_API_KEY = "sk-ant-api03" }), get)
  assert(refused:find("Admin API key", 1, true) ~= nil and #asked == 1, refused)
end

local function test_read_names_the_providers()
  local r, why = Budget.read("gemini", env_of({}), fake({}, {}))
  assert(r == nil and why:find("anthropic and openrouter", 1, true) ~= nil)
end

local function test_a_reading_goes_as_json_and_back()
  local Json = require("cosmic.json")
  local r: Budget.Reading = { provider = "anthropic", connection = "admin key", exposes = "e", note = "",
    cost = 2.5, since = 10, before = 20, rows = { { cost = 2.5, group = { model = "m" } } } }
  local value, bad = Json.to_value(r)
  if value == nil then error(tostring(bad)) end
  local back = assert(Budget.reading_of(value))
  assert(back.cost == 2.5 and back.since == 10 and back.rows![1]!.group["model"] == "m" and back.left == nil)
  local none, why = Budget.reading_of(Json.null)
  assert(none == nil and why == "no reading")
end
