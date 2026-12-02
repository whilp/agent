--- The parse of the shop's back office: 1 small rules in whole numbers.
---
--- [`Parse.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Money = require("money")

local record Parse
end

local MAX_BYTES <const> = 1024

local function bump(n: integer): integer
  return n + 1
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the parse: `n` raised by 1, in a column of width 6.
function Parse.run(n: integer): string
  if n > MAX_BYTES then return Text.pad_left(tostring(MAX_BYTES), 6) end
  local cents = Money.add(Money.of(n), Money.of(1)).cents
  return column(bump(cents))
end

return Parse
