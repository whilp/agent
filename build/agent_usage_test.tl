local Usage = require("build.agent_usage")

local KEY <const> = '{"data":{"label":"sk-or-v1-abc...xyz","usage":12.5,"usage_daily":1.25,"usage_weekly":4,' ..
  '"usage_monthly":12.5,"limit":50,"limit_remaining":37.5,"is_free_tier":false,"rate_limit":{"requests":-1,"interval":"10s"}}}'
local CREDITS <const> = '{"data":{"total_credits":100.5,"total_usage":25.25}}'

local function test_both_replies_make_a_whole_info()
  local info = assert(Usage.parse(KEY, CREDITS))
  assert(info.spent == 12.5 and info.daily == 1.25 and info.limit == 50 and info.left == 37.5)
  assert(info.credits == 100.5 and info.used == 25.25 and info.balance == 75.25)
  assert(info.credits_note == "" and not info.free and info.label == "sk-or-v1-abc...xyz")
  assert(Usage.short(info) == "$37.50 left")
end

local function test_a_key_without_a_limit_shows_the_balance_and_then_the_spend()
  local open = '{"data":{"label":"k","usage":3,"limit":null,"limit_remaining":null,"is_free_tier":true}}'
  local info = assert(Usage.parse(open, CREDITS))
  assert(info.limit == nil and info.left == nil and info.free)
  assert(Usage.short(info) == "$75.25 left")
  local alone = assert(Usage.parse(open, nil, "credits: HTTP 403"))
  assert(Usage.short(alone) == "$3.00 spent" and alone.credits_note == "credits: HTTP 403")
end

local function test_credits_that_are_refused_leave_the_keys_numbers_and_say_why()
  local refused = '{"error":{"code":403,"message":"Only management keys can fetch credits"}}'
  local info = assert(Usage.parse(KEY, refused))
  assert(info.left == 37.5 and info.balance == nil)
  assert(info.credits_note:find("management keys", 1, true) ~= nil, info.credits_note)
  assert(Usage.html(info):find("management keys", 1, true) ~= nil)
end

local function test_numbers_given_as_text_are_read()
  local info = assert(Usage.parse('{"data":{"usage":"2.5","limit_remaining":"1"}}'))
  assert(info.spent == 2.5 and info.left == 1)
  assert(Usage.short({ spent = 0.0123, free = false, label = "", credits_note = "" }) == "$0.0123 spent")
end

local function test_nothing_usable_is_refused_with_a_reason()
  local none, why = Usage.parse("not json", nil)
  assert(none == nil and why:find("key:", 1, true) ~= nil, why)
  local empty, empty_why = Usage.parse(nil, nil)
  assert(empty == nil and empty_why ~= "")
  local err, err_why = Usage.parse('{"error":{"message":"No auth credentials found"}}')
  assert(err == nil and err_why:find("No auth credentials found", 1, true) ~= nil, err_why)
end

local function test_read_asks_both_paths_and_names_a_failed_fetch()
  local asked: mut {string} = {}
  local info = assert(Usage.read(function(path: string): string?, string
    asked[#asked + 1] = path
    return (if path == "/key" then KEY else CREDITS end), ""
  end))
  assert(table.concat(asked, ",") == "/key,/credits" and info.balance == 75.25)
  local down, why = Usage.read(function(_path: string): string?, string return nil, "timed out" end)
  assert(down == nil and why == "OpenRouter: timed out", why)
  local half = assert(Usage.read(function(path: string): string?, string
    if path == "/key" then return KEY, "" end
    return nil, "HTTP 403"
  end))
  assert(half.credits_note == "credits: HTTP 403" and half.left == 37.5)
end

local function test_html_escapes_and_lists_the_sums()
  local info = assert(Usage.parse('{"data":{"label":"<b>k</b>","usage":1}}'))
  local html = Usage.html(info)
  assert(html:find("<b>k", 1, true) == nil and html:find("&lt;b&gt;k", 1, true) ~= nil, html)
  assert(html:find("Key spent", 1, true) ~= nil and html:find("$1.00", 1, true) ~= nil, html)
end

local function test_target_reads_tokens_with_a_unit_and_defaults_to_250k()
  assert(Usage.target(nil) == 250000 and Usage.target("") == 250000 and Usage.target("x") == 250000)
  assert(Usage.target("0") == 250000 and Usage.target("-5") == 250000)
  assert(Usage.target("300000") == 300000 and Usage.target(" 128k ") == 128000 and Usage.target("1.5M") == 1500000)
end

local function test_percent_is_the_keys_limit_else_the_accounts_credits()
  assert(Usage.percent((assert(Usage.parse(KEY, CREDITS)))) == 25)
  local open = '{"data":{"label":"k","usage":3,"limit":null}}'
  assert(Usage.percent((assert(Usage.parse(open, CREDITS)))) == 25)
  assert(Usage.percent((assert(Usage.parse(open)))) == nil)
end
