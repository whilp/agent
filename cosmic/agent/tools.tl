--- @public
--- The tool of `cosmic agent`: run, which checks and runs a program of cosmic, a snippet, in the session's worker
--- (`cosmic docs cosmic.agent.worker`), under the session's sandbox. The model has no other: it reads, edits and writes
--- files, and runs programs where the session lets it, through the snippet's Host (`cosmic docs cosmic.agent.host`):
--- one environment, not a tool for each thing.
---
---     run    code, timeout?, output_bytes?, reply?
---       what it printed, its start and end past 4KB, and the JSON of
---       what it returned; a refused snippet's result is the checker's
---       lines; 120 seconds unless the model says, after which the
---       worker ends
---
--- Each call's whole output is kept in sessions.db (`cosmic agent help
--- files`). Where a call's text is cut, the model reads the id of the
--- whole, so it pulls back what it needs and no more, in a snippet of
--- run: with Host.output, or with Host.history, a read-only query that
--- can use substr() or FTS5 (MATCH, snippet()) over every session's outputs.
---
--- A tool is a value ([`Tools.Tool`]): an agent's `tools` is the list it offers, [`Tools.all`] by default, and a
--- program of its own may add one, for the model or for code to call ([`Host.use`]).
---
---     local agent = Agent.new({ sign = sign, cwd = cwd, tools = Tools.all() })
---
--- A tool that fails says why to the model, which goes on from there.

local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local type AgentEdit = require("cosmic.edit")
local Json = require("cosmic.json")
local RunText = require("cosmic.agent.run_text")
local Served = require("cosmic.agent.served")
local ToolTypes = require("cosmic.agent.tool_types")
local String = require("cosmic.string")
local Worker = require("cosmic.agent.worker")

local record Tools
  type Terminals = ToolTypes.Terminals
  type Object = ToolTypes.Object
  type Callers = ToolTypes.Callers
  type Result = ToolTypes.Result
  type Change = ToolTypes.Change
  type Context = ToolTypes.Context
  type Touch = ToolTypes.Touch
  type Tool = ToolTypes.Tool

  --- A text less its dropped bullets, and the prefixes that started none ([`Tools.without_bullets`]).
  record Dropped
    --- The text with the bullets taken out.
    text: string
    --- Each prefix that started no bullet.
    lost: {string}
  end

  --- The first of `tools` named `name`, or nil.
  find: function(tools: {Tool}, name: string): Tool?
  --- Whether code, a snippet of run, may call `t` ([`Tools.Callers`]).
  for_code: function(t: Tool): boolean
end

local function ok(text: string): Tools.Result
  return { text = text, is_error = false }
end

local function fail(text: string): Tools.Result
  return { text = text, is_error = true }
end

Tools.find = Served.find

--- Whether the model may call `t` ([`Tools.Callers`]).
function Tools.for_model(t: Tools.Tool): boolean
  return t.callers ~= "code"
end

Tools.for_code = Served.for_code

local function count(input: Tools.Object, name: string): integer?, string
  local v = input[name]
  if v == nil then return nil, "" end
  local n = Json.integer_of(v)
  if n ~= nil then return n, "" end
  return nil, name .. " must be an integer"
end

local function text_of(input: Tools.Object, name: string): string?, string
  local v = input[name]
  if v is string then return v, "" end
  return nil, name .. " must be a string"
end

--- The most seconds a timeout may be: a wait's most ([`Poll.MOST_NS`]), 24 days.
local MOST_SECONDS <const> = 24 * 24 * 60 * 60

--- Why `seconds`, a timeout, is past [`MOST_SECONDS`]; "" where it is not.
local function too_long(seconds?: integer): string
  if seconds == nil or seconds <= MOST_SECONDS then return "" end
  return "timeout is " .. tostring(seconds) .. ": give at most " .. String.counted(MOST_SECONDS, "second")
end

--- The most bytes of a snippet's output run gives the model: a snippet prints what it needs. Each byte shown is written
--- to the prompt cache once and read again on every later request of the turn; the whole is kept in sessions.db, which
--- Host.output reads.
local RUN_BYTES <const> = 4 * 1024
--- How long a snippet may run, in seconds, unless the model says.
local RUN_SECONDS <const> = 120

--- The most bytes of a snippet's output the model may ask run for. 16KB, not more: each byte shown stays in the context
--- and is read again on every later request, so a long session that asks for wide outputs pays for them many times;
--- a snippet that needs more reads its parts with Host.output.
local RUN_MOST <const> = 16 * 1024

--- An output within about `most` bytes: all of `text` where it fits, else the first quarter of `start` and the last three
--- of `ending`, each cut at a line's end or start where one is near, with a line between them that says how many of the
--- `total` bytes written were cut; and whether it was cut. `start` and `ending` are `text` but where the worker cut it.
local function run_shown(text: string, start: string, ending: string, total: integer, most: integer): string, boolean
  if #text <= most and start == text then return text, false end
  local head = String.cut(start, most // 4)
  local nl = head:match("^.*()\n")
  if nl ~= nil and nl > #head // 2 then head = head:sub(1, nl) end
  local from = math.max(#ending - (most - most // 4) + 1, 1)
  local next_line = ending:find("\n", from, true)
  if next_line ~= nil and next_line < #ending and next_line - from < most // 8 then
    from = next_line + 1
  end
  while from <= #ending and (ending:byte(from) or 0) & 0xC0 == 0x80 do from = from + 1 end
  local shown_end = ending:sub(from)
  return head .. (if head:sub(-1) == "\n" then "" else "\n" end) .. "[... " ..
    String.counted(math.max(total - #head - #shown_end, 1), "byte") .. " cut ...]\n" .. shown_end, true
end

--- The changes an answer of the worker names (`{path, edits = {{old, new}}}` or `{path, lines}`); nil for none.
local function changes_in(given?: Json.Value): {Tools.Change}?
  local list, _ = Json.to_array(given)
  if list == nil or #list == 0 then return nil end
  local out: mut {Tools.Change} = {}
  for _, item in ipairs(list) do
    local c, _ = Json.to_object(item)
    local path = c and c["path"]
    local more = c and c["more"]
    if more is integer then
      out[#out + 1] = { path = "", more = more }
    elseif c ~= nil and path is string then
      local edits, _ = Json.to_array(c["edits"])
      if edits ~= nil then
        local made: mut {AgentEdit.Replacement} = {}
        for _, e in ipairs(edits) do
          local r, _ = Json.to_object(e)
          local old, new = r and r["old"], r and r["new"]
          if old is string and new is string then made[#made + 1] = { old = old, new = new } end
        end
        out[#out + 1] = { path = path, edits = made }
      else
        local lines = c["lines"]
        out[#out + 1] = { path = path, lines = if lines is integer then lines else 0 end }
      end
    end
  end
  return out
end

local function run(input: Tools.Object, context: Tools.Context): Tools.Result
  local code, why = text_of(input, "code")
  if code == nil then
    -- A reply alone ends the turn with it, where the model has seen all it needs (no snippet to run).
    local alone = input["reply"]
    if input["code"] == nil and alone is string and alone:match("^%s*$") == nil then
      local r = ok("(no snippet: the reply is the answer)")
      r.answer = alone
      return r
    end
    return fail(why)
  end
  local seconds, seconds_why = count(input, "timeout")
  if seconds_why ~= "" then return fail(seconds_why) end
  if too_long(seconds) ~= "" then return fail(too_long(seconds)) end
  local most, most_why = count(input, "output_bytes")
  if most_why ~= "" then return fail(most_why) end
  if most ~= nil and (most < 1024 or most > RUN_MOST) then
    return fail("output_bytes is " .. tostring(most) .. ": give 1024 to " .. tostring(RUN_MOST))
  end
  local set = context.worker
  if set == nil then return fail("No worker runs snippets here") end
  context.answered = nil
  context.doubt = nil
  local answer, run_why = Worker.run(set, code, { cwd = context.cwd, policy = context.policy, commands = context.commands,
    modules = context.modules,
    seconds = seconds or RUN_SECONDS, stopped = context.stopped, serve = Served.of(context) })
  if answer == nil then return fail(tostring(run_why)) end
  -- The checker's rewrites of the snippet's errors ([`build.check`]): the model is told what they changed.
  local fixed, _ = Json.to_array(answer["fixed"])
  local rewrites: mut {string} = {}
  for _, line in ipairs(fixed or {}) do
    rewrites[#rewrites + 1] = tostring(line)
  end
  local refused, _ = Json.to_array(answer["refused"])
  if refused ~= nil then
    local told: mut {string} = {}
    for _, line in ipairs(refused) do
      told[#told + 1] = tostring(line)
    end
    if #rewrites > 0 then
      return fail("The checker refused the snippet, so it did not run. It made these rewrites, which keep what it " ..
          "meant; write them so in the next one:\n" .. table.concat(rewrites, "\n") .. "\nThe errors left, with columns " ..
          "of the rewritten lines:\n" .. table.concat(told, "\n"))
    end
    return fail("The checker refused the snippet, so it did not run:\n" .. table.concat(told, "\n"))
  end
  local trouble = answer["error"]
  local output = answer["output"]
  local said = if output is string then output else "" end
  local written = answer["bytes"]
  local head_bytes, tail_bytes = answer["head_bytes"], answer["tail_bytes"]
  local start, ending, total = said, said, #said
  if answer["cut"] == true and head_bytes is integer and tail_bytes is integer and written is integer then
    start, ending, total = said:sub(1, head_bytes), said:sub(#said - tail_bytes + 1), written
  end
  local text, cut = run_shown(said, start, ending, total, most or RUN_BYTES)
  if answer["cut"] == true then
    text = "[Output cut: " .. (if written is integer then String.counted(written, "byte") .. " written; " else "" end) ..
      "its start and end are shown, and the first 16KB and last 48KB kept in sessions.db.]\n" .. text
  elseif cut then
    text = "[Output cut: its start and end are shown; the whole is kept in sessions.db.]\n" .. text
  end
  local value = answer["value"]
  local listed, _ = Json.to_array(value)
  local strings: mut {string} = {}
  for _, item in ipairs(listed or {}) do
    if item is string then strings[#strings + 1] = item end
  end
  if listed ~= nil and #listed > 0 and #strings == #listed then
    -- A list of strings is lines to read, so it shows one a line, as `print` of each would.
    value = table.concat(strings, "\n")
    local shown = if #value > RUN_BYTES then String.cut(value, RUN_BYTES) .. "\n... (" .. String.counted(#value, "byte") ..
        "; the whole is kept in sessions.db)" else value end
    if #value > RUN_BYTES then
      said = said .. "\nReturned:\n" .. value
      cut = true
    end
    text = text .. (if text == "" or text:sub(-1) == "\n" then "" else "\n" end) .. "Returned:\n" .. shown
  elseif value ~= nil then
    local encoded, _ = Json.encode(value)
    local shown = encoded or "?"
    if #shown > RUN_BYTES then
      shown = String.cut(shown, RUN_BYTES) .. " ... (" .. String.counted(#shown, "byte") .. "; the whole is kept in sessions.db)"
      said = said .. "\nReturned: " .. (encoded or "?")
      cut = true
    end
    text = text .. (if text == "" or text:sub(-1) == "\n" then "" else "\n" end) .. "Returned: " .. shown
  end
  if text == "" then text = "(no output)" end
  if #rewrites > 0 then
    text = "[The snippet ran once, with these rewrites, which keep what it meant; what it did is done, so do not " ..
      "run it again:\n" .. table.concat(rewrites, "\n") .. "]\n" .. text
  end
  local whole_error = tostring(trouble)
  local error_cut = answer["ok"] ~= true and #whole_error > RUN_BYTES
  local shown_error = whole_error
  if error_cut then
    -- A long error (Host.check's findings of a big file) is cut as the output is: its head, and what was cut.
    local head = String.cut(whole_error, RUN_BYTES)
    local nl = head:match("^.*()\n")
    if nl ~= nil and nl > #head // 2 then head = head:sub(1, nl - 1) end
    local _, more = whole_error:sub(#head + 1):gsub("\n", "")
    shown_error = head .. "\n... " .. String.counted(more, "more line") .. " (" .. String.counted(#whole_error - #head, "byte") ..
      ") of the error cut; the whole is kept in sessions.db"
  end
  local r = if answer["ok"] == true then ok(text) else
    fail(text .. (if text:sub(-1) == "\n" then "" else "\n" end) .. "Error: " .. shown_error) end
  if error_cut then
    r.raw = said .. (if said == "" or said:sub(-1) == "\n" then "" else "\n" end) .. "Error: " .. whole_error
  elseif cut then
    r.raw = said
  end
  r.changes = changes_in(answer["changes"])
  if answer["ok"] == true then
    r.answer = context.answered
    -- The input's `reply` is the answer where the snippet gave none by Host.reply and ran to its end.
    local given = input["reply"]
    if r.answer == nil and given is string and given:match("^%s*$") == nil then r.answer = given end
    local doubt = context.doubt
    if r.answer ~= nil and doubt ~= nil then
      r.answer = nil
      r.text = r.text .. (if r.text:sub(-1) == "\n" then "" else "\n" end) .. "[Your reply was not sent: " .. doubt ..
        ". Read the output above, then fix it or reply again.]"
    end
  end
  return r
end

local function string_field(about: string): Json.Value
  return { type = "string", description = about }
end

local function integer_field(about: string): Json.Value
  return { type = "integer", description = about }
end

local function schema(properties: {string: Json.Value}, required: {string}): Tools.Object
  local names: mut {Json.Value} = {}
  for _, r in ipairs(required) do
    names[#names + 1] = r
  end
  return { type = "object", properties = properties, required = Json.array(names) }
end

--- What sessions.db holds, as Host.history tells the model.
local KEPT_TABLES <const> = "Tables: sessions (id, cwd, started (Unix time), model, parent, archived, name); " ..
  "messages (session, seq, message: the API's JSON, at, text, role, kind); outputs (id, session, tool, input (JSON), " ..
  "text, is_error, at); changes (session, output, path, kind, lines); outputs_fts and messages_fts (session, seq), " ..
  "trigram FTS5 over the texts: outputs_fts MATCH '\"some text\"' (3 characters or more). ?1 is this session's id."

--- `text` without each bullet line (`- `) that starts with one of the comma-apart prefixes of `spec`, such as
--- `Host.sed,Json.read`, and the prefixes no bullet started with (a [`Tools.Dropped`]). An ablation of the run text for the evals
--- (eval/agent --drop sets COSMIC_RUN_TEXT_DROP): the bullet is gone at render time, with no template edit.
function Tools.without_bullets(text: string, spec: string): Tools.Dropped
  local prefixes: mut {string} = {}
  for prefix in spec:gmatch("[^,]+") do
    prefixes[#prefixes + 1] = prefix
  end
  local seen: mut {string: boolean} = {}
  local kept: mut {string} = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local dropped = false
    for _, prefix in ipairs(prefixes) do
      if line:sub(1, 2 + #prefix) == "- " .. prefix then
        dropped = true
        seen[prefix] = true
      end
    end
    if not dropped then kept[#kept + 1] = line end
  end
  local lost: mut {string} = {}
  for _, prefix in ipairs(prefixes) do
    if seen[prefix] == nil then lost[#lost + 1] = prefix end
  end
  return { text = table.concat(kept, "\n"), lost = lost }
end

--- The description of the run tool, with or without `commands`: its template, less the bullets COSMIC_RUN_TEXT_DROP
--- names, which only the evals set (a prefix that starts no bullet is said on standard error, so a typo is not read
--- as an ablation).
local function run_description(commands: boolean): string
  local text = RunText.render({ kb = RUN_BYTES // 1024, tables = KEPT_TABLES, commands = commands })
  local spec = Env.get("COSMIC_RUN_TEXT_DROP")
  if spec == nil or spec == "" then return text end
  local dropped = Tools.without_bullets(text, spec)
  -- Said once, against the full text: the text without commands lacks Host.bash, which a spec may name.
  if not commands then return dropped.text end
  for _, prefix in ipairs(dropped.lost) do
    local _, _ = Fs.put(Fs.stderr, "COSMIC_RUN_TEXT_DROP: no bullet of the run text starts with " .. prefix .. "\n")
  end
  return dropped.text
end

--- The run text where a snippet runs no program: it names no Host.bash. [`Tools.definitions`] shows it in place of
--- the full text, which [`Tools.all`] gives, where the session has no commands.
local RUN_WITHOUT_COMMANDS <const> = run_description(false)

--- The run text where a snippet may run programs (--commands), as run's description.
local RUN_TEXT <const> = run_description(true)

--- Every tool, in the order the system prompt lists them.
local ALL <const>: {Tools.Tool} = {
  {
    name = "run",
    snippet = "Run a checked cosmic program in place of many tool calls",
    guidelines = { "Each tool's output is kept in sessions.db: read a cut one with Host.output(id), " ..
        "or find what was seen before with Host.history, rather than running a command or fetching again." },
    -- The words are the text template run_text.tmpl (cosmic.template).
    description = RUN_TEXT,
    schema = schema({
      description = string_field("What this call does, in 5 to 10 words, active voice (\"List the Lua files " ..
          "under src\", \"Run the money tests\"): the person sees it as the run's title"),
      code = string_field("The cosmic program, as the body of a file"),
      timeout = integer_field("Seconds, " .. tostring(RUN_SECONDS) .. " by default, 0 for none; past it the " ..
          "worker ends"),
      output_bytes = integer_field("About the most bytes of output to show, " .. tostring(RUN_BYTES) ..
          " by default, 1024 to " .. tostring(RUN_MOST)),
      reply = string_field("Your whole reply to the person, as plain text, where the snippet finishes the task and " ..
          "you need not see its output first: if it runs to its end, the turn ends with this text and no request " ..
          "follows; with no code, it is sent as it is. Leave it out where what you say depends on what the snippet " ..
          "prints. It is held back where the tests or a rename the snippet ran did not pass, or the snippet failed"),
    }, { "description" }),
    run = run,
  },
}

--- Every tool, in the order the system prompt lists them: a new list,
--- yours to change.
---
---     for _, t in ipairs(Tools.all()) do print(t.name) end -- run
function Tools.all(): mut {Tools.Tool}
  local out: mut {Tools.Tool} = {}
  for _, t in ipairs(ALL) do
    out[#out + 1] = t
  end
  return out
end

--- What a call of `name`, which none of `tools` is, is answered: that no tool has the name, and the names of those
--- offered to the model, so its next call names one.
---
---     print(Tools.unknown(Tools.all(), "bash")) -- Tool bash not found: the tools are run
function Tools.unknown(tools: {Tools.Tool}, name: string): string
  local offered: mut {string} = {}
  for _, t in ipairs(tools) do
    if Tools.for_model(t) then offered[#offered + 1] = t.name end
  end
  if #offered == 0 then return "Tool " .. name .. " not found" end
  return "Tool " .. name .. " not found: the tools are " .. table.concat(offered, ", ")
end

--- What the first of `tools` named `name` answers for `input` in `context`; a name none of them has is an
--- error result that lists the names offered ([`Tools.unknown`]).
function Tools.dispatch(tools: {Tools.Tool}, name: string, input: Tools.Object, context: Tools.Context): Tools.Result
  local t = Tools.find(tools, name)
  if t == nil then return fail(Tools.unknown(tools, name)) end
  return t.run(input, context)
end

--- Runs the tool of [`Tools.all`] named `name` on `input` in `context`;
--- an unknown tool is an error result.
function Tools.run(name: string, input: Tools.Object, context: Tools.Context): Tools.Result
  return Tools.dispatch(ALL, name, input, context)
end

--- The tools of `tools` the model may call ([`Tools.for_model`]), as the Messages API takes them. The last is a cache breakpoint: the tools come first in a request, and
--- are the same in every session of a model with the same `commands` whatever its directory and prompt, so each session
--- reads them from the cache another wrote, where the project's instructions in the system prompt and the messages after them differ.
--- `commands` says whether a snippet may run programs: without it, run's description names no Host.bash.
function Tools.definitions(tools: {Tools.Tool}, commands?: boolean): Json.Value
  local out: mut {Json.Value} = {}
  local last: mut {string: Json.Value}? = nil
  for _, t in ipairs(tools) do
    if Tools.for_model(t) then
      -- Without commands a snippet runs no program, so run's description names no Host.bash.
      -- Only the stock text is swapped: a run tool given a description of its own keeps it.
      local description = if t.description == RUN_TEXT and commands ~= true then
        RUN_WITHOUT_COMMANDS else t.description end
      local def: mut {string: Json.Value} = { name = t.name, description = description, input_schema = t.schema }
      out[#out + 1] = def
      last = def
    end
  end
  if last ~= nil then last["cache_control"] = { type = "ephemeral" } end
  return Json.array(out)
end

return Tools
