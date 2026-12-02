local Route = require("lib.route")

local function test_run_is_a_column()
  assert(#Route.run(1) >= 6)
end
