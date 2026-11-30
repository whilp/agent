--- Big numbers in short form for people to read: 16934 is 17k, 1234567 is 1.2M. Under 1000 the
--- number is exact. The exact number belongs in a `title` (a span's).

local record human
end

--- One decimal under 10 of a unit (1.2k), whole units above (17k); halfway ties round to even.
local function scaled(n: integer, unit: integer, suffix: string): string
  local quotient = (n * 10) // unit
  local remainder = (n * 10) % unit
  local tenths = quotient + (if remainder > unit // 2 or (remainder == unit // 2 and quotient % 2 == 1) then 1 else 0 end)
  if tenths < 100 then
    local whole = tostring(tenths // 10)
    return (if tenths % 10 == 0 then whole else whole .. "." .. tostring(tenths % 10) end) .. suffix
  end
  return tostring((n + unit // 2) // unit) .. suffix
end

--- `n` in short form: 999, 1.2k, 17k, 999k is the last k; then 1M, 1.2M, 17M, then B.
function human.number(n: integer): string
  if n < 0 then return "-" .. human.number(-n) end
  if n < 1000 then return tostring(n) end
  local k = scaled(n, 1000, "k")
  if k ~= "1000k" then
    if n < 1000000 then return k end
  end
  local m = scaled(n, 1000000, "M")
  if m ~= "1000M" and n < 1000000000 then return m end
  return scaled(n, 1000000000, "B")
end

--- `n` with its noun, short: "17k tokens", "1 token".
function human.count(n: integer, singular: string, several?: string): string
  return human.number(n) .. " " .. human.noun(n, singular, several)
end

--- A count of tokens, short: "850 tok", "3.7 ktok", "1.2 Mtok".
function human.tokens(n: integer): string
  local short = human.number(n)
  local digits, unit = short:match("^(%-?[%d.]+)(%a?)$")
  if digits == nil then return short .. " tok" end
  return digits .. " " .. (unit or "") .. "tok"
end

--- The exact `n` with thousands separators: 16,934.
function human.exact(n: integer): string
  local text = tostring(math.abs(n))
  local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  if out:sub(1, 1) == "," then out = out:sub(2) end
  return (if n < 0 then "-" else "" end) .. out
end

--- `singular`, or its plural (an `s` added, or `several`), as `count` asks: for a line that writes the number itself.
function human.noun(count: integer, singular: string, several?: string): string
  return if count == 1 then singular else several or singular .. "s" end
end

return human
