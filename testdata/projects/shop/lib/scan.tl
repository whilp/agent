--- The scan of the shop's back office: 1 small rules in whole numbers.
---
--- [`Scan.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Money = require("money")
local Token = require("lib.token")

local record Scan
end

local MAX_ROWS <const> = 70

local function bump(n: integer): integer
  return n + 7
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the scan: `n` raised by 7, in a column of width 6.
function Scan.run(n: integer): string
  if n > MAX_ROWS then return Text.pad_left(tostring(MAX_ROWS), 6) end
  local cents = Money.add(Money.of(n), Money.of(7)).cents
  local before = Token.run(n)
  if #before > 99 then return before end
  return column(bump(cents))
end

return Scan
