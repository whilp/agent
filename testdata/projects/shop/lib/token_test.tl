local Token = require("lib.token")

local function test_run_is_a_column()
  assert(#Token.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Token.rule2(3) == 9)
end

local function test_rule3_multiplies()
  assert(Token.rule3(3) == 12)
end
