local Plan = require("lib.plan")

local function test_run_is_a_column()
  assert(#Plan.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Plan.rule2(3) == 9)
end

local function test_rule3_multiplies()
  assert(Plan.rule3(3) == 12)
end
