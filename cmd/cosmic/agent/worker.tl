--- `cosmic agent worker`: the process that runs cosmic agent's `run` tool. The agent starts one a session, under the
--- sandbox its tools are held to, when the model first calls `run`, and sends it one snippet of Teal after another. It
--- checks each with the snippet checker its caller hands it ([`build.check`], which lives as long as the worker does), and
--- runs the snippet only where the checker passes it: a snippet is checked as `cosmic -e` checks a chunk, and reaches only
--- `cosmic.*`.
---
--- It reads requests, one JSON object a line, on standard input, and responds to each with one response line on standard output:
---
---     {"id":1,"code":"print(1)"}
---     {"id":1,"ok":true,"output":"1\n"}
---
--- A response line holds the request's `id` and one of:
---
---     "refused": ["run.tl:1:7: ..."]   the checker's lines; the snippet did not run
---     "ok": true, "output": "..."      it ran: what it wrote to standard output and
---                                      standard error, together; "value", the JSON
---                                      of what it returned, where it returned one
---     "ok": false, "output", "error"   it raised `error`, after writing `output`
---     "error": "..."                   the request could not be read
---
--- Where the checker refuses a snippet and its errors have rewrites ([`lang.rewrite`]), the response holds "fixed":
--- `["run.tl:2:12: concat_type: `n` -> `tostring(n)`"]`. The rewritten snippet runs where the checker passes it; where it
--- does not, "refused" holds the errors it has left.
---
--- A response of a snippet that ran may hold "changes", where it changed a file through Host.edit or Host.write:
--- `[{"path":"a.md","edits":[{"old":"...","new":"..."}]}, {"path":"b.md","lines":2}, {"more":3}]`, each text the
--- lines it changes with one of context, cut to 4KB, the whole at most 64KB, and "more" the count past that.
---
--- "output" is at most 64KB, its last part, as UTF-8 (a byte that begins no character is U+FFFD), and "cut": true
--- says where more was written; "value" is at most 64KB of JSON, and a note where it is more. A snippet sets no
--- global, which the checker refuses; what it keeps for the next it writes to a file. It ends at the end of standard
--- input.
---
--- While a snippet runs, each call it makes of the agent ([`cosmic.agent.host`]) goes out as a line too, the request's
--- `id` beside `call`, `call_id` and `args`, and the snippet waits for the line in with that `call_id`:
--- `{"call_id":1,"reply":...}`, or `{"call_id":1,"failed":"..."}`.
---
--- A snippet that requires `mcp.<server>` gets the module of that MCP server's tools ([`cosmic.agent.mcp_module`]): at
--- the first snippet that requires it, the worker asks the agent for the server's tools, and the checker reads the
--- module's types from then on. A server whose tools cannot be listed refuses the snippet.

local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Host = require("cosmic.agent.host")
local Json = require("cosmic.json")
local McpModule = require("cosmic.agent.mcp_module")
local Poll = require("cosmic.poll")
local Worker = require("cosmic.agent.worker")
local String = require("cosmic.string")
local sys = require("cosmic.sys")

local record worker
  --- A function of an MCP server's module, as it runs: what the snippet's checker reads as the tool's own types.
  type Call = function(arguments?: {string: Json.Value}): Json.Value
  type Main = function(...: any): (any...)

  --- A snippet as the checker made it ([`build.check`]'s Made): its Lua where the checker passed it (nil where it
  --- refused it), the checker's lines, and what rewrites fixed; `load` takes it back.
  record Made
    lua?: string
    lines: {string}
    fixed: {string}
  end

  --- What the worker checks snippets with: [`build.check`]'s checker, as the verb makes it. The worker requires no module
  --- of build/, so it is only the calls it makes.
  record Checker
    --- The name each snippet is checked and run as.
    name: string
    snippet: function(code: string): worker.Made
    --- The checker's lines of a file of a tree ([`Host.check`]).
    file: function(path: string, text: string): {string}
    --- The chunk of a snippet that passed, with `require` of each MCP module in `values` giving its table.
    load: function(made: worker.Made, values: {string: {string: worker.Call}}): worker.Main?, string
  end

  --- How a refusal names the agent's own things.
  record Words
    own: {string}
    flag: string
    check: function(file: string): string
  end

  --- What [`worker.main`] makes its checker of: what a snippet may load, the Teal of the MCP modules (which the worker
  --- adds to as snippets require them), and the agent's own modules and words.
  record CheckerOptions
    loads: {string}
    teal: {string: string}
    allow: function(name: string): boolean
    prelude: {{string}}
    words: worker.Words
  end

  --- `cosmic agent worker`: responds to requests on standard input until it ends. 0 at its end, 1 where it could not
  --- start. `modules` is what a snippet may load code from ([`Worker.Options`] `modules`), [`Worker.MODULES`] where
  --- nil; `make` makes the checker of its options, or says why it could not.
  main: function(modules: {string}, make: function(options: worker.CheckerOptions): (worker.Checker?, string)): integer
end

local type Call = worker.Call

--- A response line, as it is sent.
local type Answer = {string: Json.Value}

--- Where a snippet's output goes while it runs.
local record Capture
  --- Runs `f` with descriptors 1 and 2 pointed at the agent's output pipe, between the marks of the request `id`
  --- ([`Worker.mark`]): what `f` returns.
  run: function(Capture, id: integer, f: function(): Answer): Answer
end

--- The most bytes of the JSON of what a snippet returned a response line holds: well within the line of 1MB the agent reads a
--- response line in, escaped.
local MAX_OUTPUT <const> = Worker.OUTPUT_BYTES

local function failed(id: Json.Value, why: string): Answer
  return { id = id, error = why }
end

--- What a snippet returned, as a response line holds it: its JSON where that is within MAX_OUTPUT, else its text, cut.
local function value_of(value: any): Json.Value
  local text, _ = Json.encode_any(value)
  if text ~= nil and #text <= MAX_OUTPUT then
    local decoded, _ = Json.decode(text, { null_value = Json.null })
    if decoded ~= nil then return decoded end
  end
  local shown = String.as_utf8(tostring(value))
  if text ~= nil and #text > MAX_OUTPUT then
    return "(" .. String.counted(#text, "byte") .. " of JSON, more than an answer holds: write it to a file)"
  end
  return Worker.tail(shown)
end

--- The lines between the worker and the agent: the requests and the replies to calls come in on `input`, a line each,
--- and the response lines and calls go out on `out`.
local record Channel
  input: integer
  out: integer
  --- What was read of `input` past the last line taken.
  mut pending: string
  --- The id of the request whose snippet runs, which each of its calls carries.
  mut id: Json.Value
  --- The id the next call is sent with, which its reply carries.
  mut next_call: integer
  --- The replies read for calls that wait, by their call's id; one for a call that was cancelled stays until the next
  --- request.
  mut replies: mut {integer: {string: Json.Value}}
  --- Whether a call reads the input for all that wait: one reads at a time.
  mut reading: boolean
  --- Why the input can be read no more, once it cannot.
  mut ended?: string
  --- What the calls that wait wait on, in tasks of a run ([`Poll.notifier`]): nil once none waits, so that each run
  --- makes its own. A task closed as it waits (another task of its run raised) leaves it, and `reading`, as they are,
  --- until the next request starts them anew.
  mut arrived?: Poll.Notifier
  --- How many calls wait for their replies.
  mut waiting: integer
  --- The files the request's snippet changed through Host.edit and Host.write, in order.
  mut changes: mut {Host.Change}
end

-- The most bytes of an edit's old or new text an answer carries, once the lines both begin and end with are trimmed:
-- the agent shows a few lines of each.
local CHANGE_BYTES <const> = 4096

-- The most bytes of changes an answer carries: past them, a change is only counted, so the line stays far below the
-- 1MB the agent reads.
local CHANGES_BYTES <const> = 64 * 1024

--- The lines of `text`, split at each newline: "a\n" is "a" and "".
local function lines_in(text: string): {string}
  local out: mut {string} = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = line
  end
  return out
end

--- `old` and `new` with the lines both begin and end with taken off, but one of each kept for context, each cut to
--- CHANGE_BYTES at a character's end, as UTF-8.
local function trimmed(old: string, new: string): (string, string)
  local a, b = lines_in(old), lines_in(new)
  local head = 0
  while head < #a and head < #b and a[head + 1] == b[head + 1] do head = head + 1 end
  local tail = 0
  while tail < #a - head and tail < #b - head and a[#a - tail] == b[#b - tail] do
    tail = tail + 1
  end
  local from = math.max(head, 1)
  local function part(lines: {string}): string
    local kept: mut {string} = {}
    for i = from, math.min(#lines - tail + 1, #lines) do
      kept[#kept + 1] = lines[i]!
    end
    return String.cut(String.as_utf8(table.concat(kept, "\n")), CHANGE_BYTES)
  end
  return part(a), part(b)
end

--- `changes` as JSON for the answer: `{path, edits = {{old, new}}}` or `{path, lines}`, each text [`trimmed`], the
--- whole at most CHANGES_BYTES, and `{more = n}` last for the n past it.
local function changes_of(changes: {Host.Change}): Json.Value
  local out: mut {Json.Value} = {}
  local spent, more = 0, 0
  for _, c in ipairs(changes) do
    local path = String.as_utf8(c.path)
    local edits = c.edits
    local size = #path + 32
    local entry: Json.Value
    if edits ~= nil then
      local list: mut {Json.Value} = {}
      for _, r in ipairs(edits) do
        local old, new = trimmed(r.old, r.new)
        size = size + #old + #new + 32
        list[#list + 1] = { old = old, new = new }
      end
      entry = { path = path, edits = Json.array(list) }
    else
      entry = { path = path, lines = c.lines or 0 }
    end
    if spent + size > CHANGES_BYTES then
      more = more + 1
    else
      spent = spent + size
      out[#out + 1] = entry
    end
  end
  if more > 0 then out[#out + 1] = { more = more } end
  return Json.array(out)
end

--- The most bytes of a call's line: well within the line of 1MB the agent reads.
local MAX_CALL <const> = 512 * 1024

--- The next line of `channel`'s input, nil at its end.
local function line_of(channel: Channel): string?
  while true do
    local nl = channel.pending:find("\n", 1, true)
    if nl ~= nil then
      local line = channel.pending:sub(1, nl - 1)
      channel.pending = channel.pending:sub(nl + 1)
      return line
    end
    local chunk, _ = Fs.take(channel.input, 65536)
    if chunk == nil or chunk == "" then return nil end
    channel.pending = channel.pending .. chunk
  end
end

--- The reply to the call `call` on `channel`, or why there is none. One waiting call reads the input at a time, and
--- hands each reply it reads to the call it is for; in a task of a run ([`Poll.run`]) it waits for the input as a
--- task, so the other tasks send their calls meanwhile, and those wait to be woken.
local function reply_of(channel: Channel, call: integer): ({string: Json.Value}) | (nil, string)
  while true do
    local got = channel.replies[call]
    if got ~= nil then
      channel.replies[call] = nil
      return got
    end
    local ended = channel.ended
    if ended ~= nil then return nil, ended end
    local arrived = channel.arrived
    if channel.reading and arrived ~= nil then
      local woken, why = arrived:wait()
      if not woken then return nil, tostring(why) end
    else
      channel.reading = true
      -- In a task, each read waits for the input as a task, so that a long reply stalls no other task.
      if Poll.in_task() then
        while channel.pending:find("\n", 1, true) == nil do
          local ready, why = Poll.readable(channel.input)
          if not ready then
            -- A cancelled reader hands the reading on.
            channel.reading = false
            if arrived ~= nil then arrived:notify_all() end
            return nil, tostring(why)
          end
          local chunk, _ = Fs.take(channel.input, 65536)
          if chunk == nil or chunk == "" then break end
          channel.pending = channel.pending .. chunk
        end
      end
      local line = line_of(channel)
      channel.reading = false
      if line == nil then
        channel.ended = "the agent ended"
      else
        local reply, reply_why = Json.decode_object(line, { null_value = Json.null })
        local id = if reply ~= nil then reply["call_id"] else nil end
        if reply == nil or not (id is integer) then
          channel.ended = "the agent's reply is no JSON object of a call's id: " .. tostring(reply_why)
        else
          channel.replies[id] = reply
        end
      end
      if arrived ~= nil then arrived:notify_all() end
    end
  end
end

--- How a snippet's calls ([`cosmic.agent.host`]) reach the agent on `channel`: a line `{"id":1,"call":"history",
--- "call_id":1,"args":{...}}` out, and the reply, `{"call_id":1,"reply":...}` or `{"call_id":1,"failed":"..."}`, in.
--- Calls made from tasks of one run ([`Poll.run`]) are out at once, and the agent replies to each as it can.
local function transport_of(channel: Channel): Host.Transport
  return function(name: string, args: Json.Value): (Json.Value) | (nil, Failure)
    local call = channel.next_call
    channel.next_call = call + 1
    if Poll.in_task() and channel.arrived == nil then channel.arrived = Poll.notifier() end
    local text, why = Json.encode({ id = channel.id, call = name, call_id = call, args = args })
    if text == nil then return nil, Failure.new("host: " .. name .. ": " .. tostring(why)) end
    if #text > MAX_CALL then
      return nil, Failure.new("host: " .. name .. ": the call is " .. String.counted(#text, "byte") ..
          ", more than the " .. String.counted(MAX_CALL, "byte") .. " a call may be")
    end
    local sent, _ = Fs.put(channel.out, text .. "\n")
    if not sent then
      return nil, Failure.new("host: " .. name .. ": the agent cannot be reached")
    end
    channel.waiting = channel.waiting + 1
    local reply, reply_why = reply_of(channel, call)
    channel.waiting = channel.waiting - 1
    if channel.waiting == 0 then channel.arrived = nil end
    if reply == nil then return nil, Failure.new("host: " .. name .. ": " .. reply_why) end
    local trouble = reply["failed"]
    if trouble ~= nil then
      return nil, Failure.new("host: " .. name .. ": " .. tostring(trouble))
    end
    local value = reply["reply"]
    if value == nil then return Json.null end
    return value
  end
end

--- The module of each MCP server a snippet required, by its name ("mcp.notes"): the Teal the checker reads of it, and
--- the table `require` returns.
local record Modules
  teal: mut {string: string}
  values: mut {string: {string: Call}}
end

--- `result` as the table a snippet reads as a [`Host.Result`].
local function result_value(result: Host.Result): Json.Value
  local content: mut {Json.Value} = {}
  for i, block in ipairs(result.content) do
    content[i] = block
  end
  local out: mut {string: Json.Value} = { text = result.text, content = Json.array(content) }
  local structured = result.structured
  if structured ~= nil then out["structured"] = structured end
  return out
end

--- `arguments` as `input`, a tool's schema, says to send them ([`McpModule.shaped`]).
local function sent_as(input: {string: Json.Value}, arguments?: {string: Json.Value}): {string: Json.Value}?
  if arguments == nil then return nil end
  return Json.object_of(McpModule.shaped(input, arguments)) or arguments
end

--- The table of the functions of `made`, each calling its tool of `server`.
local function value_of_module(server: string, made: McpModule.Made): {string: Call}
  local out: mut {string: Call} = {}
  for _, f in ipairs(made.functions) do
    local tool, input = f.tool, f.input
    if f.structured then
      out[f.name] = function(arguments?: {string: Json.Value}): Json.Value
        return Host.structured(server, tool, sent_as(input, arguments))
      end
    else
      out[f.name] = function(arguments?: {string: Json.Value}): Json.Value
        local result: Host.Result = { text = "", content = {} }
        local ok, why = pcall(function()
          result = Host.tool(server, tool, sent_as(input, arguments))
        end)
        -- Raised again, the failure names the snippet's line, not this file's.
        if not ok then error((tostring(why):gsub("^[^:\n]+:%d+: ", "")), 2) end
        return result_value(result)
      end
    end
  end
  return out
end

--- Makes the module of each MCP server `code` requires that `modules` lacks ([`cosmic.agent.mcp_module`]), of the tools
--- the server lists now, so the snippet's `require` returns it. Returns nil, or the line of why a server's could not be made, which
--- refuses the snippet.
local function provide(modules: Modules, code: string, name: string): string?
  for server in code:gmatch("require%s*%(?%s*[\"']mcp%.([%w_]+)[\"']") do
    local module = "mcp." .. server
    if modules.teal[module] == nil then
      local tools: {{string: Json.Value}} = {}
      local listed, why = pcall(function() tools = Host.tools(server) end)
      if not listed then
        return name .. ": require(" .. Json.quote(module) .. "): " .. (tostring(why):gsub("^[^:\n]+:%d+: ", ""))
      end
      local made = McpModule.made(server, tools)
      modules.teal[module] = made.teal
      modules.values[module] = value_of_module(server, made)
    end
  end
  return nil
end

--- The modules a snippet may use with no require that are the agent's own, each by the name it is given (the standard
--- library's, `Fs` and `Json` among them, are bound by the checker): where a snippet reads a field of one
--- ([`Host.edit`], [`Fs.read`]), the require goes before its first line, on that line, so the lines the checker tells of
--- stay the snippet's own. Fs and Shell, a snippet's file calls, are bound so even where it may load no other module of
--- the standard library (`--modules none`); where it may, the checker binds them as it binds the rest. They write,
--- rename and remove files too, within what the sandbox lets a snippet write, as Host.write does, but tell the agent
--- no change.
local PRELUDE <const>: {{string}} = { { "Host", "cosmic.agent.host" }, { "Fs", "cosmic.fs", "lib" },
  { "Shell", "cosmic.shell", "lib" } }

--- The modules a snippet may require whatever its modules: the agent's own, and those it reads files with.
local ALWAYS <const>: {string: boolean} = { ["cosmic.agent.host"] = true, ["cosmic.fs"] = true, ["cosmic.shell"] = true }

--- Whether `line` is a reply to a call, not a request: an object with a `call_id` and no `code` at its top. A reply
--- may hold either word deeper in its value (a column named `code`), so the line is decoded, not searched.
local function stale(line: string): boolean
  if line:find("\"call_id\"", 1, true) == nil then return false end
  local message, _ = Json.decode_object(line)
  return message ~= nil and message["call_id"] ~= nil and message["code"] == nil
end

--- The response line to the request `line` holds, checked by `checker` and run within `capture`, its calls sent on
--- `channel`; the MCP modules a snippet requires are made into `modules`, whose Teal the checker reads.
local function answer_to(checker: worker.Checker, modules: Modules, capture: Capture, channel: Channel, line: string): Answer
  local request, why = Json.decode_object(line)
  if request == nil then
    return failed(Json.null, "the request is no JSON object: " .. tostring(why))
  end
  local given = request["id"]
  local id: Json.Value = if given == nil then Json.null else given end
  local code = request["code"]
  if not (code is string) then return failed(id, "the request has no code") end
  channel.id = id
  -- Each request starts the calls' state anew: what a cancelled call or a closed task of the last one left goes.
  channel.replies, channel.reading, channel.arrived, channel.waiting = {}, false, nil, 0
  channel.changes = {}
  -- Connected anew for each request: a snippet that connects Host itself changes only its own run.
  Host.connect(transport_of(channel), function(change: Host.Change)
    channel.changes[#channel.changes + 1] = change
  end, checker.file)
  local trouble = provide(modules, code, checker.name)
  if trouble ~= nil then return { id = id, refused = Json.array({ trouble }) } end
  local made = checker.snippet(code)
  local fixed = made.fixed
  if made.lua == nil then
    local lines: mut {Json.Value} = {}
    for _, said in ipairs(made.lines) do
      lines[#lines + 1] = said
    end
    local refusal: mut {string: Json.Value} = { id = id, refused = Json.array(lines) }
    if #fixed > 0 then refusal["fixed"] = Json.array(fixed) end
    return refusal
  end
  -- Each snippet gets tables of its own, so one that sets a function changes it for none after.
  local values: mut {string: {string: Call}} = {}
  for module, functions in pairs(modules.values) do
    local copy: mut {string: Call} = {}
    for name, call in pairs(functions) do
      copy[name] = call
    end
    values[module] = copy
  end
  local chunk, load_trouble = checker.load(made, values)
  if chunk == nil then return failed(id, load_trouble) end
  local ran: mut {string: Json.Value} = {}
  -- The agent sends each request an integer id, which marks its output.
  local answer = capture:run(if id is integer then id else 0 end, function(): Answer
    local done, value = pcall(function(): any return (chunk()) end)
    if not done then return { ok = false, error = String.as_utf8(tostring(value)) } end
    if value == nil then return { ok = true } end
    return { ok = true, value = value_of(value) }
  end)
  for k, v in pairs(answer) do
    ran[k] = v
  end
  ran["id"] = id
  if #fixed > 0 then ran["fixed"] = Json.array(fixed) end
  if #channel.changes > 0 then ran["changes"] = changes_of(channel.changes) end
  return ran
end

--- A capture through `output`, the pipe the agent reads a snippet's output on, with `null` the descriptor 0, 1 and 2
--- point at but while a snippet runs: then 1 and 2 are `output`, and 0 stays /dev/null, so neither the snippet nor a
--- program it starts reads the requests. The agent reads the pipe while the snippet runs, keeping its end alone, so no
--- file holds what a snippet prints without end.
local function capture_on(output: integer, null: integer): Capture
  return {
    run = function(_self: Capture, id: integer, f: function(): Answer): Answer
      local _, _ = Fs.put(output, Worker.mark("start", id))
      local _, _ = sys.dup2(output, 1)
      local _, _ = sys.dup2(output, 2)
      local answer = f()
      local _, _ = sys.dup2(null, 1)
      local _, _ = sys.dup2(null, 2)
      local _, _ = Fs.put(output, Worker.mark("end", id))
      return answer
    end,
  }
end

function worker.main(given: {string}, make: function(options: worker.CheckerOptions): (worker.Checker?, string)): integer
  -- The checker reads an MCP server's module where the binary has none of its name.
  local modules: Modules = { teal = {}, values = {} }
  local checker, why = make({
    loads = given,
    teal = modules.teal,
    allow = function(name: string): boolean
      return ALWAYS[name] == true or name:find("^mcp%.[%w_]+$") ~= nil
    end,
    prelude = PRELUDE,
    words = {
      own = { "Host", "Fs", "Shell", "the MCP servers' modules" },
      flag = "cosmic agent --modules",
      check = function(file: string): string return "Host.check(" .. Json.quote(file) .. ")" end,
    },
  })
  if checker == nil then
    local _, _ = Fs.put(Fs.stderr, "cosmic: agent worker: " .. why .. "\n")
    return 1
  end
  -- The requests come in on a copy of standard input, the response lines go out on a copy of standard output, and a
  -- snippet's output on a copy of standard error ([`Worker.mark`]); descriptors 0, 1 and 2 are /dev/null, but 1
  -- and 2 while a snippet runs.
  local input, input_why = sys.dup(0)
  local out, out_why = sys.dup(1)
  local output, output_why = sys.dup(2)
  local null, null_why = sys.open("/dev/null", sys.O_RDWR)
  if input == nil or out == nil or output == nil or null == nil then
    local _, _ = Fs.put(Fs.stderr, "cosmic: agent worker: " .. input_why .. out_why .. output_why .. null_why .. "\n")
    return 1
  end
  local _, _ = sys.dup2(null, 0)
  local _, _ = sys.dup2(null, 1)
  local _, _ = sys.dup2(null, 2)
  local capture = capture_on(output, null)
  local channel: Channel = { input = input, out = out, pending = "", id = Json.null, next_call = 1, replies = {},
    reading = false, waiting = 0, changes = {} }
  Host.connect(transport_of(channel), function(change: Host.Change)
    channel.changes[#channel.changes + 1] = change
  end, checker.file)
  while true do
    local line = line_of(channel)
    if line == nil then break end
    -- A reply to a call whose snippet ended already (one a task of it left) is no request, and is let go.
    if not stale(line) then
      local answer = answer_to(checker, modules, capture, channel, line)
      local text, encode_why = Json.encode(answer)
      if text == nil then
        local id = answer["id"]
        text = assert(Json.encode(failed(if id == nil then Json.null else id end, tostring(encode_why))))
      end
      -- A response line that cannot go out ends the worker, so the agent reads the end, not a wait.
      local sent, _ = Fs.put(out, text .. "\n")
      if not sent then break end
    end
  end
  return 0
end

return worker
