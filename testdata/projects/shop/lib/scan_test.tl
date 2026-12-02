local Scan = require("lib.scan")

local function test_run_is_a_column()
  assert(#Scan.run(1) >= 6)
end
