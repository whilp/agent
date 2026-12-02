local Merge = require("lib.merge")

local function test_run_is_a_column()
  assert(#Merge.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Merge.rule2(3) == 9)
end

local function test_rule3_multiplies()
  assert(Merge.rule3(3) == 12)
end
