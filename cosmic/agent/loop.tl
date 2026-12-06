--- One session's turns: the loop of requests and tool calls, stopping, budgets, prompt and resume, and the
--- session [`cosmic.agent`] makes.

local type AgentGithub = require("cosmic.agent.github")
local AgentMcp = require("cosmic.agent.mcp")
local Anthropic = require("cosmic.agent.anthropic")
local Audio = require("cosmic.agent.audio")
local Auth = require("cosmic.agent.auth")
local Clock = require("cosmic.clock")
local type Failure = require("cosmic.failure")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Prompt = require("cosmic.agent.prompt")
local Provider = require("cosmic.agent.provider")
local Request = require("cosmic.agent.request")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Tools = require("cosmic.agent.tools")
local Types = require("cosmic.agent.types")
local Worker = require("cosmic.agent.worker")

local record Loop
end

local told = Request.told
local tell = Request.tell
local held_policy = Request.held_policy
local code_paths = Request.code_paths
local blocked = Request.blocked
local afterward = Request.afterward
local add = Request.add
local mark = Request.mark
local settle = Request.settle
local keep_call = Request.keep_call
local request_of = Request.request_of
local call = Request.call
local keep_request = Request.keep_request
local warm = Request.warm
local title = Request.title
local summary = Request.summary

--- How often a turn is started again before resume gives up on it.
local RESTARTS <const> = 5
--- Why a turn ended, where the user stopped it.
local STOPPED <const> = "stopped by the user"

--- Whether the user stopped the turn, by `s.stopping`.
local function stopped(s: Types.Session): boolean
  local asked = s.stopping
  return asked ~= nil and asked()
end

--- What the user sent meanwhile, by `s.steering`, less blank lines: none
--- where nothing asks.
local function steering(s: Types.Session): {string}
  local asked = s.steering
  if asked == nil then return {} end
  local out: mut {string} = {}
  for _, t in ipairs(asked()) do
    if not t:match("^%s*$") then out[#out + 1] = t end
  end
  return out
end

--- Ends the turn for good, so it is not resumed: `ok` and `why`.
local function finish(s: Types.Session, ok: boolean, why: string): boolean, string
  local _, _ = mark(s, s.restarts, true)
  if not ok then return false, why end
  return true, ""
end

--- Ends the turn as the user stopped it.
local function stop(s: Types.Session): boolean, string
  s.stopped = true
  return finish(s, false, STOPPED)
end

--- What a turn spent so far, against [`Agent.Budget`].
local record Spent
  mut tokens: integer
  mut cost: number
  mut turns: integer
  started: integer
end

--- Adds request `r` to `spent`.
local function spend(spent: Spent, r: Sessions.Request)
  spent.turns = spent.turns + 1
  -- What is new to each request: a cache read counts the whole prefix
  -- again each time, which the cost weighs at its price.
  spent.tokens = spent.tokens + (r.input_tokens or 0) + (r.output_tokens or 0) + (r.cache_write_5m or 0) +
    (r.cache_write_1h or 0)
  spent.cost = spent.cost + (r.cost or 0)
end

--- Why `s`'s turn may go no further, having spent `spent`: nil where
--- each limit of its budget is still ahead.
local function spent_why(s: Types.Session, spent: Spent): string?
  local b = s.budget
  if b == nil then return nil end
  local limit = b.tokens
  if limit ~= nil and spent.tokens >= limit then
    return Types.BUDGET_SPENT .. ": " .. String.counted(spent.tokens, "token") .. ", of " .. tostring(limit)
  end
  local most = b.cost
  if most ~= nil and spent.cost >= most then
    return Types.BUDGET_SPENT .. ": " .. string.format("$%.4f, of $%.4f", spent.cost, most)
  end
  local turns = b.turns
  if turns ~= nil and spent.turns >= turns then
    return Types.BUDGET_SPENT .. ": " .. String.counted(spent.turns, "request") .. ", of " .. tostring(turns)
  end
  local seconds = b.seconds
  local took = (Clock.monotonic_ns() - spent.started) / 1e9
  if seconds ~= nil and took >= seconds then
    return Types.BUDGET_SPENT .. ": " .. string.format("%.1f s, of %g s", took, seconds)
  end
  return nil
end

--- `usd` as the budget notes show it: cents, or tenths of a cent below a dime.
local function dollars(usd: number): string
  return string.format(if usd ~= 0 and usd < 0.1 then "$%.4f" else "$%.2f" end, usd)
end

--- The limits of budget `b`, each with what `spent` used of it where given: "2 of 6 requests, $0.04 of $0.25".
local function budget_text(b: Types.Budget, spent?: Spent): string
  local parts: mut {string} = {}
  local function put(used: string?, most: string)
    parts[#parts + 1] = if used ~= nil then used .. " of " .. most else most end
  end
  local tokens, cost, turns, seconds = b.tokens, b.cost, b.turns, b.seconds
  if turns ~= nil then
    put(if spent ~= nil then tostring(spent.turns) else nil end, String.counted(turns, "request"))
  end
  if tokens ~= nil then
    put(if spent ~= nil then tostring(spent.tokens) else nil end, String.counted(tokens, "token"))
  end
  if cost ~= nil then
    put(if spent ~= nil then dollars(spent.cost) else nil end, dollars(cost))
  end
  if seconds ~= nil then
    local took = if spent ~= nil then string.format("%.0f s", (Clock.monotonic_ns() - spent.started) / 1e9) else nil end
    put(took, string.format("%g s", seconds))
  end
  return table.concat(parts, ", ")
end

--- What the model reads at the start of a turn with budget `b`, so it plans to finish within it.
local function budget_note(b: Types.Budget): string
  return "This turn's budget: " .. budget_text(b) .. ". The turn ends when the first of these is spent, " ..
    "so plan to finish within it."
end

--- What the model reads with its tool results once `s`'s turn has spent most of a limit (the next request may be
--- the last), else nil.
local function nearly_spent(s: Types.Session, spent: Spent): string?
  local b = s.budget
  if b == nil then return nil end
  local near = false
  local function over(used: number, most?: number)
    if most ~= nil and used >= 0.75 * most then near = true end
  end
  local turns = b.turns
  if turns ~= nil and spent.turns + 1 >= turns then near = true end
  over(spent.tokens, b.tokens)
  over(spent.cost, b.cost)
  over((Clock.monotonic_ns() - spent.started) / 1e9, b.seconds)
  if not near then return nil end
  return "Budget: spent " .. budget_text(b, spent) .. ". The next reply may be the last: finish now with what " ..
    "you have."
end

--- Lays out the code of each run call in `content` (a reply's blocks) by `s.layout`, in place, before the reply is
--- kept, as a copy of `content`: what is kept, shown and run is then the same code. Code the layout refuses stays as
--- it was.
local function lay_out_runs(s: Types.Session, content?: {Json.Value}): {Json.Value}?
  local layout = s.layout
  if layout == nil or content == nil then return content end
  local out: mut {Json.Value} = {}
  for _, item in ipairs(content) do
    local block, _ = Json.to_object(item)
    local input, _ = Json.to_object(block and block["input"])
    local code = input and input["code"]
    local laid: string? = nil
    if block ~= nil and block["type"] == "tool_use" and block["name"] == "run" and code is string then
      local ok, got = pcall(layout, code)
      if ok and got is string and got ~= "" and got ~= code then laid = got end
    end
    if block ~= nil and input ~= nil and laid ~= nil then
      local given: mut {string: Json.Value} = {}
      for k, v in pairs(input) do
        given[k] = v
      end
      given["code"] = laid
      local copy: mut {string: Json.Value} = {}
      for k, v in pairs(block) do
        copy[k] = v
      end
      copy["input"] = given
      out[#out + 1] = copy
    else
      out[#out + 1] = item
    end
  end
  return out
end

--- Runs the loop from where `s` is, until the model ends its turn, or
--- its budget is spent.
local function loop(s: Types.Session): boolean, string
  local spent: Spent = { tokens = 0, cost = 0.0, turns = 0, started = Clock.monotonic_ns() }
  local budget = s.budget
  local most_seconds = if budget ~= nil then budget.seconds else nil end
  local deadline = if most_seconds ~= nil then spent.started + math.floor(most_seconds * 1e9) else nil end
  while true do
    if stopped(s) then return stop(s) end
    local over = spent_why(s, spent)
    if over ~= nil then
      s.spent = true
      return finish(s, false, over)
    end
    local request = request_of(s)
    local reply, why = call(s, request)
    spend(spent, request)
    if reply == nil then
      local _, _ = keep_request(s, request)
      if stopped(s) then
        -- The words the person saw before the stop stay, the model's reply as far as it went.
        local cut = s.cut
        s.cut = nil
        if cut ~= nil and not cut:match("^%s*$") then
          local _, _ = add(s, { role = "assistant", content = Json.array({ { type = "text", text = cut } }) })
        end
        return stop(s)
      end
      return false, why
    end
    local reply_content, _ = Json.to_array(reply["content"])
    local content = lay_out_runs(s, reply_content)
    local said = Json.array(content or {})
    -- An empty reply is no turn: the API takes no empty assistant message back.
    if #said > 0 then
      local added, add_why = add(s, { role = "assistant", content = said })
      if not added then
        local _, _ = keep_request(s, request)
        return false, add_why
      end
      request.seq = #s.messages
    end
    -- What a request used is worth keeping, but not worth the turn: the turn goes on without it.
    local _, _ = keep_request(s, request)
    local results: mut {Json.Value} = {}
    local sent: mut {string} = {}
    local halted, failed = false, ""
    -- Why the budget halted the turn, where it did rather than the user.
    local spent_reason: string? = nil
    local calls = false
    -- What a snippet gave by Host.reply: the turn ends with it as the model's reply.
    local reply_given: string? = nil
    for _, item in ipairs(content or {}) do
      local block, _ = Json.to_object(item)
      if block ~= nil and block["type"] == "tool_use" then calls = true end
    end
    for _, item in ipairs(content or {}) do
      local block, _ = Json.to_object(item)
      local kind = block and block["type"]
      local said_text = block and block["text"]
      local name = block and block["name"]
      if kind == "text" and said_text is string then
        tell(s, { kind = "text", text = said_text, calls = calls })
      elseif block ~= nil and kind == "tool_use" then
        local id = block["id"]
        local call_id = if id is string then id else "" end
        if not halted and failed == "" then
          if stopped(s) then
            halted = true
          else
            spent_reason = spent_why(s, spent)
            halted = spent_reason ~= nil
          end
        end
        if #sent == 0 and not halted and failed == "" then
          for _, t in ipairs(steering(s)) do
            sent[#sent + 1] = t
          end
        end
        if halted or failed ~= "" or #sent > 0 or reply_given ~= nil then
          -- Given results all the same: the API takes no tool call left without its result.
          local why_not = if halted and spent_reason ~= nil then "Stopped: " .. spent_reason .. "."
            elseif halted then "Stopped: the user stopped the turn." elseif failed ~= "" then
            "Not run: the agent could not keep what came before." elseif #sent > 0 then
            "Skipped: the user sent a message instead." else "Skipped: a snippet before it gave the answer." end
          results[#results + 1] = { type = "tool_result", tool_use_id = call_id, content = why_not, is_error = true }
        else
          local called = if name is string then name else "?" end
          local input, _ = Json.to_object(block["input"])
          local given = input or {}
          tell(s, { kind = "tool", name = called, input = given })
          -- A tool that runs past the turn's time is stopped as the user stops one.
          local asking = function(): boolean return stopped(s) or spent_why(s, spent) ~= nil end
          -- A tool for code alone is not the model's to call: it is not offered, so it is not found.
          local listed = Tools.find(s.tools, called)
          local tool = if listed ~= nil and Tools.for_model(listed) then listed else nil end
          local paths = tool and tool.paths
          local touched: {Tools.Touch} = {}
          local reason: string? = nil
          if paths ~= nil and (s.before ~= nil or s.after ~= nil) then
            local ran, found = pcall(paths, given, s.cwd)
            if ran then touched = found else reason = "the tool's paths failed: " .. told(found) end
          end
          local asked_call: Types.Call = { name = called, input = given, caller = "model", cwd = s.cwd, id = s.id,
            paths = touched, stopped = asking }
          local result: Tools.Result
          local policy, unjoined = held_policy(s)
          if reason == nil and unjoined ~= "" then reason = unjoined end
          if reason == nil and tool ~= nil then reason = blocked(s, asked_call) end
          if reason ~= nil then
            result = { text = "Blocked: " .. reason, is_error = true }
            tell(s, { kind = "blocked", name = called, caller = "model", input = given, reason = reason })
          else
            local context: Tools.Context = { cwd = s.cwd, db = s.db, session = s.id,
              policy = policy, worker = s.worker,
              mcp = s.mcp, github = s.github, sessions = s.sessions, accounts = s.accounts,
              terminals = s.terminals, stopped = asking, deadline_ns = deadline, tools = s.tools,
              commands = s.commands, modules = s.modules,
              guard = if s.before == nil then nil else function(host: string, args: Tools.Object): string?
                local touches, touches_why = code_paths(s, host, args)
                local by_code: Types.Call = { name = host, input = args, caller = "code", cwd = s.cwd, id = s.id,
                  paths = touches or {}, stopped = asking }
                local why_not = if touches == nil then touches_why else blocked(s, by_code) end
                if why_not ~= nil then
                  tell(s, { kind = "blocked", name = host, caller = "code", input = args, reason = why_not })
                end
                return why_not
              end end,
              amend = if s.after == nil then nil else function(host: string, args: Tools.Object,
                                                               answered: Tools.Result): Tools.Result
                local touches, _ = code_paths(s, host, args)
                local by_code: Types.Call = { name = host, input = args, caller = "code", cwd = s.cwd, id = s.id,
                  paths = touches or {}, stopped = asking }
                return afterward(s, by_code, answered)
              end end }
            result = if tool ~= nil then Tools.dispatch(s.tools, called, given, context) else
              { text = Tools.unknown(s.tools, called), is_error = true } end
            if tool ~= nil then result = afterward(s, asked_call, result) end
          end
          if result.answer ~= nil then reply_given = result.answer end
          local shown, record_why = keep_call(s, call_id, called, given, result)
          if shown == nil then failed = record_why end
          tell(s, { kind = "result", name = called, result = result })
          results[#results + 1] = { type = "tool_result", tool_use_id = call_id, content = shown or result.text,
            is_error = result.is_error }
        end
      end
    end
    if #results > 0 and not halted and failed == "" then
      for _, t in ipairs(steering(s)) do
        sent[#sent + 1] = t
      end
    end
    for _, t in ipairs(sent) do
      results[#results + 1] = { type = "text", text = t }
    end
    -- None where the budget is spent already: the turn ends next, and a later prompt would read it stale.
    local near = if #results > 0 and not halted and spent_why(s, spent) == nil then nearly_spent(s, spent) else nil end
    if near ~= nil then results[#results + 1] = { type = "text", text = near } end
    -- Each tool call gets its result before any stop, so the session stays one the API takes.
    if #results > 0 then
      local answers: Json.Value = { role = "user", content = Json.array(results) }
      local added, add_why = add(s, answers)
      if not added then
        -- Held here all the same, so this conversation stays one the API takes.
        s.messages[#s.messages + 1] = answers
        return false, add_why
      end
    end
    if failed ~= "" then return false, failed end
    if halted and spent_reason ~= nil then
      s.spent = true
      return finish(s, false, spent_reason)
    end
    if halted then return stop(s) end
    -- A snippet gave the answer (Host.reply): it is the reply, kept as the model's, and no request asks for one. Not
    -- where the user wrote meanwhile: the model reads that next.
    if reply_given ~= nil and #sent == 0 then
      local added, add_why = add(s, { role = "assistant", content = Json.array({ { type = "text", text = reply_given } }) })
      if not added then return false, add_why end
      tell(s, { kind = "text", text = reply_given, calls = false })
      return finish(s, true, "")
    end
    local stop_reason = reply["stop_reason"]
    if stop_reason == "refusal" then return finish(s, false, "the model refused") end
    if stop_reason == "max_tokens" then return finish(s, false, "the reply ran past max_tokens") end
    if #results == 0 then
      if stopped(s) then return stop(s) end
      -- What the user sent while the model wrote is the next of the turn.
      local more = steering(s)
      if #more == 0 then return finish(s, true, "") end
      local added, add_why = add(s, { role = "user", content = table.concat(more, "\n\n") })
      if not added then return false, add_why end
    end
  end
end

--- Adds `text` to `s` as the user's, and runs the loop until the model ends its turn.
local function prompt(s: Types.Session, text: string, images?: {Image.Picture}, audio?: {Audio.Clip}): boolean, string
  if text:match("^%s*$") then return false, "the prompt is blank" end
  if audio ~= nil and #audio > 0 then
    if not s.provider.takes_audio then
      return false, "the " .. s.provider.name .. " provider takes no audio: use --provider openrouter " ..
        "with a model that hears (https://openrouter.ai/models?input_modalities=audio), or send the prompt without audio"
    end
    local sound, sound_why = Audio.check(audio)
    if not sound then return false, sound_why end
  end
  if images ~= nil then
    local fits, fit_why = Image.check(images)
    if not fits then return false, fit_why end
  end
  s.stopped, s.spent = false, false
  local marked, mark_why = mark(s, 0, false)
  if not marked then return false, mark_why end
  local budget = s.budget
  -- The budget goes in the turn's message, not the system prompt, so the cache holds whatever the budget.
  -- The words come first, then the images, then the budget: a session's list shows the first block.
  local content: Json.Value = text
  if budget ~= nil or (images ~= nil and #images > 0) or (audio ~= nil and #audio > 0) then
    local blocks: mut {Json.Value} = { { type = "text", text = text } }
    for _, image in ipairs(images or {}) do
      blocks[#blocks + 1] = Image.block(image)
    end
    for _, clip in ipairs(audio or {}) do
      blocks[#blocks + 1] = Audio.block(clip)
    end
    if budget ~= nil then blocks[#blocks + 1] = { type = "text", text = budget_note(budget) } end
    content = Json.array(blocks)
  end
  local kept, keep_why = add(s, { role = "user", content = content })
  if not kept then return false, keep_why end
  return loop(s)
end

--- Whether `s`'s last turn is unfinished.
local function unfinished(s: Types.Session): boolean
  local last, _ = Json.to_object(s.messages[#s.messages])
  return last ~= nil and last["role"] == "user" and not s.ended
end

--- Takes `s`'s unfinished turn up again, at most `RESTARTS` times a turn.
local function resume(s: Types.Session): boolean, string
  if not unfinished(s) then return false, "no unfinished turn" end
  if s.restarts >= RESTARTS then
    return false, "the turn was started again " .. String.counted(s.restarts, "time") .. "; give a prompt to go on"
  end
  s.stopped, s.spent = false, false
  local marked, mark_why = mark(s, s.restarts + 1, false)
  if not marked then return false, mark_why end
  return loop(s)
end

--- Ends what the tools of `s` started.
local function close(s: Types.Session)
  local worker = s.worker
  if worker ~= nil then Worker.close(worker) end
  local mcp = s.mcp
  if mcp ~= nil then AgentMcp.close(mcp) end
end

--- The agent [`Agent.new`] makes: [`Agent.Session`]'s fields, and its
--- methods, each the function above of its name.
local class AgentSession is Types.Session
  mut model: string
  mut effort: string
  mut sign: Auth.Sign
  mut base_url?: string
  mut provider: Provider
  mut namer?: Types.Namer
  mut tools: {Tools.Tool}
  mut system: string
  mut where: string
  cwd: string
  mut send?: Types.Send
  mut sandbox?: {Sandbox.Policy}
  mut commands: boolean
  mut modules?: {string}
  mut worker?: Worker.Set
  mut mcp?: AgentMcp.Set
  mut github?: AgentGithub.Forge
  mut sessions?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  mut accounts?: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  mut terminals?: function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)
  mut build?: string
  mut on?: function(event: Types.Event)
  mut before?: Types.Before
  mut after?: Types.After
  mut on_failed?: string
  mut steering?: function(): {string}
  mut stopping?: function(): boolean
  messages: mut {Json.Value}
  mut db?: Sqlite.Handle
  mut id?: integer
  mut restarts: integer
  mut ended: boolean
  mut stopped: boolean
  mut spent: boolean
  mut last_reply?: string
  mut sent_ns?: integer
  mut budget?: Types.Budget

  function prompt(self, text: string, images?: {Image.Picture}, audio?: {Audio.Clip}): boolean, string
    return prompt(self, text, images, audio)
  end

  function resume(self): boolean, string
    return resume(self)
  end

  function unfinished(self): boolean
    return unfinished(self)
  end

  function settle(self): boolean, string
    return settle(self)
  end

  function warm(self): boolean, string
    return warm(self)
  end

  function title(self): string?, string
    return title(self)
  end

  function summary(self): string?, string
    return summary(self)
  end

  function close(self)
    close(self)
  end
end

--- The servers of `set` in its order; none where there is no set.
local function servers_of(set?: AgentMcp.Set): {AgentMcp.Server}
  local out: mut {AgentMcp.Server} = {}
  if set == nil then return out end
  for _, name in ipairs(set.names) do
    out[#out + 1] = assert(set.servers[name])
  end
  return out
end

--- A new agent ([`cosmic.agent`]'s `new`), from `options`: a session kept where `options.db` is, or
--- nowhere. A kept session's tool calls left without results are not settled
--- here: call `settle` before its next prompt.
---
---     local agent = Agent.new({ sign = sign, cwd = "/src", effort = "low", system = "Be brief." })
---     print(agent.model, agent.effort) -- claude-sonnet-5-5  low
function Loop.new(options: Types.Options): Types.Session
  local held: mut {Json.Value} = {}
  for _, m in ipairs(options.messages or {}) do
    held[#held + 1] = m
  end
  local tools: mut {Tools.Tool} = {}
  for _, t in ipairs(options.tools or Tools.all()) do
    tools[#tools + 1] = t
  end
  local model = options.model or Types.MODELS.sonnet
  local agent: AgentSession = {
    model = model, effort = options.effort or Types.effort(model), sign = options.sign, base_url = options.base_url,
    provider = options.provider or Anthropic.provider, namer = options.namer,
    tools = tools,
    system = options.system or Prompt.build(options.cwd, Prompt.contexts(options.cwd),
      { tools = tools, commands = options.commands == true, loads = options.modules }),
    where = options.where or Prompt.where(options.cwd, servers_of(options.mcp)), cwd = options.cwd,
    send = options.send, sandbox = options.sandbox, commands = options.commands == true, modules = options.modules,
    worker = options.worker, layout = options.layout, mcp = options.mcp, github = options.github, sessions = options.sessions, accounts = options.accounts,
    terminals = options.terminals,
    build = options.build, messages = held, db = options.db, id = options.id,
    restarts = options.restarts or 0, ended = options.ended == true, stopped = false, spent = false,
    on = nil, before = nil, after = nil, on_failed = nil, steering = nil, stopping = nil, last_reply = nil, cut = nil,
    sent_ns = nil, budget = options.budget,
  }
  return agent
end

return Loop
