local Stat = require("lib.stat")

local function test_run_is_a_column()
  assert(#Stat.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Stat.rule2(3) == 9)
end
