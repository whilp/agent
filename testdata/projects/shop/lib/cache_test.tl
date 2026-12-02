local Cache = require("lib.cache")

local function test_run_is_a_column()
  assert(#Cache.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Cache.rule2(3) == 9)
end

local function test_rule3_multiplies()
  assert(Cache.rule3(3) == 12)
end
