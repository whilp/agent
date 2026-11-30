--- @public
--- What a provider's own API says of what is spent and what is left, for the agent to read on its user's behalf
--- ([`cosmic.agent.host`]'s Host.budget and Host.provider_get). Each provider shows a different part:
---
--- - OpenRouter, with the OPENROUTER_API_KEY the agent signs with: GET /key gives the key's spend (in all, today,
---   this week, this month), its limit and what is left of it; GET /credits gives the account's credits bought and
---   used, which OpenRouter may keep for a management key. GET /activity (a management key) gives each day's spend
---   by model.
--- - Anthropic, with an Admin API key (ANTHROPIC_ADMIN_KEY, `sk-ant-admin...`, made in the Console): the
---   organization's cost in USD, by model and other groups, from the Usage and Cost Analytics API (or the older
---   cost report where that is not offered). Its data lags by up to a day. No Anthropic API gives a prepaid balance,
---   and a plain API key or a sign-in token reads no cost at all: what such a connection shows is the rate limits
---   on each reply's headers, which sessions.db keeps ([`cosmic.agent.history`]'s History.limits).
---
--- The HTTP is the caller's (a [`Budget.Get`]), so each part here can be tested with fixed replies; the credential is
--- read from `env` and never returned.
---
---     local Budget = require("cosmic.agent.budget")
---     local env = function(name: string): string? if name == "OPENROUTER_API_KEY" then return "k" end end
---     local get = function(url: string, _: {string: string}): Budget.Reply?, string
---       if url:match("/key$") then return { status = 200, body = '{"data":{"usage":1.5,"limit":10,"limit_remaining":8.5}}' }, "" end
---       return { status = 403, body = '{"error":{"message":"management key needed"}}' }, ""
---     end
---     print(Budget.openrouter(env, get).left) -- 8.5

local Clock = require("cosmic.clock")
local Json = require("cosmic.json")
local String = require("cosmic.string")
local Time = require("cosmic.time")

local record Budget
  --- An HTTP reply: its status and body.
  record Reply
    --- The HTTP status.
    status: integer
    --- The body, as it came.
    body: string
  end

  --- What sends a GET of `url` with `headers`: the reply, or nil and why where none came.
  type Get = function(url: string, headers: {string: string}): Reply?, string

  --- One row of Anthropic's cost: dollars, and what it is of.
  record Row
    --- The cost, in USD, after discounts and before credits.
    cost: number
    --- The list price, in USD, where the API gave one.
    list?: number
    --- What the row is of, as the API names it: `model`, `workspace_id`, `cost_type`, `starting_at` and the like.
    group: {string: string}
  end

  --- What to ask Anthropic's cost of.
  record Ask
    --- From this time (Unix seconds); the start of this month (UTC) where nil.
    since?: integer
    --- To this time (Unix seconds); now where nil.
    before?: integer
    --- What to group by, as the API names it: `model`, `workspace_id`, `api_key_id`, `service_tier`, `product`.
    by?: {string}
    --- A row a bucket: `1d` or `1h`. Nil: one row a group, over the whole range.
    bucket?: string
  end

  --- What a provider said. A number it did not give is nil. Sums are USD.
  record Reading
    --- `openrouter` or `anthropic`.
    mut provider: string
    --- How the agent reaches it: `key` (OpenRouter), `admin key`, `api key`, `sign-in token` or `federation`
    --- (Anthropic), or `none`.
    mut connection: string
    --- What this provider's API tells through this connection, in a sentence.
    mut exposes: string
    --- What could not be read and why, or how to read more; "" where nothing is missing.
    mut note: string
    --- OpenRouter: the key's label.
    mut label?: string
    --- OpenRouter: whether it is a free-tier key.
    mut free?: boolean
    --- OpenRouter: the key's spend in all.
    mut spent?: number
    --- OpenRouter: the key's spend today (UTC).
    mut daily?: number
    --- OpenRouter: the key's spend this week (UTC).
    mut weekly?: number
    --- OpenRouter: the key's spend this month (UTC).
    mut monthly?: number
    --- OpenRouter: the key's limit; nil for a key with no limit.
    mut limit?: number
    --- OpenRouter: what is left of the key's limit.
    mut left?: number
    --- OpenRouter: the account's credits bought.
    mut credits?: number
    --- OpenRouter: the account's credits used.
    mut used?: number
    --- OpenRouter: what remains of the account's credits.
    mut balance?: number
    --- Anthropic: the start of the range asked (Unix seconds).
    mut since?: integer
    --- Anthropic: the end of the range asked (Unix seconds).
    mut before?: integer
    --- Anthropic: the range's cost in all.
    mut cost?: number
    --- Anthropic: the cost's rows, by group and bucket.
    mut rows?: {Budget.Row}
    --- Anthropic: where complete data ends, as the API says (RFC 3339).
    mut refreshed?: string
  end

  openrouter: function(env: function(string): string?, get: Budget.Get): Budget.Reading
  anthropic: function(env: function(string): string?, get: Budget.Get, ask?: Budget.Ask, now?: integer): Budget.Reading
  read: function(provider: string, env: function(string): string?, get: Budget.Get, ask?: Budget.Ask,
    now?: integer): Budget.Reading?, string
  connection: function(env: function(string): string?): string
  --- A reading sent as JSON ([`Json.to_value`] of one) read back: nil and why where it is none.
  reading_of: function(value: Json.Value): Budget.Reading?, string
  allowed: function(provider: string, path: string): boolean, string
  fetch: function(provider: string, path: string, env: function(string): string?, get: Budget.Get): Json.Value?, string
  --- Anthropic's Admin API root.
  ANTHROPIC: string
  --- The beta the Usage and Cost Analytics API asks for.
  ANALYTICS_BETA: string
end

Budget.ANTHROPIC = "https://api.anthropic.com"
Budget.ANALYTICS_BETA = "analytics-usage-cost-2026-08-24"

local OPENROUTER <const> = "https://openrouter.ai/api/v1"
local VERSION <const> = "2023-06-01"
local DAY <const> = 86400
--- The most days one ask of Anthropic's cost spans, and the most pages read of one.
local SPAN <const> = 31
local PAGES <const> = 20

--- The value of `name` in `env`, where it is set and not blank.
local function set_in(env: function(string): string?, name: string): string?
  local v = env(name)
  if v == nil or v == "" then return nil end
  return v
end

--- The number at `name` of `object`: a JSON number or a numeric string; nil where it is neither.
local function number_at(object: {string: Json.Value}, name: string): number?
  local v = object[name]
  if v is number then return v end
  if v is string then return tonumber(v) end
  return nil
end

--- The words of a refusal's body (`error.message`, or `error` itself where it is a string), or its status.
local function refused(reply: Budget.Reply): string
  local object, _ = Json.decode_object(reply.body)
  if object ~= nil then
    local err = object["error"]
    if err is string then return "HTTP " .. tostring(reply.status) .. ": " .. err end
    local e = Json.object_of(err)
    local message = if e ~= nil then Json.string_of(e["message"]) else nil end
    if message ~= nil then return "HTTP " .. tostring(reply.status) .. ": " .. message end
  end
  return "HTTP " .. tostring(reply.status)
end

--- What a GET answered: its decoded body, or why there is none, and its status (0 where no reply came).
local record Got
  object?: {string: Json.Value}
  why: string
  status: integer
end

--- The decoded body of a GET of `url`, or why there is none: it failed, was refused or is not JSON.
local function got_object(get: Budget.Get, url: string, headers: {string: string}): Got
  local reply, why = get(url, headers)
  if reply == nil then return { why = why, status = 0 } end
  if reply.status ~= 200 then return { why = refused(reply), status = reply.status } end
  local object, bad = Json.decode_object(reply.body)
  if object == nil then
    return { why = "the reply is not JSON: " .. tostring(bad), status = reply.status }
  end
  return { object = object, why = "", status = reply.status }
end

--- OpenRouter's API root, from OPENROUTER_BASE_URL where set.
local function openrouter_root(env: function(string): string?): string
  local set = set_in(env, "OPENROUTER_BASE_URL")
  if set ~= nil then return (set:gsub("/+$", "")) end
  return OPENROUTER
end

local OPENROUTER_EXPOSES <const> = "GET /key: the key's spend in all, today, this week and this month, its limit " ..
  "and what is left; GET /credits: the account's credits bought and used (OpenRouter may ask a management key for it)"

--- What OpenRouter says of the key in `env` (OPENROUTER_API_KEY; OPENROUTER_BASE_URL moves the root): its spend,
--- limit and what is left, and the account's credits, each asked with `get`. A part it refused is in `note`.
function Budget.openrouter(env: function(string): string?, get: Budget.Get): Budget.Reading
  local out: Budget.Reading = { provider = "openrouter", connection = "none", exposes = OPENROUTER_EXPOSES, note = "" }
  local key = set_in(env, "OPENROUTER_API_KEY")
  if key == nil then
    out.note = "no OpenRouter key: /connect openrouter <key>"
    return out
  end
  out.connection = "key"
  local root = openrouter_root(env)
  local headers = { authorization = "Bearer " .. key }
  local notes: mut {string} = {}
  local kg = got_object(get, root .. "/key", headers)
  local k, k_why = kg.object, kg.why
  local kd = if k ~= nil then Json.object_of(k["data"]) else nil end
  if kd ~= nil then
    out.label = Json.string_of(kd["label"])
    out.free = kd["is_free_tier"] == true
    out.spent, out.daily, out.weekly, out.monthly = number_at(kd, "usage"), number_at(kd, "usage_daily"),
      number_at(kd, "usage_weekly"), number_at(kd, "usage_monthly")
    out.limit, out.left = number_at(kd, "limit"), number_at(kd, "limit_remaining")
  else
    notes[#notes + 1] = "/key: " .. (if k == nil then k_why else "the reply has no data" end)
  end
  local cg = got_object(get, root .. "/credits", headers)
  local c, c_why = cg.object, cg.why
  local cd = if c ~= nil then Json.object_of(c["data"]) else nil end
  if cd ~= nil then
    out.credits, out.used = number_at(cd, "total_credits"), number_at(cd, "total_usage")
    local bought, spent = out.credits, out.used
    if bought ~= nil and spent ~= nil then out.balance = bought - spent end
  else
    notes[#notes + 1] = "/credits: " .. (if c == nil then c_why else "the reply has no data" end)
  end
  out.note = table.concat(notes, "; ")
  return out
end

--- How `env` connects the agent to Anthropic: `admin key`, `api key`, `sign-in token`, `federation` or `none`.
function Budget.connection(env: function(string): string?): string
  if set_in(env, "ANTHROPIC_ADMIN_KEY") ~= nil then return "admin key" end
  local key = set_in(env, "ANTHROPIC_API_KEY")
  if key ~= nil then
    return if key:match("^sk%-ant%-admin") ~= nil then "admin key" else "api key" end
  end
  if set_in(env, "ANTHROPIC_AUTH_TOKEN") ~= nil then return "sign-in token" end
  if set_in(env, "ANTHROPIC_FEDERATION_RULE_ID") ~= nil then return "federation" end
  return "none"
end

--- The Admin API key in `env`: ANTHROPIC_ADMIN_KEY, or ANTHROPIC_API_KEY where it is one.
local function admin_key(env: function(string): string?): string?
  local admin = set_in(env, "ANTHROPIC_ADMIN_KEY")
  if admin ~= nil then return admin end
  local key = set_in(env, "ANTHROPIC_API_KEY")
  if key ~= nil and key:match("^sk%-ant%-admin") ~= nil then return key end
  return nil
end

--- Anthropic's Admin API root, from ANTHROPIC_ADMIN_BASE_URL where set.
local function anthropic_root(env: function(string): string?): string
  local set = set_in(env, "ANTHROPIC_ADMIN_BASE_URL")
  if set ~= nil then return (set:gsub("/+$", "")) end
  return Budget.ANTHROPIC
end

local function admin_headers(key: string): {string: string}
  return { ["x-api-key"] = key, ["anthropic-version"] = VERSION, ["anthropic-beta"] = Budget.ANALYTICS_BETA }
end

--- `seconds` (Unix) as RFC 3339, in UTC.
local function rfc3339(seconds: integer): string
  return Time.format_rfc3339(seconds * 1000000000)
end

--- The start of the UTC month `now` is in.
local function month_start(now: integer): integer
  local t = Time.civil(now * 1000000000)
  return now - ((t.day - 1) * DAY + t.hour * 3600 + t.minute * 60 + t.second)
end

--- `s` with each character a query string must not hold as itself escaped.
local function escaped(s: string): string
  return (s:gsub("[^%w%-%._~]", function(c: string): string
    return string.format("%%%02X", c:byte()!)
  end))
end

--- The cents at `name` of `row` (a decimal string or a number) as dollars.
local function dollars(row: {string: Json.Value}, name: string): number?
  local v = row[name]
  local o = Json.object_of(v)
  if o ~= nil and not Json.is_array(o) then
    -- Where an amount comes as {currency, value}, its value is the cents.
    v = if o["value"] ~= nil then o["value"] else o["amount"] end
  end
  local cents = if v is number then v elseif v is string then tonumber(v) else nil end
  if cents == nil then return nil end
  return cents / 100
end

local SKIPPED <const>: {string: boolean} = { amount = true, list_amount = true, currency = true, results = true }

--- The cost rows of one page `data` (each item a row, or a bucket of `results` rows).
local function rows_of(data: {Json.Value}): {Budget.Row}
  local rows: mut {Budget.Row} = {}
  local function add(item: {string: Json.Value}, bucket?: {string: Json.Value})
    local cost = dollars(item, "amount")
    if cost == nil then return end
    local group: mut {string: string} = {}
    for _, at in ipairs({ "starting_at", "ending_at" }) do
      local v = if bucket ~= nil then bucket[at] else nil end
      if v is string then group[at] = v end
    end
    for name, v in pairs(item) do
      if SKIPPED[name] == nil and v is string then group[name] = v end
    end
    local list = dollars(item, "list_amount")
    rows[#rows + 1] = { cost = cost, list = list, group = group }
  end
  for _, value in ipairs(data) do
    local item = Json.object_of(value)
    if item ~= nil then
      local results = Json.array_of(item["results"])
      if results ~= nil then
        for _, r in ipairs(results) do
          local row = Json.object_of(r)
          if row ~= nil then add(row, item) end
        end
      else
        add(item)
      end
    end
  end
  return rows
end

local ANTHROPIC_EXPOSES <const> = "with an Admin API key: the organization's cost in USD by model, workspace, key " ..
  "and more (up to a day behind); no API gives a prepaid balance; a plain API key or a sign-in token reads no " ..
  "cost, only the rate limits on each reply (Host.limits)"

--- What Anthropic says the organization spent over `ask` (this month by default), asked with `get` and the Admin
--- API key in `env`: the analytics API, a span of at most 31 days an ask and its pages followed, or the older cost
--- report where the analytics API answers 404. Without an Admin API key it reads nothing and `note` says how to.
function Budget.anthropic(env: function(string): string?, get: Budget.Get, ask?: Budget.Ask, now?: integer): Budget.Reading
  local connection = Budget.connection(env)
  local out: Budget.Reading = { provider = "anthropic", connection = connection, exposes = ANTHROPIC_EXPOSES, note = "" }
  local key = admin_key(env)
  if key == nil then
    out.note = "the organization's cost needs an Admin API key (sk-ant-admin..., from the Console): set " ..
      "ANTHROPIC_ADMIN_KEY (/connect anthropic-admin <key>); Host.limits() shows the rate limits the last reply told"
    return out
  end
  local a: Budget.Ask = ask or {}
  local at = now or Clock.now_ns() // 1000000000
  local before = a.before or at
  local since = a.since or month_start(at)
  out.since, out.before = since, before
  if since >= before then
    out.note = "the range is empty: since is not before before"
    return out
  end
  local root = anthropic_root(env)
  local headers = admin_headers(key)
  local rows: mut {Budget.Row} = {}
  local legacy = false
  local from = since
  while from < before do
    local to = math.min(before, from + SPAN * DAY)
    local base = "starting_at=" .. escaped(rfc3339(from)) .. "&ending_at=" .. escaped(rfc3339(to))
    for _, by in ipairs(a.by or {}) do
      base = base .. "&" .. escaped("group_by[]") .. "=" .. escaped(by)
    end
    local page: string? = nil
    for _ = 1, PAGES do
      local path = if legacy then "/v1/organizations/cost_report?" .. base .. "&bucket_width=1d"
        else "/v1/organizations/analytics/cost?" .. base ..
          (if a.bucket ~= nil then "&time_bucket_width=" .. escaped(a.bucket) else "" end) .. "&limit=1000" end
      if page ~= nil then path = path .. "&page=" .. escaped(page) end
      local answer = got_object(get, root .. path, headers)
      if answer.object == nil and not legacy and page == nil and answer.status == 404 then
        -- An organization the new API is not offered to still has the older report.
        legacy = true
        path = "/v1/organizations/cost_report?" .. base .. "&bucket_width=1d"
        answer = got_object(get, root .. path, headers)
      end
      local object = answer.object
      if object == nil then
        out.note = "anthropic: " .. answer.why
        out.rows = rows
        return out
      end
      for _, row in ipairs(rows_of(Json.array_of(object["data"]) or {})) do
        rows[#rows + 1] = row
      end
      local refreshed = Json.string_of(object["data_refreshed_at"])
      if refreshed ~= nil then out.refreshed = refreshed end
      local next_page = Json.string_of(object["next_page"])
      if object["has_more"] ~= true or next_page == nil then break end
      page = next_page
    end
    from = to
  end
  local sum = 0.0
  for _, r in ipairs(rows) do
    sum = sum + r.cost
  end
  out.cost, out.rows = sum, rows
  if legacy then out.note = "read from the older cost report: daily, to the last UTC midnight" end
  return out
end

--- [`Budget.openrouter`] or [`Budget.anthropic`], by `provider`: nil and why for another.
function Budget.read(provider: string, env: function(string): string?, get: Budget.Get, ask?: Budget.Ask,
                     now?: integer): Budget.Reading?, string
  if provider == "openrouter" then return Budget.openrouter(env, get), "" end
  if provider == "anthropic" then return Budget.anthropic(env, get, ask, now), "" end
  return nil, "the providers are anthropic and openrouter, not " .. Json.quote(String.as_utf8(provider))
end

--- A reading sent as JSON read back, as a snippet reads the agent's answer: nil and why where it is none.
function Budget.reading_of(value: Json.Value): Budget.Reading?, string
  local f = Json.object_of(value)
  if f == nil then return nil, "no reading" end
  local provider, connection = Json.string_of(f["provider"]), Json.string_of(f["connection"])
  if provider == nil or connection == nil then
    return nil, "no reading: it names no provider or connection"
  end
  local rows: mut {Budget.Row} = {}
  for _, item in ipairs(Json.array_of(f["rows"]) or {}) do
    local r = Json.object_of(item)
    local cost = if r ~= nil then Json.number_of(r["cost"]) else nil end
    if r ~= nil and cost ~= nil then
      local group: mut {string: string} = {}
      for name, v in pairs(Json.object_of(r["group"]) or {}) do
        if v is string then group[name] = v end
      end
      rows[#rows + 1] = { cost = cost, list = Json.number_of(r["list"]), group = group }
    end
  end
  local n = function(name: string): number? return Json.number_of(f[name]) end
  return {
    provider = provider, connection = connection, exposes = Json.string_of(f["exposes"]) or "",
    note = Json.string_of(f["note"]) or "", label = Json.string_of(f["label"]), free = Json.boolean_of(f["free"]),
    spent = n("spent"), daily = n("daily"), weekly = n("weekly"), monthly = n("monthly"), limit = n("limit"),
    left = n("left"), credits = n("credits"), used = n("used"), balance = n("balance"),
    since = Json.integer_of(f["since"]), before = Json.integer_of(f["before"]), cost = n("cost"),
    rows = if f["rows"] ~= nil then rows else nil end, refreshed = Json.string_of(f["refreshed"]),
  }, ""
end

--- The paths [`Budget.fetch`] reads, by provider: each a prefix.
local PATHS <const>: {string: {string}} = {
  anthropic = { "/v1/organizations/analytics/usage", "/v1/organizations/analytics/cost",
    "/v1/organizations/usage_report/", "/v1/organizations/cost_report", "/v1/organizations/rate_limits",
    "/v1/organizations/spend_limits" },
  openrouter = { "/key", "/credits", "/activity", "/generation" },
}

--- Whether [`Budget.fetch`] reads `path` of `provider`: one of its usage or cost paths, with any query; false and
--- why for another.
function Budget.allowed(provider: string, path: string): boolean, string
  local prefixes = PATHS[provider]
  if prefixes == nil then
    return false, "the providers are anthropic and openrouter, not " .. Json.quote(String.as_utf8(provider))
  end
  if path:sub(1, 1) ~= "/" or path:find("..", 1, true) ~= nil or path:find("[%s#]") ~= nil then
    return false, "a path begins with / and holds no .., space or #"
  end
  local bare = path:match("^[^?]*") or path
  for _, prefix in ipairs(prefixes) do
    if bare == prefix or bare:sub(1, #prefix) == prefix and (prefix:sub(-1) == "/" or
        bare:sub(#prefix + 1, #prefix + 1) == "/") then
      return true, ""
    end
  end
  return false, provider .. " reads " .. table.concat(prefixes, ", ") .. ", not " .. Json.quote(String.as_utf8(bare))
end

--- One GET of `path` (which [`Budget.allowed`] takes) of `provider`'s API, with the credential in `env`, by `get`:
--- the reply decoded, or nil and why.
function Budget.fetch(provider: string, path: string, env: function(string): string?, get: Budget.Get): Json.Value?, string
  local ok, why = Budget.allowed(provider, path)
  if not ok then return nil, why end
  local url: string
  local headers: {string: string}
  if provider == "openrouter" then
    local key = set_in(env, "OPENROUTER_API_KEY")
    if key == nil then return nil, "no OpenRouter key: /connect openrouter <key>" end
    url, headers = openrouter_root(env) .. path, { authorization = "Bearer " .. key }
  else
    local key = admin_key(env)
    if key == nil then
      return nil, "Anthropic's organization API needs an Admin API key: set ANTHROPIC_ADMIN_KEY with /connect anthropic-admin <key>"
    end
    url, headers = anthropic_root(env) .. path, admin_headers(key)
  end
  local reply, get_why = get(url, headers)
  if reply == nil then return nil, provider .. ": " .. get_why end
  if reply.status ~= 200 then return nil, provider .. ": " .. refused(reply) end
  local value, bad = Json.decode(reply.body, { null_value = Json.null })
  if value == nil then
    return nil, provider .. ": the reply is not JSON: " .. tostring(bad)
  end
  return value, ""
end

return Budget
