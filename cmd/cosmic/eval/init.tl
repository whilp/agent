--- `cosmic eval`: runs fixed tasks through a tool's coding agent as `cosmic agent serve` runs a session, grades each
--- run, and keeps what it spent ([`cmd.cosmic.eval.runner`], [`cmd.cosmic.eval.store`]). `run --replay` answers
--- each turn from a recorded transcript with a stand-in model API ([`cmd.cosmic.eval.standin`]), so the harness is
--- checked at no cost. Its spec (build/verb_spec.tl) is `bare`: the lines and the report are its output.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Env = require("cosmic.env")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local Runner = require("cmd.cosmic.eval.runner")
local StandIn = require("cmd.cosmic.eval.standin")
local Store = require("cmd.cosmic.eval.store")
local Task = require("cmd.cosmic.eval.task")
local Time = require("cosmic.time")
local Verb = require("cmd.cosmic.help.eval")
local bare = require("build.bare")
local plural = require("build.plural")
local verb_spec = require("build.verb_spec")

local record verb
  mut spec: verb_spec.Spec
  --- Where `run` writes: what a test stands in for.
  record Io
    out: function(text: string): boolean, string
    err: function(line: string)
  end
end

local standard: verb.Io = { out = bare.out, err = bare.err }

--- Writes `text` to standard output; a lost line is no reason to stop a round.
local function say(io: verb.Io, text: string)
  local _, _ = io.out(text)
end

--- The default directory of the runs.
local function default_out(): string
  local home = Env.get("HOME") or Fs.temp_dir()
  return home .. "/.cache/cosmic/eval"
end

--- The words of `text`, split at white space.
local function split(text?: string, at?: string): mut {string}
  local out: mut {string} = {}
  for word in (text or ""):gmatch(at or "%S+") do
    out[#out + 1] = word
  end
  return out
end

--- A number of dollars as "$0.0123".
local function dollars(n: number): string
  return ("$%.4f"):format(n)
end

--- Starts the stand-in API over `replay`: its URL and what stops it, or nil and why.
local function stand_in(replay: string, dir: string): string?, function()?, string
  local program, why = Proc.executable()
  if program == nil then return nil, nil, tostring(why) end
  local port_file = dir .. "/stand-in.port"
  local started, start_why = Child.start({ program, "eval", "stand-in", "--replay", replay, "--port-file", port_file },
    { stdout = "capture", stderr = "capture", timeout_ns = Child.FOREVER })
  if started == nil then return nil, nil, tostring(start_why) end
  local deadline = Clock.monotonic_ns() + Clock.seconds(30)
  while Clock.monotonic_ns() < deadline do
    local port, _ = Fs.read(port_file)
    if port ~= nil and port:match("^%d+$") ~= nil then
      return "http://127.0.0.1:" .. port, function() local _, _ = started:close() end, ""
    end
    local _, _ = Clock.sleep(Clock.ms(20))
  end
  local _, _ = started:close()
  return nil, nil, "the stand-in API did not serve in time"
end

local function run(got: Flags.Parsed, io: verb.Io, complain: function(line: string)): integer
  local tasks_dir = assert(got.values["--tasks"])
  local names: {string}? = nil
  local only = got.values["--task"]
  if only ~= nil then names = split(only, "[^,%s]+") end
  local tasks, why = Task.list(tasks_dir, names)
  if tasks == nil then
    complain(why)
    return bare.refused
  end
  if #tasks == 0 then
    complain("no task in " .. tasks_dir)
    return bare.refused
  end
  local tool = got.values["--tool"]
  if tool == nil then
    local self, self_why = Proc.executable()
    if self == nil then
      complain("this program: " .. tostring(self_why))
      return bare.refused
    end
    tool = self
  end
  tool = Fs.absolute(tool) or tool
  local replay = got.set["--replay"] == true
  local mode = if replay then "replay" else "live" end
  local name = got.values["--name"] or tool:match("([^/]+)$") or tool
  local out = Fs.absolute(got.values["--out"] or default_out()) or (got.values["--out"] or default_out())
  assert(Fs.mkdirs(out))
  local round = got.values["--round"] or (Time.format_date(Clock.now_ns()) .. "-" .. mode)
  local db, db_why = Store.open(out .. "/runs.db")
  if db == nil then
    complain("runs.db: " .. db_why)
    return bare.undone
  end
  local serve = split(got.values["--serve"])
  local model = got.values["--model"]
  if model ~= nil then
    serve[#serve + 1] = "--model"
    serve[#serve + 1] = model
  end
  local reps = got.integers["--reps"] or 1
  local env = Env.all()
  local failed = 0
  local total_cost = 0.0
  for _, task in ipairs(tasks) do
    for rep = 1, reps do
      if got.set["--again"] ~= true and Store.has(db, round, name, task.name, rep) then continue end
      do
        local dir = out .. "/" .. round .. "/" .. name .. "/" .. task.name .. "-" .. tostring(rep)
        if Fs.stat(dir) ~= nil then assert(Fs.remove_tree(dir)) end
        assert(Fs.mkdirs(dir))
        local base_url: string? = nil
        local stop: function() = function() end
        if replay then
          local recorded = task.replay
          if recorded == nil then
            complain(task.name .. ": no replay.jsonl to replay")
            failed = failed + 1
            continue
          end
          local url, stopper, stand_why = stand_in(recorded, dir)
          if url == nil or stopper == nil then
            complain(task.name .. ": " .. stand_why)
            failed = failed + 1
            continue
          end
          base_url, stop = url, stopper
        end
        local result = Runner.run({ task = task, rep = rep, tool = tool, serve = serve, dir = dir,
          timeout = got.integers["--timeout"] or 600, env = env, base_url = base_url })
        stop()
        local kept = Store.put(db, { round = round, tool = name, task = task.name, rep = rep, mode = mode,
          model = model or "", result = result }, Clock.now_ns() // 1000000)
        if kept ~= "" then complain("runs.db: " .. kept) end
        local t = result.tally
        total_cost = total_cost + t.cost
        if not result.pass then failed = failed + 1 end
        local line = ("%s %s #%d: %s, %s, %s, %s, %s (%d refused), %.1f s%s"):format(
          if result.pass then "pass" else "FAIL" end, task.name, rep, name, plural.count(t.requests, "request"),
          dollars(t.cost), plural.count(t.tools, "tool call"), plural.count(t.errors, "error"), t.refused,
          result.seconds, if result.pass then "" else ": " .. result.why end)
        say(io, line .. "\n")
      end
    end
  end
  local _, _ = db:close()
  say(io, ("round %s: %d failed, %s; %s\n"):format(round, failed, dollars(total_cost), out .. "/runs.db"))
  return if failed > 0 then bare.failed else bare.ok end
end

local function report(got: Flags.Parsed, io: verb.Io, complain: function(line: string)): integer
  local out = got.values["--out"] or default_out()
  if Fs.stat(out .. "/runs.db") == nil then
    complain("no runs.db in " .. out)
    return bare.undone
  end
  local db, why = Store.open(out .. "/runs.db")
  if db == nil then
    complain(why)
    return bare.undone
  end
  local round = got.values["--round"]
  local lines, report_why = Store.report(db, round)
  if lines == nil then
    complain(report_why)
    return bare.undone
  end
  local at = ""
  for _, l in ipairs(lines) do
    local heading = l.round .. " " .. l.tool .. " (" .. l.mode .. ")"
    if heading ~= at then
      say(io, heading .. ":\n")
      at = heading
    end
    say(io, ("  %s: %d/%d passed, %s, %.1f requests, %.1f refused, %.1f errors, %.0f s\n"):format(l.task, l.passed,
      l.runs, dollars(l.cost), l.requests, l.refused, l.errors, l.seconds))
  end
  local codes = Store.codes(db, round)
  local names: mut {string} = {}
  for code in pairs(codes) do
    names[#names + 1] = code
  end
  table.sort(names, function(a: string, b: string): boolean
    if codes[a] ~= codes[b] then return (codes[a] or 0) > (codes[b] or 0) end
    return a < b
  end)
  if #names > 0 then
    say(io, "refusal codes:\n")
    for _, code in ipairs(names) do
      say(io, ("  %s: %d\n"):format(code, codes[code] or 0))
    end
  end
  local _, _ = db:close()
  return bare.ok
end

--- Runs `cosmic eval`, argv[1] "eval".
function verb.run(argv: {string}, given?: verb.Io): integer
  local io = given or standard
  local complain = bare.complainer("eval", io.err)
  local sub = argv[2]
  local subcommands = Verb.subcommands or {}
  local described = if sub ~= nil then subcommands[sub] else nil end
  if sub == nil or described == nil then
    complain((if sub == nil then "give a subcommand" else "no such subcommand: " .. sub end) .. "; usage: cosmic eval " ..
        (Verb.usage or ""))
    return bare.refused
  end
  local got, why = Flags.parse(argv, 3, described.spec or {})
  if got == nil then
    complain(sub .. ": " .. why)
    return bare.refused
  end
  if #got.words > 0 then
    complain(sub .. ": takes no words")
    return bare.refused
  end
  if sub == "run" then return run(got, io, complain) end
  if sub == "report" then return report(got, io, complain) end
  local ok, serve_why = StandIn.main(assert(got.values["--replay"]), assert(got.values["--port-file"]))
  if not ok then
    complain("stand-in: " .. tostring(serve_why))
    return bare.undone
  end
  return bare.ok
end

--- The `eval` verb as [`cmd/cosmic/verb_list.tl`] lists it.
verb.spec = {
  name = "eval",
  guide = "none: it runs the agent on tasks, which the quickstart does not cover",
  tests = { "cmd.cosmic.eval.eval_test", "cmd.cosmic.eval.eval_tool_test" },
  run = function(argv: {string}): integer return verb.run(argv) end,
  bare = true,
  takes = "a subcommand and its options",
  exits = "`eval` prints a line per run and the report; it exits 0 when every run passed, 1 when one did not, 2 when it refuses its command line, 5 when it cannot keep its runs.",
  passthrough = "it runs a model, which the verb cases do not; cmd/cosmic/eval/eval_tool_test.tl runs it against the stand-in API",
}

return verb
