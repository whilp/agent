--- The policy a snippet and its programs are held to: what it grants, a command run under it in a sandbox of its
--- own, the commands' kept home, PATH's programs and a worktree's repository. On Linux the policy nests a sandbox, so
--- the module needs a host that lets one nest.

local Child = require("cosmic.child")
local agent_fixture = require("build.agent_fixture")
local Fs = require("cosmic.fs")
local Policy = require("cosmic.agent.policy")
local Sandbox = require("cosmic.sandbox")
local sys = require("cosmic.sys")
local Test = require("cosmic.test")

--- Whether `p` lets the agent's tools do each of `letters` at `path`, as
--- [`Sandbox.permits`] returns: r reads, w writes, c creates.
local function allows(p: Sandbox.Policy, path: string, letters: string): boolean, string
  local actions: {string: string} = { r = "read", w = "write", c = "create", x = "run" }
  for letter in letters:gmatch(".") do
    local real, why = Sandbox.permits(p, path, assert(actions[letter]))
    if real == nil then return false, tostring(why) end
  end
  return true, ""
end

-- The whole system: a sandbox nested in the worker builds its root of
-- what the worker holds, and a program's libraries must be there to run,
-- which a test's own grant of a program (read alone) does not give. This
-- is the agent's one module that keys the system; the others name their
-- programs.
Test.policy{ profiles = { "system" }, env = { "PATH", "TMPDIR" }, grants = { { calls = "nest" } }, requires = { "nest" } }

local slurp = agent_fixture.slurp
local scratch = agent_fixture.scratch

--- What a command printed under `policy` in `cwd` (stdout and stderr together, a last newline dropped), and whether
--- it failed: run under `policy` itself, as a sandbox holds a command.
local record Ran
  text: string
  is_error: boolean
end
local function bash(command: string, cwd: string, policy: Sandbox.Policy): Ran
local function test_the_sandbox_holds_the_tools()
local function test_a_worktree_reaches_its_repository()
  assert(Fs.write(common .. "/HEAD", "ref: refs/heads/main\n"))
  local function worktree(name: string, dotgit_text?: string): string
  end
  local function grants_none(at: string, why: string)
local function test_the_agents_own_program_is_read_and_run()
local function test_a_checkouts_launcher_is_held()
local function test_an_absent_dot_git_is_held_empty()
