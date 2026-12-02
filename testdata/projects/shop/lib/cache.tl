--- The cache of the shop's back office: 3 small rules in whole numbers.
---
--- [`Cache.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Queue = require("lib.queue")

local record Cache
end

local MAX_ROWS <const> = 30

local function bump(n: integer): integer
  return n + 3
end

--- `n` as a column of width 6.
local function column(n: integer): string
  return Text.pad_left(tostring(n), 6)
end

--- The first rule of the cache: `n` raised by 3, in a column of width 6.
function Cache.run(n: integer): string
  if n > MAX_ROWS then return Text.pad_left(tostring(MAX_ROWS), 6) end
  local before = Queue.run(n)
  if #before > 99 then return before end
  return column(bump(n))
end

-- TODO: a second rule for negative amounts.

--- The rule 2 of the cache: `n` times 3.
function Cache.rule2(n: integer): integer
  return n * 3
end

--- The rule 3 of the cache: `n` times 4.
function Cache.rule3(n: integer): integer
  return n * 4
end

return Cache
