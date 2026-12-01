--- Runs one task of `cosmic eval` as `cosmic agent serve` would run it, and grades it. The tool under test says how
--- its serve starts sessions (`agent serve --lines`, with the round's serve words): the run starts the meta session
--- from its line, then the task's session as serve starts a sibling of it ([`Lines.start`]: the task's config over
--- the child line, and `--root` the meta session), or with the task's `role` "meta", the meta session itself. It
--- drives that `agent rpc` process with the commands the page sends (`prompt`, then `follow_up` once the turn ended),
--- keeps every event it prints as the run's transcript, and reads what the run spent from those events. Then it runs
--- the task's check in the run's tree against the truth from an untouched copy.
---
--- Each run is a directory of its own: `tree/` (the copy the session works in), `truth/`, `home/` (the session's
--- HOME, so its sessions.db and settings are the run's alone) and `transcript.jsonl`.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Config = require("cosmic.agent.config")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Lines = require("cmd.cosmic.agent.lines")
local Protocol = require("cosmic.agent.protocol")
local Stream = require("cosmic.stream")
local type Task = require("cmd.cosmic.eval.task")

local record Runner
  --- What one run asks for.
  record Ask
    task: Task
    rep: integer
    --- The tool under test.
    tool: string
    --- serve's words for the round (`--model m`, `--commands`): the task's follow.
    serve: {string}
    --- The run's directory, made empty by the caller.
    dir: string
    --- Each turn's deadline, in seconds.
    timeout: integer
    --- The environment the session starts with, before the run's HOME.
    env: {string: string}
    --- The stand-in API's URL, for a replay run; nil for the real one.
    base_url?: string
    --- The round's `--fixture`, for a task whose `tree` is "round".
    fixture?: string
  end

  --- What a run's events tell of it.
  record Tally
    mut requests: integer
    mut input: integer
    mut output: integer
    mut cache_read: integer
    mut cache_write: integer
    mut cost: number
    --- Tool calls, those that ended in an error, and of those the snippets the checker refused.
    mut tools: integer
    mut errors: integer
    mut refused: integer
    --- The refusals' checker codes, each counted once per refused snippet.
    codes: mut {string: integer}
    --- The sessions a snippet asked to start (Host.session_start), which an eval does not run.
    mut spawns: integer
    --- Turns that ended, and those that ended badly with why.
    mut turns: integer
    failed: mut {string}
  end

  --- A graded run.
  record Result
    pass: boolean
    --- Why it did not pass ("" where it did).
    why: string
    seconds: number
    tally: Tally
    session: integer
    transcript: string
  end

  --- What a tool result says first when the checker refused the snippet.
  REFUSED: string
end

Runner.REFUSED = "The checker refused the snippet"

--- An empty tally.
function Runner.tally(): Runner.Tally
  return { requests = 0, input = 0, output = 0, cache_read = 0, cache_write = 0, cost = 0.0, tools = 0, errors = 0,
    refused = 0, codes = {}, spawns = 0, turns = 0, failed = {} }
end

--- The text of a tool result block.
local function result_text(block: {string: Json.Value}): string
  local content = block["content"]
  if content is string then return content end
  local parts: mut {string} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local piece = Json.object_of(one)
    local text = if piece ~= nil then Json.string_of(piece["text"]) else nil end
    if text ~= nil then parts[#parts + 1] = text end
  end
  return table.concat(parts, "\n")
end

--- Adds the event `line` to `t`.
function Runner.add(t: Runner.Tally, line: string)
  local e, _ = Json.decode_object(line)
  if e == nil then return end
  local kind = e["type"]
  if kind == "request" then
    local q = Json.object_of(e["request"]) or {}
    if q["warm"] ~= true then t.requests = t.requests + 1 end
    t.input = t.input + (Json.integer_of(q["input_tokens"]) or 0)
    t.output = t.output + (Json.integer_of(q["output_tokens"]) or 0)
    t.cache_read = t.cache_read + (Json.integer_of(q["cache_read"]) or 0)
    t.cache_write = t.cache_write + (Json.integer_of(q["cache_write_5m"]) or 0) + (Json.integer_of(q["cache_write_1h"]) or 0)
    t.cost = t.cost + (Json.number_of(q["cost"]) or 0.0)
  elseif kind == "tool" then
    t.tools = t.tools + 1
  elseif kind == "message" then
    local m = Json.object_of(e["message"]) or {}
    if m["role"] ~= "user" then return end
    for _, one in ipairs(Json.array_of(m["content"]) or {}) do
      local block = Json.object_of(one)
      if block ~= nil and block["type"] == "tool_result" and block["is_error"] == true then
        t.errors = t.errors + 1
        local text = result_text(block)
        if text:sub(1, #Runner.REFUSED) == Runner.REFUSED then
          t.refused = t.refused + 1
          local seen: mut {string: boolean} = {}
          for code in text:gmatch("\n[%w_./%-]+:%d+:[%d:]* .- %(([%l_]+)%):") do
            if seen[code] == nil then
              seen[code] = true
              t.codes[code] = (t.codes[code] or 0) + 1
            end
          end
        end
      end
    end
  elseif kind == "spawn" then
    t.spawns = t.spawns + 1
  elseif kind == "end" then
    t.turns = t.turns + 1
    if e["ok"] ~= true then
      local why = Json.string_of(e["error"]) or "the turn failed"
      t.failed[#t.failed + 1] = why
    end
  end
end

--- Text trimmed of white space at its ends.
local function trimmed(text: string): string
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Runs the `sh -c` command `command` in `cwd`: its exit code and its output.
--- The shell of the commands: bash where it is there, as the tasks were written for it.
local function shell_path(): string
  return if Fs.stat("/bin/bash") ~= nil then "/bin/bash" else "/bin/sh" end
end

local function shell(command: string, cwd: string, env: {string: string}, seconds: integer): integer, string, string
  local got, why = Child.run({ shell_path(), "-c", command }, { cwd = cwd, env = env, stdout = "capture",
    stderr = "capture", timeout_ns = Clock.seconds(seconds) })
  if got == nil then return 127, "", tostring(why) end
  return got.code or 128, got.stdout or "", got.stderr or ""
end

--- A copy of the task's fixture at `to` (an empty directory where it has none), with its setup run in it. "" or why.
local function lay(a: Runner.Ask, to: string, env: {string: string}): string
  local fixture = a.task.fixture
  if a.task.round_tree then
    fixture = a.fixture
    if fixture == nil then return "the task starts from the round's tree: give --fixture" end
  end
  if fixture ~= nil then
    local ok, why = Fs.copy_tree(fixture, to)
    if not ok then return "copying the fixture: " .. tostring(why) end
  else
    assert(Fs.mkdirs(to))
  end
  local setup = a.task.setup
  if setup ~= nil then
    local code, _, err = shell(setup, to, env, 120)
    if code ~= 0 then return "setup exited " .. tostring(code) .. ": " .. err end
  end
  return ""
end

--- The words of the JSON list `value`, or nil.
local function words_of(value?: Json.Value): {string}?
  local list = Json.array_of(value)
  if list == nil then return nil end
  local out: mut {string} = {}
  for _, w in ipairs(list) do
    local s = Json.string_of(w)
    if s == nil then return nil end
    out[#out + 1] = s
  end
  return out
end

--- Runs `argv` in `cwd` as an rpc session, sending `prompts` one turn at a time, and writes each event line to
--- `keep`: the session's id, or 0 and why where it did not start or a turn did not end in time.
local function drive(argv: {string}, cwd: string, env: {string: string}, prompts: {string}, timeout: integer,
                     keep: function(line: string)): integer, string
  local started, why = Child.start(argv, { cwd = cwd, env = env, stdin = "stream", stdout = "stream",
    stderr = "capture", timeout_ns = Clock.seconds(timeout * math.max(1, #prompts) + 60) })
  if started == nil then return 0, "the session did not start: " .. tostring(why) end
  local stdin = assert(started.stdin_stream)
  local session = 0
  local next_prompt = 1
  local function send_next()
    local text = prompts[next_prompt]
    next_prompt = next_prompt + 1
    if text == nil then
      local _, _ = stdin:close()
      return
    end
    local command: Protocol.Command = { type = if next_prompt == 2 then "prompt" else "follow_up" end, text = text }
    local _, _ = stdin:write(Protocol.encode_command(command) .. "\n")
  end
  local lines = Stream.lines(assert(started.stdout_stream), 16 * 1024 * 1024)
  for line in lines:each() do
    keep(line)
    local e, _ = Protocol.decode_event(line)
    local kind = if e ~= nil then e.type else nil end
    if e ~= nil and kind == "session" and session == 0 then
      session = e.id or 0
      send_next()
    elseif kind == "end" then
      send_next()
    end
  end
  local result = started:wait()
  if session == 0 then
    local err = if result ~= nil then (result.stderr or "") else "" end
    return 0, "the session named no id: " .. trimmed(err)
  end
  if result ~= nil and result.timed_out then
    return session, "a turn ran past " .. tostring(timeout) .. " s"
  end
  if next_prompt <= #prompts then return session, "the session ended before its turns did" end
  return session, ""
end

--- Starts the meta session from `line` with no prompt, and lets it end: its id, or 0 and why.
local function meta_session(line: {string}, cwd: string, env: {string: string}, keep: function(line: string)): integer, string
  return drive(line, cwd, env, {}, 60, keep)
end

--- Runs and grades one task.
function Runner.run(a: Runner.Ask): Runner.Result
  local t = Runner.tally()
  local transcript = a.dir .. "/transcript.jsonl"
  local kept: mut {string} = {}
  local function keep(line: string)
    kept[#kept + 1] = line
    Runner.add(t, line)
  end
  local began = Clock.monotonic_ns()
  local stop_site: function() = function() end
  local function done(pass: boolean, why: string, session: integer): Runner.Result
    stop_site()
    assert(Fs.write(transcript, table.concat(kept, "\n") .. (if #kept > 0 then "\n" else "" end)))
    if pass and #t.failed > 0 then pass, why = false, "a turn failed: " .. t.failed[1] end
    return { pass = pass, why = why, seconds = (Clock.monotonic_ns() - began) / 1e9, tally = t, session = session,
      transcript = transcript }
  end
  local tree, truth_dir, home = a.dir .. "/tree", a.dir .. "/truth", a.dir .. "/home"
  assert(Fs.mkdirs(home))
  local env: mut {string: string} = {}
  for k, v in pairs(a.env) do
    env[k] = v
  end
  env["HOME"] = home
  env["XDG_DATA_HOME"], env["XDG_CONFIG_HOME"], env["XDG_STATE_HOME"] = nil, nil, nil
  local base_url = a.base_url
  if base_url ~= nil then
    env["ANTHROPIC_BASE_URL"] = base_url
    env["ANTHROPIC_API_KEY"] = "sk-eval-replay"
    env["OPENROUTER_API_KEY"] = nil
  end
  -- The commands' variables, which the session is not given: they name the task's files.
  local graded: mut {string: string} = {}
  for k, v in pairs(env) do
    graded[k] = v
  end
  for k, v in pairs(a.task.env) do
    graded[k] = v
  end
  graded["TOOL"], graded["TASK"] = a.tool, a.task.dir
  local first_server, site = a.task.servers[1], a.task.site
  if first_server ~= nil then
    graded["DATA"] = first_server.data
  elseif site ~= nil then
    graded["DATA"] = site.data
  end
  -- The truth first, from an untouched copy.
  local expected: string? = nil
  local truth = a.task.truth
  if truth ~= nil then
    local laid = lay(a, truth_dir, graded)
    if laid ~= "" then return done(false, "truth: " .. laid, 0) end
    graded["TREE"] = truth_dir
    local code, out, err = shell(truth, truth_dir, graded, 300)
    if code ~= 0 then
      return done(false, "the truth exited " .. tostring(code) .. ": " .. trimmed(err), 0)
    end
    expected = trimmed(out)
    local _, _ = Fs.remove_tree(truth_dir)
  end
  local laid = lay(a, tree, graded)
  if laid ~= "" then return done(false, laid, 0) end
  local extra: mut {string} = {}
  -- The task's MCP servers, laid out beside the run, outside the tree the session may read.
  if #a.task.servers > 0 then
    local servers: mut {string: Json.Value} = {}
    for _, one in ipairs(a.task.servers) do
      local own = a.dir .. "/mcp/" .. one.name
      assert(Fs.mkdirs(own))
      assert(Fs.write(own .. "/server.tl", assert(Fs.read(one.source))))
      assert(Fs.write(own .. "/data.tsv", assert(Fs.read(one.data))))
      local entry: mut {string: Json.Value} = {
        command = Json.array({ a.tool, "--standalone", own .. "/server.tl", own .. "/data.tsv" }),
        policy = { grants = Json.array({ { path = own, letters = "r" } }) },
      }
      local about = one.about
      if about ~= nil then entry["description"] = about end
      servers[one.name] = entry
    end
    assert(Fs.write(a.dir .. "/mcp/mcp.json", assert(Json.encode({ servers = servers }))))
    extra[#extra + 1] = "--mcp"
    extra[#extra + 1] = a.dir .. "/mcp/mcp.json"
  end
  -- The task's web API, at a loopback port the session may connect to.
  local url: string? = nil
  if site ~= nil then
    local own = a.dir .. "/site"
    assert(Fs.mkdirs(own))
    assert(Fs.write(own .. "/site.tl", assert(Fs.read(site.source))))
    assert(Fs.write(own .. "/data.tsv", assert(Fs.read(site.data))))
    local started, start_why = Child.start({ a.tool, "--standalone", own .. "/site.tl", own .. "/data.tsv", own .. "/port" },
      { cwd = own, env = env, stdout = "capture", stderr = "capture", timeout_ns = Child.FOREVER })
    if started == nil then
      return done(false, "the web API did not start: " .. tostring(start_why), 0)
    end
    stop_site = function() local _, _ = started:close() end
    local deadline = Clock.monotonic_ns() + Clock.seconds(60)
    while url == nil and Clock.monotonic_ns() < deadline do
      local port, _ = Fs.read(own .. "/port")
      if port ~= nil and port:match("^%d+$") ~= nil then
        url = "http://127.0.0.1:" .. port
        extra[#extra + 1] = "--connect"
        extra[#extra + 1] = "127.0.0.1:" .. port
      else
        local _, _ = Clock.sleep(Clock.ms(20))
      end
    end
    if url == nil then return done(false, "the web API did not serve in time", 0) end
  end
  -- The lines the tool's serve starts sessions with.
  local serve: mut {string} = { a.tool, "agent", "serve", "--lines" }
  for _, w in ipairs(a.serve) do
    serve[#serve + 1] = w
  end
  for _, w in ipairs(a.task.serve) do
    serve[#serve + 1] = w
  end
  for _, w in ipairs(extra) do
    serve[#serve + 1] = w
  end
  local got, lines_why = Child.run(serve, { cwd = tree, env = env, stdout = "capture", stderr = "capture",
    timeout_ns = Clock.seconds(60) })
  if got == nil or not got.ok then
    local said = if got ~= nil then trimmed(got.stderr or "") else tostring(lines_why) end
    return done(false, "agent serve --lines: " .. said, 0)
  end
  local made, _ = Json.decode_object(got.stdout or "")
  local meta_line, child_line = words_of((made or {})["meta"]), words_of((made or {})["child"])
  if meta_line == nil or child_line == nil then
    return done(false, "agent serve --lines printed no lines", 0)
  end
  local meta, meta_why = meta_session(meta_line, tree, env, function(_line: string) end)
  if meta == 0 then return done(false, "the meta session: " .. meta_why, 0) end
  local line: {string}
  if a.task.role == "meta" then
    -- As serve wakes a project's meta session: its config, with its role, over the child line.
    line = Lines.start(child_line, { id = meta, config = Config.merge(a.task.config, { role = Lines.META_ROLE }) })
  else
    line = Lines.start(child_line, { config = a.task.config, under = meta })
  end
  local function with_url(text: string): string
    return if url ~= nil then (text:gsub("{url}", url)) else text end
  end
  local prompts: mut {string} = { with_url(a.task.prompt) }
  local follow = a.task.follow_up
  if follow ~= nil then prompts[#prompts + 1] = with_url(follow) end
  local session, drive_why = drive(line, tree, env, prompts, a.timeout, keep)
  if session == 0 or drive_why ~= "" then return done(false, drive_why, session) end
  graded["TREE"] = tree
  local code, out, err = shell(a.task.check, tree, graded, 300)
  if code ~= 0 then
    return done(false, "the check exited " .. tostring(code) .. ": " .. trimmed(err .. out):sub(1, 400), session)
  end
  if expected ~= nil and trimmed(out) ~= expected then
    return done(false, "the check printed " .. trimmed(out):sub(1, 200) .. ", not " .. expected:sub(1, 200), session)
  end
  return done(true, "", session)
end

return Runner
