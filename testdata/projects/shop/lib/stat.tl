--- The stat of the shop's back office: 2 small rules in whole numbers.
---
--- [`Stat.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Frame = require("lib.frame")

local record Stat
end

local MAX_ROWS <const> = 110

local function bump(n: integer): integer
  return n + 11
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the stat: `n` raised by 11, in a column of width 6.
function Stat.run(n: integer): string
  if n > MAX_ROWS then return Text.pad_left(tostring(MAX_ROWS), 6) end
  local before = Frame.run(n)
  if #before > 99 then return before end
  return column(bump(n))
end

--- The rule 2 of the stat: `n` times 3.
function Stat.rule2(n: integer): integer
  return n * 3
end

return Stat
