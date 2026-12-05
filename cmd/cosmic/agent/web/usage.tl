--- @public
--- What the agent page makes of OpenRouter's budget, as [`Budget.openrouter`] reads it: the composer bar's short
--- form and its percent, and the session length to aim for. Every part is pure.

local Budget = require("cosmic.agent.budget")

local record Usage
  --- The short form: "$4.20 left", "$12.30 spent", "" where nothing is known.
  short: function(info: Budget.Reading): string
  --- The session length to aim for, from the CONTEXT_TARGET setting `text` ("250000", "250k", "1m"): the default
  --- 250000 where it is unset or not a positive number.
  target: function(text?: string): integer
  --- How much of the budget is spent, in whole percent: the key's spend of its limit where it has one, else the
  --- account's credits used. Nil where neither is known.
  percent: function(info: Budget.Reading): integer?
end

--- A sum of dollars: cents, and a tenth of a cent where it is under a dollar tenth.
local function money(n: number): string
  if n ~= 0 and math.abs(n) < 0.1 then return string.format("$%.4f", n) end
  return string.format("$%.2f", n)
end

function Usage.short(info: Budget.Reading): string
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

function Usage.percent(info: Budget.Reading): integer?
  local spent, limit, used, credits = info.spent, info.limit, info.used, info.credits
  if spent ~= nil and limit ~= nil and limit > 0 then
    return math.floor(spent * 100 / limit + 0.5)
  end
  if used ~= nil and credits ~= nil and credits > 0 then
    return math.floor(used * 100 / credits + 0.5)
  end
  return nil
end

return Usage
