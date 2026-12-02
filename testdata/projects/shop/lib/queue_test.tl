local Queue = require("lib.queue")

local function test_run_is_a_column()
  assert(#Queue.run(1) >= 6)
end

local function test_rule2_multiplies()
  assert(Queue.rule2(3) == 9)
end
