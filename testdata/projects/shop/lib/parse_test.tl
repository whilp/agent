local Parse = require("lib.parse")

local function test_run_is_a_column()
  assert(#Parse.run(1) >= 6)
end
