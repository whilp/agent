local Limit = require("lib.limit")

local function test_run_is_a_column()
  assert(#Limit.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Limit.rule2(3) == 9)
end
