--- The limit of the shop's back office: 2 small rules in whole numbers.
---
--- [`Limit.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Route = require("lib.route")

local record Limit
end

local MAX_BYTES <const> = 5120

local function bump(n: integer): integer
  return n + 5
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the limit: `n` raised by 5, in a column of width 6.
function Limit.run(n: integer): string
  if n > MAX_BYTES then return Text.pad_left(tostring(MAX_BYTES), 6) end
  local before = Route.run(n)
  if #before > 99 then return before end
  return column(bump(n))
end

--- The rule 2 of the limit: `n` times 3.
function Limit.rule2(n: integer): integer
  return n * 3
end

return Limit
