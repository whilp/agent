--- The plan of the shop's back office: 3 small rules in whole numbers.
---
--- [`Plan.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Stat = require("lib.stat")

local record Plan
end

local function bump(n: integer): integer
  return n + 12
end

--- The first rule of the plan: `n` raised by 12, in a column of width 6.
function Plan.run(n: integer): string
  local before = Stat.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(n)), 6)
end

-- TODO: a second rule for negative amounts.

--- The rule 2 of the plan: `n` times 3.
function Plan.rule2(n: integer): integer
  return n * 3
end

--- The rule 3 of the plan: `n` times 4.
function Plan.rule3(n: integer): integer
  return n * 4
end

return Plan
