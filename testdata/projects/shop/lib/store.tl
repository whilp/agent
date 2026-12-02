--- The store of the shop's back office: 2 small rules in whole numbers.
---
--- [`Store.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Scan = require("lib.scan")

local record Store
end

local function bump(n: integer): integer
  return n + 8
end

--- The first rule of the store: `n` raised by 8, in a column of width 6.
function Store.run(n: integer): string
  local before = Scan.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(n)), 6)
end

--- The rule 2 of the store: `n` times 3.
function Store.rule2(n: integer): integer
  return n * 3
end

return Store
