--- The agent's side of the calls a snippet makes of it ([`cosmic.agent.calls`]): what answers each call of the call
--- table, by the part that serves it (history, cosmic, git, github, sessions, accounts, terminals, mcp), plus `use`, a
--- tool code may call ([`Host.use`]), and `answer` ([`Host.reply`]). Each call is asked of the session's guard first
--- and given to its amend after ([`Tools.Context`]). The snippet's side is [`cosmic.agent.host`].

local AgentMcp = require("cosmic.agent.mcp")
local AgentGithub = require("cosmic.agent.github")
local Calls = require("cosmic.agent.calls")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Git = require("cosmic.git")
local Json = require("cosmic.json")
local Sandbox = require("cosmic.sandbox")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local type Tools = require("cosmic.agent.tool_types")
local Worker = require("cosmic.agent.worker")

local record Served
end

--- The first of `tools` named `name`, or nil.
function Served.find(tools: {Tools.Tool}, name: string): Tools.Tool?
  for _, t in ipairs(tools) do
    if t.name == name then return t end
  end
  return nil
end

--- Whether code, a snippet of run, may call `t` ([`Tools.Callers`]).
function Served.for_code(t: Tools.Tool): boolean
  return t.callers == "code" or t.callers == "both"
end

--- The values `statement` runs with for a history query: `?1` is
--- `session`, where there is one, and any other parameter is NULL.
local function session_values(statement: Sqlite.Statement, session?: integer): {Sqlite.Param}
  local values: mut {Sqlite.Param} = {}
  for index = 1, statement:parameters() do
    values[index] = if index == 1 and session ~= nil then session else Sqlite.NULL end
  end
  return values
end

--- The sessions database of `context`, opened again read-only, so a query cannot change what is kept; or why it is not.
local function reader_of(context: Tools.Context, limit_ns?: integer): (Sqlite.Handle) | (nil, string)
  local db = context.db
  if db == nil then return nil, "no sessions are kept here" end
  local files, files_why = db:rows("SELECT file FROM pragma_database_list WHERE name = 'main'")
  if files == nil then return nil, tostring(files_why) end
  local main = files[1]
  local file = if main ~= nil then main:text(1) else "" end
  if file == "" then return nil, "the sessions database has no file to read" end
  -- Held to queries: a read-only open holds for the main database alone, where ATTACH, VACUUM INTO and a temp table
  -- would still write.
  local reader, open_why = Sqlite.open(file, { reads_only = true })
  if reader == nil then return nil, tostring(open_why) end
  -- A query that runs past its time, or one Ctrl-C stops (the turn holds a guard), fails rather than hold the agent.
  reader:time_limit(limit_ns)
  return reader
end

--- The most bytes of the JSON of the rows a snippet's history call gets: well within the line of 1MB the
--- worker's response line may be, should the snippet return them.
local MAX_REPLY <const> = 512 * 1024

--- The rows of `query` on `db`, each an object of its columns, for a snippet's history call; `?1` is `session`. It stops
--- between rows once `over` is true: the snippet's time ran out, or the user stopped the turn; a step that runs past
--- the time `db` was given, or that Ctrl-C stops, fails ([`Sqlite.Handle.time_limit`]).
local function objects_of(db: Sqlite.Handle, query: string, session: integer?, over: function(): boolean):
    (Json.Value) | (nil, Failure)
  local statement, why = db:prepare(query)
  if statement == nil then return nil, why end
  local names: mut {string} = {}
  for _, name in ipairs(statement:names()) do
    names[#names + 1] = String.as_utf8(name)
  end
  local found, query_why = statement:query(session_values(statement, session))
  if found == nil then
    statement:close()
    return nil, query_why
  end
  local rows: mut {Json.Value} = {}
  local bytes = 2
  local function refused(trouble: string): (nil, Failure)
    local _, _ = found:close()
    statement:close()
    return nil, Failure.new(trouble)
  end
  local function too_many(): (nil, Failure)
    return refused("the rows are more than the " .. String.counted(MAX_REPLY, "byte") .. " of JSON a reply holds, " ..
        "after " .. String.counted(#rows, "row") .. ": narrow the query (LIMIT/OFFSET for rows, " ..
        "substr(text, start, length) for a long text)")
  end
  while true do
    if over() then
      return refused("the snippet's time ran out, or the turn was stopped, as the query ran")
    end
    local cells, step_why = found:read()
    if cells == nil then
      if step_why ~= nil then return refused(tostring(step_why)) end
      break
    end
    local row: mut {string: Json.Value} = {}
    for i, name in ipairs(names) do
      local kind = cells:kind(i)
      if kind == "null" then
        row[name] = Json.null
      elseif kind == "integer" then
        row[name] = cells:integer(i)
      elseif kind == "number" then
        local x = cells:number(i)
        if x ~= x or x == math.huge or x == -math.huge then
          return refused("column " .. Json.quote(name) .. " is " .. tostring(x) .. ", which JSON holds no number " ..
              "for: CAST it AS TEXT, or test it in the query")
        end
        row[name] = x
      else
        local cell = cells:bytes(i)
        if #cell > MAX_REPLY then return too_many() end
        row[name] = String.as_utf8(cell)
      end
    end
    local text, encode_why = Json.encode(row)
    if text == nil then return refused(tostring(encode_why)) end
    bytes = bytes + #text + 1
    if bytes > MAX_REPLY then return too_many() end
    rows[#rows + 1] = row
  end
  statement:close()
  return Json.array(rows)
end

--- The verbs of cosmic a snippet may run ([`Host.uses`], [`Host.test`]), with commands or without.
local VERBS <const>: {string: boolean} = { uses = true, test = true, build = true, fix = true }

--- What `cosmic <verb> <args>` did, run for a snippet of `context` ([`Worker.program`]): in the session's directory,
--- under its policy, with no program runnable but this one, for the time the snippet has left; as Host.Ran.
local function ran_cosmic(context: Tools.Context, a: Calls.Args, budget: Worker.Budget): (Json.Value) | (nil, Failure)
  local verb = Calls.text(a, "verb")
  if VERBS[verb] ~= true then
    return nil, Failure.new("the call names no verb a snippet may run: uses, test, fix or build")
  end
  local words: mut {string} = { verb }
  for _, word in ipairs(Calls.strings(a, "args")) do
    if verb == "build" then return nil, Failure.new("cosmic build takes no arguments here") end
    -- A word is a name or a path in the tree, not a flag nor a path out of it.
    local flag = #words == 1 and ((verb == "uses" and word == "--unused") or (verb == "fix" and word == "--rename"))
    if (not flag and word:sub(1, 1) == "-") or word:sub(1, 1) == "/" or word == ".." or word:find("^%.%./") ~= nil or
        word:find("/%.%./") ~= nil or word:find("/%.%.$") ~= nil then
      return nil, Failure.new("cosmic " .. verb .. ": " .. word .. " is no name or path in the tree")
    end
    words[#words + 1] = word
  end
  if verb == "fix" and not (#words == 3 and words[2] == "--rename") then
    return nil, Failure.new("cosmic fix runs here only as fix --rename Old=new (Host.rename)")
  end
  local set = context.worker
  if set == nil then return nil, Failure.new("no worker runs snippets here") end
  local res, why = Worker.program(set, words, context.cwd, context.policy, budget.left())
  if res == nil then return nil, Failure.new("cosmic " .. verb .. ": " .. tostring(why)) end
  local out: mut {string: Json.Value} = { output = String.as_utf8(res.stdout or ""), cut = res.truncated, ok = res.ok,
    timed_out = res.timed_out }
  local code, signal = res.code, res.signal
  if code ~= nil then out["code"] = code end
  if signal ~= nil then out["signal"] = signal end
  if not res.ok and (verb == "test" or verb == "fix") then
    context.doubt = "cosmic " .. verb .. " did not pass"
  end
  return out
end

--- Why the policy of `context` refuses the call `name`, which changes the repository or what it is shared as: it
--- lets the snippet read the working directory alone (--sandbox read). Nil where it lets it write.
local function read_alone(context: Tools.Context, name: string): Failure?
  local policy = context.policy
  if policy == nil then return nil end
  local writes, _ = Sandbox.allows(policy, context.cwd, "w")
  if writes then return nil end
  return Failure.new(name .. ": the sandbox lets this session read the working directory alone")
end

--- What `git.add`, `git.commit`, `git.branch`, `git.merge` or `git.rebase` does, for a snippet of `context`, in the
--- agent's own process, on `repo`: the snippet's policy holds the repository to read alone (cosmic.agent.policy), so
--- that no hook or filter is written there, and the agent writes for it what cosmic.git writes, running no git program.
local function git_handlers(repo: Git.Repo): {string: Calls.Handler}
  --- `a`'s revision, else HEAD's branch's on the origin, merged or rebased onto by `name`.
  local function onto_of(name: string, a: Calls.Args): (string) | (nil, Failure)
    local rev = Calls.maybe_text(a, "rev")
    if rev ~= nil then return rev end
    local ref, rtrouble = repo:head_ref()
    if ref == nil then return nil, rtrouble end
    if ref == false or ref:sub(1, 11) ~= "refs/heads/" then
      return nil, Failure.new(name .. ": HEAD is on no branch, so name the commit to take in")
    end
    return "refs/remotes/origin/" .. ref:sub(12)
  end
  return {
    ["git.add"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local added, why = repo:add(Calls.strings(a, "paths"))
      if added == nil then return nil, why end
      return true
    end,
    ["git.branch"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local made, why = repo:branch(Calls.text(a, "name"))
      if made == nil then return nil, why end
      return true
    end,
    ["git.merge"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local onto, why = onto_of("git.merge", a)
      if onto == nil then return nil, why end
      local oid, second = repo:merge(onto)
      if oid == nil or not (second is string) then return nil, second end
      return { oid = oid, result = second, onto = onto }
    end,
    ["git.rebase"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local onto, why = onto_of("git.rebase", a)
      if onto == nil then return nil, why end
      local oid, second = repo:rebase(onto)
      if oid == nil or not (second is string) then return nil, second end
      return { oid = oid, result = second, onto = onto }
    end,
    ["git.commit"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local oid, why = repo:commit({ message = Calls.text(a, "message") })
      if oid == nil then return nil, why end
      return oid
    end,
  }
end

--- What `git.push`, `github.pr`, `git.fetch`, `git.pull`, `github.comment`, `github.comments` or `github.pr_state`
--- does, for a snippet, in the agent's own process, which alone holds the GitHub credential `forge`, on `repo`: the
--- branch pushed and its commit, the pull request's number and page, the branch fetched (and HEAD moved to it), a
--- comment made, the comments, or how a pull request stands.
local function github_handlers(forge: AgentGithub.Forge, repo: Git.Repo): {string: Calls.Handler}
  local function fetching(fetch: function(AgentGithub.Forge, Git.Repo, string?): (AgentGithub.Fetched) | (nil, Failure)):
      Calls.Handler
    return function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local got, why = fetch(forge, repo, Calls.maybe_text(a, "branch"))
      if got == nil then return nil, why end
      return { branch = got.branch, oid = got.oid, objects = got.objects }
    end
  end
  return {
    ["git.fetch"] = fetching(AgentGithub.fetch),
    ["git.pull"] = fetching(AgentGithub.fast_forward),
    ["github.pr_state"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local state, why = AgentGithub.pull_state(forge, repo, Calls.integer(a, "number")!)
      if state == nil then return nil, why end
      local checks: mut {Json.Value} = {}
      for _, c in ipairs(state.checks or {}) do
        local check: mut {string: Json.Value} = { name = c.name, status = c.status }
        if c.conclusion ~= nil then check["conclusion"] = c.conclusion end
        checks[#checks + 1] = check
      end
      local out: mut {string: Json.Value} = { number = state.number, title = state.title, state = state.state,
        draft = state.draft, merged = state.merged, head = state.head, head_sha = state.head_sha, base = state.base,
        url = state.url, checks = Json.array(checks) }
      if state.mergeable ~= nil then out["mergeable"] = state.mergeable end
      if state.checks_why ~= nil then out["checks_why"] = state.checks_why end
      return out
    end,
    ["github.comments"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local listed, why = AgentGithub.comments(forge, repo, Calls.integer(a, "number")!)
      if listed == nil then return nil, why end
      local out: mut {Json.Value} = {}
      for _, c in ipairs(listed) do
        out[#out + 1] = { id = c.id, author = c.author, body = c.body, created_at = c.created_at, url = c.url }
      end
      return Json.array(out)
    end,
    ["github.comment"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local made, why = AgentGithub.comment(forge, repo, Calls.integer(a, "number")!, Calls.text(a, "body"))
      if made == nil then return nil, why end
      return { id = made.id, url = made.url }
    end,
    ["git.push"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local pushed, why = AgentGithub.push(forge, repo, Calls.text(a, "branch"))
      if pushed == nil then return nil, why end
      return { branch = pushed.branch, oid = pushed.oid }
    end,
    ["github.pr"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      local pull, why = AgentGithub.pull(forge, repo, { branch = Calls.text(a, "branch"), title = Calls.text(a, "title"),
        body = Calls.maybe_text(a, "body"), base = Calls.maybe_text(a, "base"), draft = Calls.boolean(a, "draft") })
      if pull == nil then return nil, why end
      return { number = pull.number, url = pull.url }
    end,
  }
end

--- The calls that only read GitHub, which a session that reads its working directory alone may make.
local READS_GITHUB <const>: {string: boolean} = { ["github.comments"] = true, ["github.pr_state"] = true }

--- What serves a git or GitHub call `name` with `given` for a snippet of `context`: refused where the policy does not
--- let the snippet write the working directory (--sandbox read), unless it only reads GitHub, and a GitHub call where
--- no credential is set.
local function served_repo(context: Tools.Context, a: Calls.Args): (Json.Value) | (nil, Failure)
  local name = a.call.name
  local forge = context.github
  local github = a.call.part == "github"
  if github and forge == nil then
    return nil, Failure.new(name .. ": no GitHub credential is set: the agent's user sets GITHUB_TOKEN, or " ..
        "GITHUB_APP_CLIENT_ID and GITHUB_APP_KEY_FILE")
  end
  if READS_GITHUB[name] ~= true then
    local read_only = read_alone(context, name)
    if read_only ~= nil then return nil, read_only end
  end
  local repo, open_why = Git.open(context.cwd)
  if repo == nil then return nil, open_why end
  local handlers = if github and forge ~= nil then github_handlers(forge, repo) else git_handlers(repo) end
  local handler = handlers[name]
  if handler == nil then
    return nil, Failure.new("the agent serves no call " .. Json.quote(name) .. " here")
  end
  return handler(a)
end

--- The refusal of a call the agent does not serve, naming every call it does, `also` after them.
local function unserved(name: string, also: {string}): Failure
  local names: mut {string} = {}
  for _, call in ipairs(Calls.ALL) do
    names[#names + 1] = call.name
  end
  for _, more in ipairs(also) do
    names[#names + 1] = more
  end
  local last = table.remove(names)
  return Failure.new("the agent serves no call " .. Json.quote(String.as_utf8(name)) .. ": it serves " ..
      table.concat(names, ", ") .. " and " .. tostring(last))
end

--- Why `text`, the answer of `what`, is refused: more than the [`MAX_REPLY`] bytes a reply holds. Nil where it fits.
local function too_big(what: string, text: string): Failure?
  if #text <= MAX_REPLY then return nil end
  return Failure.new(what .. " is " .. String.counted(#text, "byte") .. ", more than the " ..
      String.counted(MAX_REPLY, "byte") .. " a reply holds")
end

--- Why `context`'s guard blocks the call `name` with `input`, a raise of it too; nil where it lets it run.
local function blocked(context: Tools.Context, name: string, input: Tools.Object): Failure?
  local guard = context.guard
  if guard == nil then return nil end
  local guard_ran, reason = pcall(guard, name, input)
  if not guard_ran then
    return Failure.new("Blocked: the agent's before hook failed: " .. tostring(reason))
  end
  if reason ~= nil then return Failure.new("Blocked: " .. tostring(reason)) end
  return nil
end

--- What serves the calls of one part of the agent ([`Calls.Call`] `part`) for a snippet of `context`, given checked
--- arguments.
local type Part = function(context: Tools.Context, a: Calls.Args, budget: Worker.Budget): (Json.Value) | (nil, Failure)

--- A part the program that runs the agent serves through `context`'s `field` ([`Tools.Context`]), refused with `why`
--- where it gives none.
local function given_by(field: function(Tools.Context): (function(string, {string: Json.Value}): (Json.Value) | (nil, Failure))?,
                        why: string): Part
  return function(context: Tools.Context, a: Calls.Args, _: Worker.Budget): (Json.Value) | (nil, Failure)
    local serve = field(context)
    if serve == nil then return nil, Failure.new(a.call.name .. ": " .. why) end
    return serve(a.call.name, a.given)
  end
end

--- Each part of the agent, by its name in the call table: history, a read-only query of sessions.db; cosmic, a verb
--- run for the snippet; git and GitHub on the working directory's repository; sessions, accounts and terminals, which
--- the program that runs the agent gives; and the MCP servers.
local PARTS <const>: {string: Part} = {
  history = function(context: Tools.Context, a: Calls.Args, budget: Worker.Budget): (Json.Value) | (nil, Failure)
    local reader, open_why = reader_of(context, budget.left())
    if reader == nil then return nil, Failure.new(open_why) end
    local rows, why = objects_of(reader, Calls.text(a, "query"), context.session, budget.over)
    local _, _ = reader:close()
    if rows == nil then return nil, why end
    return rows
  end,
  cosmic = ran_cosmic,
  git = function(context: Tools.Context, a: Calls.Args, _: Worker.Budget): (Json.Value) | (nil, Failure)
    return served_repo(context, a)
  end,
  github = function(context: Tools.Context, a: Calls.Args, _: Worker.Budget): (Json.Value) | (nil, Failure)
    return served_repo(context, a)
  end,
  sessions = given_by(function(c: Tools.Context): (function(string, {string: Json.Value}): (Json.Value) | (nil, Failure))?
    return c.sessions
  end, "this session is of no tree of sessions: only serve's are"),
  accounts = given_by(function(c: Tools.Context): (function(string, {string: Json.Value}): (Json.Value) | (nil, Failure))?
    return c.accounts
  end, "this agent reads no provider's account"),
  terminals = function(context: Tools.Context, a: Calls.Args, _: Worker.Budget): (Json.Value) | (nil, Failure)
    local terminals = context.terminals
    if terminals == nil then
      return nil, Failure.new(a.call.name .. ": no frontend gives this chat terminals")
    end
    return terminals(a.call.name, a.given, context.stopped)
  end,
  mcp = function(context: Tools.Context, a: Calls.Args, _: Worker.Budget): (Json.Value) | (nil, Failure)
    local set = context.mcp
    if a.call.name == "mcp.servers" then
      if set == nil then return Json.array({}) end
      return AgentMcp.listed(set)
    end
    if set == nil then
      return nil, Failure.new("no MCP server is configured: see `cosmic help agent`")
    end
    local server = Calls.text(a, "server")
    local answer: Json.Value
    if a.call.name == "mcp.tools" then
      local tools, why = AgentMcp.tools(set, server)
      if tools == nil then return nil, why end
      answer = tools
    else
      local result, why = AgentMcp.call(set, server, Calls.text(a, "tool"), Calls.object(a, "arguments") or {})
      if result == nil then return nil, why end
      answer = result
    end
    local text, encode_why = Json.encode(answer)
    if text == nil then
      return nil, Failure.new("the answer is no JSON: " .. tostring(encode_why))
    end
    local big = too_big("the answer, as JSON,", text)
    if big ~= nil then return nil, big end
    return answer
  end,
}

--- What serves the calls of the call table a snippet of `context` makes, as they come, with no guard: each call's
--- arguments are checked against the table before its part serves it.
local function served_unguarded(context: Tools.Context): Worker.Serve
  return function(name: string, args: Json.Value, budget: Worker.Budget): (Json.Value) | (nil, Failure)
    local c = Calls.find(name)
    local part = if c ~= nil then PARTS[c.part] else nil end
    if part == nil then return nil, unserved(name, { "use" }) end
    local fields, _ = Json.to_object(args)
    local a, bad = Calls.check(name, fields or {})
    if a == nil then return nil, bad end
    return part(context, a, budget)
  end
end

--- What `context`'s amend makes of the host call `name` with `given`, whose result is `result`: the value the
--- snippet reads, or nil and why. An amend that raises, or returns no text, makes the call fail.
local function amended(context: Tools.Context, name: string, given: Tools.Object, result: Tools.Result):
    (Json.Value) | (nil, Failure)
  local amend = context.amend
  if amend == nil then return nil, Failure.new("no amend") end
  local amend_ran, made = pcall(amend, name, given, result)
  if not amend_ran then
    return nil, Failure.new("the agent's after hook failed: " .. tostring(made))
  end
  local text = made.text
  if not (text is string) then
    return nil, Failure.new("the agent's after hook answered no text")
  end
  if made.is_error then return nil, Failure.new(text) end
  local big = too_big("the after hook's answer", text)
  if big ~= nil then return nil, big end
  local value, _ = Json.decode(text, { null_value = Json.null })
  if value == nil then return text end
  return value
end

--- What a tool code may call ([`Served.for_code`]) returns to a snippet of `context` that calls it with `args`,
--- `{name, input}` ([`Host.use`]): its text, or its error result as a failure. The call is asked of the guard first,
--- and given to the amend after, by the tool's own name, as the model's calls of it are.
local function used(context: Tools.Context, args: Json.Value, budget: Worker.Budget): (Json.Value) | (nil, Failure)
  local fields, _ = Json.to_object(args)
  local given: {string: Json.Value} = fields or {}
  local named = given["name"]
  if not (named is string) then return nil, Failure.new("the call names no tool") end
  local t = Served.find(context.tools or {}, named)
  -- A host call's name is the host call's: a hook told it could not tell the two apart.
  if t ~= nil and Served.for_code(t) and Calls.find(named) ~= nil then
    return nil, Failure.new("the tool " .. named .. " has the name of a host call, so code cannot call it by Host.use")
  end
  if t == nil or not Served.for_code(t) then
    local callable: mut {string} = {}
    for _, other in ipairs(context.tools or {}) do
      if Served.for_code(other) then callable[#callable + 1] = other.name end
    end
    return nil, Failure.new("no tool " .. Json.quote(String.as_utf8(named)) .. " is one code may call; " ..
        (if #callable == 0 then "none is" else "these are: " .. table.concat(callable, ", ") end))
  end
  local none: {string: Json.Value} = {}
  local stated = given["input"]
  local input, _ = Json.to_object(if stated == nil then none else stated end)
  if input == nil then return nil, Failure.new("the call's input is no object") end
  local block = blocked(context, named, input)
  if block ~= nil then return nil, block end
  -- The tool runs in the agent, outside the snippet's sandbox, held to the snippet's time, with no worker: the
  -- snippet that called it holds the worker until it returns.
  local left = budget.left()
  local deadline = context.deadline_ns
  if left ~= nil then
    local by_snippet = Clock.monotonic_ns() + left
    if deadline == nil or by_snippet < deadline then deadline = by_snippet end
  end
  local scoped: Tools.Context = { ...context, stopped = budget.over, deadline_ns = deadline, worker = nil }
  local tool_ran, answered = pcall(t.run, input, scoped)
  local result: Tools.Result = if tool_ran then answered else
    { text = "the tool " .. named .. " failed: " .. tostring(answered), is_error = true } end
  local amend = context.amend
  if amend ~= nil then
    local amend_ran, made = pcall(amend, named, input, result)
    if not amend_ran then
      return nil, Failure.new("the agent's after hook failed: " .. tostring(made))
    end
    if not (made.text is string) then
      return nil, Failure.new("the agent's after hook answered no text")
    end
    result = made
  end
  if result.is_error then return nil, Failure.new(result.text) end
  local big = too_big("the tool's answer", result.text)
  if big ~= nil then return nil, big end
  return result.text
end

--- What serves the calls a snippet of `context` makes of the agent (history, a read-only query of sessions.db,
--- git.add, git.commit, git.branch, git.merge, git.rebase, git.push, github.pr, mcp.servers, mcp.tools, mcp.call, and use, a
--- tool's call by [`Host.use`]), each asked of its guard first and given to its amend after, failed or not; use by the
--- tool's own name. A call of no other name is refused before either is asked.
function Served.of(context: Tools.Context): Worker.Serve
  local answer_of = served_unguarded(context)
  return function(name: string, args: Json.Value, budget: Worker.Budget): (Json.Value) | (nil, Failure)
    if name == "use" then return used(context, args, budget) end
    if name == "answer" then
      local fields, _ = Json.to_object(args)
      local text = fields and fields["text"]
      if not (text is string) or text:match("^%s*$") ~= nil then
        return nil, Failure.new("the answer is blank: give the reply's text")
      end
      context.answered = text
      return true
    end
    if Calls.find(name) == nil then return nil, unserved(name, { "use", "answer" }) end
    local fields, _ = Json.to_object(args)
    local given: {string: Json.Value} = fields or {}
    local block = blocked(context, name, given)
    if block ~= nil then return nil, block end
    local answer, why = answer_of(name, args, budget)
    if context.amend == nil then
      if answer == nil then return nil, why end
      return answer
    end
    if answer == nil then
      return amended(context, name, given, { text = tostring(why), is_error = true })
    end
    local text, encode_why = Json.encode(answer)
    if text == nil then
      return nil, Failure.new("the answer is no JSON: " .. tostring(encode_why))
    end
    return amended(context, name, given, { text = text, is_error = false })
  end
end

return Served
