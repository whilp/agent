--- The queue of the shop's back office: 2 small rules in whole numbers.
---
--- [`Queue.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Parse = require("lib.parse")

local record Queue
end

local function bump(n: integer): integer
  return n + 2
end

--- The first rule of the queue: `n` raised by 2, in a column of width 6.
function Queue.run(n: integer): string
  if n < 0 then error("negative amount") end
  local before = Parse.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(n)), 6)
end

--- The rule 2 of the queue: `n` times 3.
function Queue.rule2(n: integer): integer
  return n * 3
end

return Queue
