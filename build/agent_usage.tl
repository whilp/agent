--- What OpenRouter says of the key's budget and the account's credits, for the agent page: `/usage` shows it
--- and the composer's bar shows the short form. The HTTP is the caller's ([`Usage.read`] takes a getter), so
--- every part here is pure and a test can feed it fixed replies.
---
--- Two endpoints answer. GET /key gives the key's spend, its limit and what is left of it, and any key may
--- ask. GET /credits gives the account's credits bought and used, and OpenRouter may ask a management key
--- for it: where it refuses, the key's own numbers are shown and the page says so.

local Html = require("cosmic.html")
local Json = require("cosmic.json")

--- `text` escaped for HTML, as a string.
local function esc(text: string): string
  return Html.raw(Html.escape(text))
end

local record Usage
  --- What the replies hold. A number the replies lack is nil. All sums are US dollars.
  record Info
    --- The key's label, as OpenRouter names it ("sk-or-v1-abc...xyz").
    mut label: string
    --- The key's spend so far, and its spend today, this week and this month.
    mut spent?: number
    mut daily?: number
    mut weekly?: number
    mut monthly?: number
    --- The key's spend limit and what is left of it: nil for a key with no limit.
    mut limit?: number
    mut left?: number
    --- The account's credits bought and used, and what remains of them.
    mut credits?: number
    mut used?: number
    mut balance?: number
    --- True for a free-tier key.
    mut free: boolean
    --- Why the account's credits are not known, "" where they are.
    mut credits_note: string
  end

  --- The two replies' bodies (nil where one was not had) as an Info: nil and why where neither is usable.
  parse: function(key_body?: string, credits_body?: string, credits_note?: string): Usage.Info?, string
  --- Asks for both endpoints with `get` (a path such as "/key": the body, or nil and why) and parses them.
  read: function(get: function(path: string): string?, string): Usage.Info?, string
  --- The short form: "$4.20 left", "$12.30 spent", "" where nothing is known.
  short: function(info: Usage.Info): string
  --- The session length to aim for, from the CONTEXT_TARGET setting `text` ("250000", "250k", "1m"): the default
  --- 250000 where it is unset or not a positive number.
  target: function(text?: string): integer
  --- How much of the budget is spent, in whole percent: the key's spend of its limit where it has one, else the
  --- account's credits used. Nil where neither is known.
  percent: function(info: Usage.Info): integer?
  --- The page's panel, as markup.
  html: function(info: Usage.Info): string
end

--- The number at `name` of `object`: a JSON number or a numeric string. Nil where it is neither.
local function number_at(object: {string: Json.Value}, name: string): number?
  local v = object[name]
  if v is number then return v end
  if v is string then return tonumber(v) end
  return nil
end

--- The `data` object of reply `body`: nil and why.
local function data_of(body: string): {string: Json.Value}?, string
  local reply, bad = Json.decode_object(body)
  if reply == nil then return nil, "not JSON: " .. tostring(bad) end
  local data = Json.object_of(reply["data"])
  if data == nil then
    local err = Json.object_of(reply["error"])
    local message = if err ~= nil then Json.string_of(err["message"]) else nil end
    return nil, message or "the reply has no data"
  end
  return data, ""
end

function Usage.parse(key_body?: string, credits_body?: string, credits_note?: string): Usage.Info?, string
  local info: Usage.Info = { label = "", free = false, credits_note = credits_note or "" }
  local seen = false
  local trouble = ""
  if key_body ~= nil then
    local data, why = data_of(key_body)
    if data == nil then
      trouble = "key: " .. why
    else
      seen = true
      info.label = Json.string_of(data["label"]) or ""
      info.spent, info.daily, info.weekly, info.monthly =
        number_at(data, "usage"), number_at(data, "usage_daily"), number_at(data, "usage_weekly"), number_at(data, "usage_monthly")
      info.limit, info.left = number_at(data, "limit"), number_at(data, "limit_remaining")
      info.free = data["is_free_tier"] == true
    end
  end
  if credits_body ~= nil then
    local data, why = data_of(credits_body)
    if data == nil then
      if info.credits_note == "" then info.credits_note = "credits: " .. why end
      if trouble == "" then trouble = "credits: " .. why end
    else
      info.credits, info.used = number_at(data, "total_credits"), number_at(data, "total_usage")
      local bought, spent = info.credits, info.used
      if bought ~= nil and spent ~= nil then
        seen = true
        info.balance = bought - spent
        info.credits_note = ""
      end
    end
  end
  if not seen then
    return nil, (if trouble ~= "" then trouble else "OpenRouter gave nothing" end)
  end
  return info, ""
end

function Usage.read(get: function(path: string): string?, string): Usage.Info?, string
  local key_body, key_why = get("/key")
  local credits_body, credits_why = get("/credits")
  local note = if credits_body == nil then "credits: " .. tostring(credits_why) else "" end
  local info, why = Usage.parse(key_body, credits_body, note)
  if info == nil then
    return nil, (if key_body == nil then "OpenRouter: " .. tostring(key_why) else why end)
  end
  return info, ""
end

--- A sum of dollars: cents, and a tenth of a cent where it is under a dollar tenth.
local function money(n: number): string
  if n ~= 0 and math.abs(n) < 0.1 then return string.format("$%.4f", n) end
  return string.format("$%.2f", n)
end

function Usage.short(info: Usage.Info): string
  local left, balance, spent = info.left, info.balance, info.spent
  if left ~= nil then return money(left) .. " left" end
  if balance ~= nil then return money(balance) .. " left" end
  if spent ~= nil then return money(spent) .. " spent" end
  return ""
end

function Usage.target(text?: string): integer
  local digits, unit = (text or ""):lower():match("^%s*([%d%.]+)%s*([km]?)%s*$")
  local n = if digits ~= nil then tonumber(digits) else nil end
  if n == nil or n <= 0 then return 250000 end
  local scale = if unit == "k" then 1000 elseif unit == "m" then 1000000 else 1 end
  return math.floor(n * scale)
end

function Usage.percent(info: Usage.Info): integer?
  local spent, limit, used, credits = info.spent, info.limit, info.used, info.credits
  if spent ~= nil and limit ~= nil and limit > 0 then
    return math.floor(spent * 100 / limit + 0.5)
  end
  if used ~= nil and credits ~= nil and credits > 0 then
    return math.floor(used * 100 / credits + 0.5)
  end
  return nil
end

function Usage.html(info: Usage.Info): string
  local rows: mut {string} = {}
  local function row(name: string, value?: number, about?: string)
    if value == nil then return end
    local line = "<tr><th>" .. esc(name) .. "</th><td>" .. esc(money(value)) .. "</td><td>" ..
      esc(about or "") .. "</td></tr>"
    rows[#rows + 1] = line
  end
  row("Account balance", info.balance, "credits bought less credits used")
  row("Credits bought", info.credits)
  row("Credits used", info.used)
  row("Key limit", info.limit, if info.limit == nil then nil else "this key may spend up to this" end)
  row("Key left", info.left)
  row("Key spent", info.spent)
  row("Spent today", info.daily)
  row("Spent this week", info.weekly)
  row("Spent this month", info.monthly)
  local note = if info.credits_note ~= "" then '<p class="note">' .. esc(info.credits_note) .. "</p>" else "" end
  local head = if info.label ~= "" then '<p class="note">Key ' .. esc(info.label) ..
      (if info.free then " (free tier)" else "" end) .. "</p>" else "" end
  return head .. '<table class="usage">' .. table.concat(rows) .. "</table>" .. note
end

return Usage
