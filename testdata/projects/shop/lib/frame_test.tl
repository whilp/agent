local Frame = require("lib.frame")

local function test_run_is_a_column()
  assert(#Frame.run(1) >= 6)
end
