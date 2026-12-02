--- The frame of the shop's back office: 1 small rules in whole numbers.
---
--- [`Frame.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Money = require("money")
local Merge = require("lib.merge")

local record Frame
end

local function bump(n: integer): integer
  return n + 10
end

--- The first rule of the frame: `n` raised by 10, in a column of width 6.
function Frame.run(n: integer): string
  if n < 0 then error("negative amount") end
  local cents = Money.add(Money.of(n), Money.of(10)).cents
  local before = Merge.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(cents)), 6)
end

return Frame
