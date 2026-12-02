--- Steps a test's own fake main ([`cosmic.fake`]) is made of: each does
--- one thing a test checks from inside a child -- read a file, make
--- one, read a limit, test a descriptor -- and returns nil to go on, or
--- the status to end with. A step that fails says why on stderr, as
--- `fake: <what>: <why>`, and returns 1.
---
--- A probe -- a step that asks whether something can be done: connect,
--- bind, start a child under a policy -- reports what it met on stdout
--- instead, `connected` or the reason it was refused, and goes on:
--- being refused is what the test checks, not a failure of the fake.
--- A step that starts a child keeps its handle until the main ends;
--- [`Steps.finish`] ends a main that started any by [`sys.exit`], so
--- they run on.
---
---     local Steps = require("cosmic.fake.steps")
---     local function main(argv: {string}): integer
---       return Steps.cat(argv[2]) or Steps.print("read") or 0
---     end
---
--- @public

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local Net = require("cosmic.net")
local type Sandbox = require("cosmic.sandbox")
local String = require("cosmic.string")
local sys = require("cosmic.sys")

local record Steps
  --- A case of a fake main: handed the words past its name, it returns
  --- the status to end with.
  type Case = function({string}): integer
end

--- How many [`Steps.attempt`]s are running, in which a failure is not said.
local quiet = 0

--- Says `fake: <what>: <why>` on stderr, unless in [`Steps.attempt`];
  if not ok then error(stopped, 0) end
