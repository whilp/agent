--- [`cosmic.fake.steps`], the steps a fake main is made of: what
--- each says, and the status it ends with, run in a fake of
--- build/fake_steps_fake.tl.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local sys = require("cosmic.sys")
local Test = require("cosmic.test")
local Fake = require("cosmic.fake")
-- Required, so the fake's main is of this test's closure.
local _fake = require("build.fake_steps_fake")

--- Runs the fake on `args` with only `env`, its output captured.
local function run(program: string, args: {string}, env?: {string:string}): Child.Result
  return (assert(Child.run({ program, table.unpack(args) }, { env = env or {}, stdout = "capture",
    stderr = "capture", timeout_ns = Clock.seconds(30) })))
end

local function built(tmp: string): string
  return (assert(Fake.build(tmp .. "/fake", "build.fake_steps_fake")))
end

--- A case it has no name for fails, saying which.
local function test_a_case_of_no_name_fails(tmp: string)
  local ran = run(built(tmp), { "no-such-case" })
  assert(ran.code == 1 and assert(ran.stderr):find("no case no-such-case", 1, true) ~= nil, ran.stderr)
end

--- `signal` to itself ends it by that signal; to another pid it goes on;
--- 0 and -1, which name no one process, it refuses.
local function test_signal_ends_itself_and_refuses_no_one(tmp: string)
  local program = built(tmp)
  local own = run(program, { "signal", "TERM" })
  assert(own.signal == sys.SIGTERM, tostring(own.code))
  for _, pid in ipairs({ "0", "-1" }) do
    local refused = run(program, { "signal", "TERM", pid })
    assert(refused.code == 1 and assert(refused.stderr):find("refusing pid " .. pid, 1, true) ~= nil, refused.stderr)
  end
  local sleeper = assert(Child.start({ program, "sleep-forever" }, { timeout_ns = Child.FOREVER }))
local function test_run_ends_as_a_shell_says(tmp: string)
local function test_env_of_tells_empty_from_unset(tmp: string)
local function test_write_fd_writes_where_it_is_told(tmp: string)
local function test_status_field_fails_on_a_missing_field(tmp: string)
local function test_connect_says_why(tmp: string)
local function test_find_writable_lists_only_files(tmp: string)
local function test_attempt_says_nothing_of_what_it_takes_up(tmp: string)
local function test_a_step_refuses_what_is_no_number_or_program(tmp: string)
