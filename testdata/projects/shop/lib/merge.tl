--- The merge of the shop's back office: 3 small rules in whole numbers.
---
--- [`Merge.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Store = require("lib.store")

local record Merge
end

local MAX_BYTES <const> = 9216

local function bump(n: integer): integer
  return n + 9
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the merge: `n` raised by 9, in a column of width 6.
function Merge.run(n: integer): string
  if n > MAX_BYTES then return Text.pad_left(tostring(MAX_BYTES), 6) end
  local before = Store.run(n)
  if #before > 99 then return before end
  return column(bump(n))
end

-- TODO: a second rule for negative amounts.

--- The rule 2 of the merge: `n` times 3.
function Merge.rule2(n: integer): integer
  return n * 3
end

--- The rule 3 of the merge: `n` times 4.
function Merge.rule3(n: integer): integer
  return n * 4
end

return Merge
