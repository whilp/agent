local Store = require("lib.store")

local function test_run_is_a_column()
  assert(#Store.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Store.rule2(3) == 9)
end
