--- The route of the shop's back office: 1 small rules in whole numbers.
---
--- [`Route.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Money = require("money")
local Cache = require("lib.cache")

local record Route
end

local function bump(n: integer): integer
  return n + 4
end

--- The first rule of the route: `n` raised by 4, in a column of width 6.
function Route.run(n: integer): string
  local cents = Money.add(Money.of(n), Money.of(4)).cents
  local before = Cache.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(cents)), 6)
end

return Route
