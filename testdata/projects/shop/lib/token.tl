--- The token of the shop's back office: 3 small rules in whole numbers.
---
--- [`Token.run`] applies the first rule; the others are named in this file.

local Text = require("text")
local Limit = require("lib.limit")

local record Token
end

local function bump(n: integer): integer
  return n + 6
end

--- The first rule of the token: `n` raised by 6, in a column of width 6.
function Token.run(n: integer): string
  if n < 0 then error("negative amount") end
  local before = Limit.run(n)
  if #before > 99 then return before end
  return Text.pad_left(tostring(bump(n)), 6)
end

-- TODO: a second rule for negative amounts.

--- The rule 2 of the token: `n` times 3.
function Token.rule2(n: integer): integer
  return n * 3
end

--- The rule 3 of the token: `n` times 4.
function Token.rule3(n: integer): integer
  return n * 4
end

return Token
