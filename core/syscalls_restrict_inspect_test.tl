--- A restriction inspects the process's /proc before it holds anything,
--- on every Linux host: where the kernel gives /proc/thread-self/children
--- (CONFIG_PROC_CHILDREN) it goes on to count the descriptors, and where
--- it does not, it refuses and names the file. The modules that need the
--- whole inspection require that file, so a host without it skips them;
--- this one runs there too, so the inspection is entered on every Linux host.

local Test = require("cosmic.test")
local type raw_process = require("cosmic.internal.process")

Test.policy{ profiles = { "proc" }, requires = { "os:linux" } }

local function test_a_restriction_inspects_the_process_or_names_what_it_cannot_read()
  local process = require("cosmic.internal.process")
  local restriction: raw_process.Restriction = { promises = {}, grants = {}, rlimits = {} }
  -- An end not named in fds, so the restriction is refused either way and this process stays as it was.
  local held = assert(process.pipe())
  local restricted, why = process.restrict_self(restriction, {})
  assert(not restricted, "a restriction with a descriptor open that fds does not name is refused")
  local reason = tostring(why)
  assert(reason:find("cannot be inspected", 1, true) ~= nil or reason:find("descriptor", 1, true) ~= nil, reason)
  local sys = require("cosmic.sys")
  assert(sys.close(held.reader) and sys.close(held.writer))
end
