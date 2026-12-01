--- `cosmic agent` as the build registers it: [`cmd.cosmic.agent`] with what only the build carries, the formatter
--- ([`build.fix`]), the worker that checks and runs snippets ([`build.agent_worker`]) and the terminal relay
--- ([`build.term_relay`]).

local Cli = require("cmd.cosmic.agent")
local TermRelay = require("build.term_relay")
local verb_spec = require("build.verb_spec")

--- The `cosmic agent` verb: `run` is what [`build/dispatch.tl`] calls.
local record verb
  --- The verb's registration: see build/verb_spec.tl.
  mut spec: verb_spec.Spec
  type Hold = Cli.Hold
  type Io = Cli.Io
  --- Runs `cosmic agent`, as [`Cli.run`] does, with the build's kit.
  run: function(argv: {string}, io?: Cli.Io): integer
end

--- A run call's code as `cosmic fix` lays out a Teal file, its strings of several lines written as long strings
--- ([`build.fix.long_strings`]); nil where the formatter refuses it. The session lays out
--- each snippet with it before keeping, showing and running it. The fix module is
--- required at the first call, so a turn with no run call never loads it.
local function laid_out(code: string): string?
  local laid = require("build.fix").format_snippet(code, "run.tl").text
  if laid == nil then return nil end
  return (laid:gsub("\n+$", ""))
end

local KIT <const>: Cli.Kit = {
  format = laid_out,
  -- Required here alone, since it brings the checker.
  worker = function(modules?: {string}): integer
    return require("build.agent_worker").main(modules)
  end,
  relay = TermRelay.run,
}

function verb.run(argv: {string}, io?: Cli.Io): integer
  return Cli.run(argv, KIT, io)
end

--- The `agent` verb as [`build/verb_list.tl`] lists it. It reads no
--- tree, so it is never stale-checked.
verb.spec = {
  name = "agent",
  guide = "more quick tools",
  tests = { "build.agent_test", "build.agent_held_test", "cmd.cosmic.agent.web.serve_test" },
  run = function(argv: {string}): integer return verb.run(argv) end,
  bare = true,
  takes = "ask, chat, resume, rpc, serve, sessions, show, prompt, policy or worker, and its options",
  exits = "`agent` prints the model's words or its events, and nothing after; it exits 0 when it did what was asked, 1 when an ask or resume turn failed or the sessions database could not be opened, 2 when it refuses its command line or cannot start a session.",
  passthrough = "its output is the model's words, so its exit status is the verdict (build/agent_test.tl)",
}

return verb
