--- One session's requests to the model: its messages kept, the request sent and counted, the session warmed, and
--- its title asked for.

local Audio = require("cosmic.agent.audio")
local Clock = require("cosmic.clock")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Provider = require("cosmic.agent.provider")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Streamed = require("cosmic.agent.stream")
local Tools = require("cosmic.agent.tools")
local Types = require("cosmic.agent.types")

local record Request
  --- What the namer is told: answer with the name alone.
  TITLE_SYSTEM: string
  --- What the namer is told for a summary: one status line.
  SUMMARY_SYSTEM: string
end

local MAX_TOKENS <const> = 32000
--- How often a streaming reply asks whether the user stopped the turn, ns.
local STOP_EVERY <const> = Clock.ms(100)

--- What an error says, where even its tostring raises.
function Request.told(err: any): string
  local ran, text = pcall(tostring, err)
  if ran then return text end
  return "an error that cannot be shown"
end

--- Tells `s`'s `on` of `event`, where it has one; an error it raises is
--- kept as `on_failed`, the first only, and the agent goes on.
function Request.tell(s: Types.Session, event: Types.Event)
  local on = s.on
  if on == nil then return end
  local ran, err = pcall(on, event)
  if not ran and s.on_failed == nil then s.on_failed = Request.told(err) end
end

--- What `layers` hold stacked ([`Sandbox.intersect`]), and "": nil for no sandbox where `layers` is nil; nil and why
--- for no layer, or layers that do not join.
local function joined(layers?: {Sandbox.Policy}): Sandbox.Policy?, string
  if layers == nil then return nil, "" end
  if #layers == 0 then return nil, "the sandbox has no layer: give nil for none" end
  if #layers == 1 then return layers[1], "" end
  local policy, why = Sandbox.intersect(table.unpack(layers))
  if policy == nil then return nil, "the sandbox's layers do not join: " .. tostring(why) end
  return policy, ""
end

--- [`joined`] of `s.sandbox`, kept while its layers are the same: the worker runs on under the policy it was
--- started with, and starts again under another.
local record Joined
  from: {Sandbox.Policy}
  policy?: Sandbox.Policy
end
local JOINED: mut {Types.Session: Joined} = setmetatable({}, { __mode = "k" })

function Request.held_policy(s: Types.Session): Sandbox.Policy?, string
  local layers = s.sandbox
  local kept = JOINED[s]
  if layers ~= nil and kept ~= nil and #kept.from == #layers then
    local same = true
    for i, layer in ipairs(layers) do
      if kept.from[i] ~= layer then same = false end
    end
    if same then return kept.policy, "" end
  end
  local policy, why = joined(layers)
  if policy == nil and why ~= "" then return nil, why end
  local copy: mut {Sandbox.Policy} = {}
  for _, layer in ipairs(layers or {}) do
    copy[#copy + 1] = layer
  end
  if layers ~= nil then JOINED[s] = { from = copy, policy = policy } else JOINED[s] = nil end
  return policy, ""
end

--- The paths a call by code of `name` with `input` touches: its tool's, where it is one code may call
--- ([`Tools.for_code`]) and says; none for a host call of the agent (history, git, github, mcp). Nil and why where they fail.
function Request.code_paths(s: Types.Session, name: string, input: Tools.Object): {Tools.Touch}?, string
  local t = Tools.find(s.tools, name)
  local paths = if t ~= nil and Tools.for_code(t) then t.paths else nil end
  if paths == nil then return {}, "" end
  local ran, found = pcall(paths, input, s.cwd)
  if not ran then return nil, "the tool's paths failed: " .. tostring(found) end
  return found, ""
end

--- What `before` of `s` says of `call`: nil to run it, or why not.
function Request.blocked(s: Types.Session, call: Types.Call): string?
  local before = s.before
  if before == nil then return nil end
  local ran, reason = pcall(before, call)
  if not ran then return "the agent's before hook failed: " .. Request.told(reason) end
  if reason == nil then return nil end
  return Request.told(reason)
end

--- `result` of `call`, as `after` of `s` makes it.
function Request.afterward(s: Types.Session, call: Types.Call, result: Tools.Result): Tools.Result
  local after = s.after
  if after == nil then return result end
  local ran, made = pcall(after, call, result)
  if not ran then
    return { text = "The agent's after hook failed: " .. Request.told(made), is_error = true, changes = result.changes }
  end
  -- What the snippet changed is shown whatever the hook made of what the model reads, and the answer it gave ends the
  -- turn where the hook left the result one that ran.
  if made ~= nil and made.changes == nil then made.changes = result.changes end
  if made ~= nil and made.answer == nil and not made.is_error then made.answer = result.answer end
  return made or result
end

--- Adds `message` to `s`, and keeps it where `s` is kept: false and
--- why, and `s` as it was, where it cannot be kept.
function Request.add(s: Types.Session, message: Json.Value): boolean, string
  local db, id = s.db, s.id
  if db ~= nil and id ~= nil then
    local kept, why = Sessions.add(db, id, message, s.model)
    if not kept then return false, why end
  end
  local messages = s.messages
  messages[#messages + 1] = message
  Request.tell(s, { kind = "message", message = message })
  return true, ""
end

--- Keeps the state of `s`'s last turn: how often it was started again,
--- and whether it ended for good.
function Request.mark(s: Types.Session, restarts: integer, ended: boolean): boolean, string
  local db, id = s.db, s.id
  if db ~= nil and id ~= nil then
    local kept, why = Sessions.mark(db, id, restarts, ended)
    if not kept then return false, why end
  end
  s.restarts, s.ended = restarts, ended
  return true, ""
end

--- The tool results for the tool calls of `s`'s last message,
--- where it is the model's and they went without results (a run ended in
--- the middle of its calls): so the API takes the conversation again.
--- A call whose output was kept gets it as its result; one that never
--- ended gets a result of interrupted, not run again.
function Request.settle(s: Types.Session): boolean, string
  local last, _ = Json.to_object(s.messages[#s.messages])
  if last == nil or last["role"] ~= "assistant" then return true, "" end
  local content, _ = Json.to_array(last["content"])
  local results: mut {Json.Value} = {}
  for _, item in ipairs(content or {}) do
    local block, _ = Json.to_object(item)
    local id = block and block["id"]
    if block ~= nil and block["type"] == "tool_use" and id is string then
      local db, session = s.db, s.id
      local kept: Sessions.Answer? = nil
      if db ~= nil and session ~= nil then
        local found, why = Sessions.answer(db, session, id)
        if found == nil and why ~= "" then return false, why end
        kept = found
      end
      results[#results + 1] = if kept ~= nil then
        { type = "tool_result", tool_use_id = id, content = kept.text, is_error = kept.is_error }
        else
        { type = "tool_result", tool_use_id = id, content = "Interrupted: the call never ended.", is_error = true }
        end
    end
  end
  if #results == 0 then return true, "" end
  return Request.add(s, { role = "user", content = Json.array(results) })
end

--- Keeps `result` of the call `call` of `tool` with `input` where `s`
--- is kept: the result as the model reads it, or nil and why.
function Request.keep_call(s: Types.Session, call: string, tool: string, input: Tools.Object,
                           result: Tools.Result): string?, string
  local db, id = s.db, s.id
  if db == nil or id == nil then return result.text, "" end
  local given, _ = Json.encode(input)
  local output, why = Sessions.output(db, id, { tool = tool, input = given or "{}", text = result.raw or result.text,
    is_error = result.is_error, call = call })
  if output == nil then return nil, why end
  local changed: mut {Sessions.Change} = {}
  for _, c in ipairs(result.changes or {}) do
    if c.path ~= "" then
      local edits = c.edits
      changed[#changed + 1] = { path = c.path, kind = if edits ~= nil then "edit" else "write" end, lines = c.lines,
        edits = if edits ~= nil then #edits else nil end }
    end
  end
  local noted, noted_why = Sessions.changes(db, id, output, changed)
  if not noted then return nil, noted_why end
  if result.raw == nil then return result.text, "" end
  local run = Tools.find(s.tools, "run")
  if run == nil or not Tools.for_model(run) then return result.text, "" end
  -- The way to the whole comes first: a model that reads only the top fetches it again where it was served once.
  local shown = "[The whole output is kept as output " .. tostring(output) .. ": read it in run with Host.output(" ..
    tostring(output) .. ").]\n" .. result.text
  local kept, shown_why = Sessions.shown(db, output, shown)
  if not kept then return nil, shown_why end
  return shown, ""
end

--- What the next request of `s` is made from: its conversation up to `upto` messages (all where nil), and `stream`.
local function input_of(s: Types.Session, upto?: integer): Provider.Input
  local sent: mut {Json.Value} = {}
  for i, m in ipairs(s.messages) do
    if upto ~= nil and i > upto then break end
    sent[#sent + 1] = m
  end
  return { model = s.model, effort = s.effort, system = s.system, where = s.where,
    tools = Tools.definitions(s.tools, s.commands), messages = sent, max_tokens = (if upto ~= nil then 0 else MAX_TOKENS end),
    stream = upto == nil, last_reply = s.last_reply }
end

local function headers(s: Types.Session): {string: string}?, string
  local signed, why = s.sign()
  if signed == nil then return nil, why end
  return s.provider.headers(signed), ""
end

--- The headers that hold a credential, by name; and any named as a
--- key, a token or a secret is held one too.
local CREDENTIALS <const>: {string: boolean} = { authorization = true, ["proxy-authorization"] = true,
  ["x-api-key"] = true, cookie = true, ["set-cookie"] = true }

--- Headers, as JSON, less any that may hold a credential.
local function kept_headers(h: {string: string}): string
  local out: mut {string: Json.Value} = {}
  for k, v in pairs(h) do
    local name = k:lower()
    local secret = CREDENTIALS[name] == true or name:match("[-_]key$") ~= nil or name:match("[-_]token$") ~= nil or
      name:find("secret", 1, true) ~= nil
    if not secret then out[k] = v end
  end
  local text, _ = Json.encode(out)
  return text or "{}"
end

local function count_of(v?: Json.Value): integer?
  if v is integer then return v end
  if v is number then return math.tointeger(v) end
  return nil
end

--- Opens a request with Http.open.
local function open(url: string, opts: Http.OpenOptions): Types.Reply?, string
  local res, why = Http.open(url, opts)
  if res == nil then return nil, tostring(why) end
  return {
    status = res.status, headers = res.headers,
    read = function(): string?, string
      local piece, failed = res:read()
      if piece == nil then return nil, tostring(failed) end
      if piece == false then return nil, "" end
      return piece, ""
    end,
    close = function() local _, _ = res:close() end,
  }, ""
end

--- Fills in `r` with what `reply` says it used, and what that cost.
local function counted(s: Types.Session, r: Sessions.Request, reply: {string: Json.Value})
  local usage, _ = Json.to_object(reply["usage"])
  if usage == nil then return end
  r.input_tokens = count_of(usage["input_tokens"]) or 0
  r.output_tokens = count_of(usage["output_tokens"]) or 0
  r.cache_read = count_of(usage["cache_read_input_tokens"]) or 0
  local write = count_of(usage["cache_creation_input_tokens"]) or 0
  r.cache_write_5m, r.cache_write_1h = write, 0
  local split, _ = Json.to_object(usage["cache_creation"])
  if split ~= nil then
    r.cache_write_5m = count_of(split["ephemeral_5m_input_tokens"]) or 0
    r.cache_write_1h = count_of(split["ephemeral_1h_input_tokens"]) or 0
  end
  -- A provider that reports the cost of a request (OpenRouter) has no price table here.
  local reported = usage["cost"]
  r.cost = if reported is number then reported else Types.billed(r.served or s.model, usage) end
end

--- A request of `s`'s, as it is to be kept: what `call` fills in.
function Request.request_of(s: Types.Session): Sessions.Request
  return { started = Clock.now_ns() // Clock.ms(1), ms = 0, model = s.model, effort = s.effort,
    max_tokens = MAX_TOKENS, betas = s.provider.betas, system = s.system, status = 0, headers = "{}", shape = "{}",
    build = s.build }
end

--- Whether `reply` begins anew from a compaction block: a request after
--- it reads from there on, not what came before.
local function compacted(reply: {string: Json.Value}): boolean
  local content, _ = Json.to_array(reply["content"])
  for _, block in ipairs(content or {}) do
    local b, _ = Json.to_object(block)
    if b ~= nil and b["type"] == "compaction" then return true end
  end
  return false
end

--- Sends `s`'s conversation once, as `r`, which it fills in with what
--- came back: the reply, or nil and why. With `warming`, the first
--- `warming` messages alone, asking for no reply, unstreamed: a warm
--- request, whose reply the next request does not name.
function Request.call(s: Types.Session, r: Sessions.Request, warming?: integer): {string: Json.Value}?, string
  local started = Clock.now_ns()
  -- Kept warm only from a request that came back whole and did not compact.
  s.sent_ns = nil
  local function failed(why: string): {string: Json.Value}?, string
    r.error, r.ms = why, (Clock.now_ns() - started) // Clock.ms(1)
    return nil, why
  end
  local db, id = s.db, s.id
  if s.last_reply == nil and db ~= nil and id ~= nil then
    s.last_reply = Sessions.last_reply(db, id)
  end
  -- A warming request asks for no tokens, which the API takes only unstreamed: it reads the prefix (from the cache)
  -- and replies with no output.
  local provider = s.provider
  -- Audio kept by another provider (a resumed session) would only fail at the API, every turn.
  if not provider.takes_audio and Audio.held(s.messages) then
    return failed("this session holds audio, which the " .. provider.name .. " provider takes no audio of: " ..
        "go on with --provider openrouter, or start a fresh session with --new")
  end
  local body = provider.body(input_of(s, warming))
  if warming ~= nil then r.max_tokens = 0 end
  local text, why = Json.encode(body)
  if text == nil then return failed(tostring(why)) end
  -- The body less what is kept elsewhere: the messages, the system
  -- prompt, and the diagnostics, which name the reply before (its row's).
  local whole, _ = Json.to_object(body)
  local rest: mut {string: Json.Value} = {}
  for k, v in pairs(whole or {}) do
    if k ~= "messages" and k ~= "system" and k ~= "diagnostics" then rest[k] = v end
  end
  local shape, _ = Json.encode(rest)
  r.shape = shape or "{}"
  local send: Types.Send = s.send or open
  local url = (s.base_url or provider.base_url) .. provider.path
  local signed, sign_why = headers(s)
  if signed == nil then return failed(sign_why) end
  r.betas = signed["anthropic-beta"] or provider.betas
  r.request_headers = kept_headers(signed)
  local got, send_why = send(url, { method = "POST", headers = signed, body = text,
    -- A stream may run long; one that stalls (no byte in two minutes,
    -- pings included) is ended.
    timeout_ns = Http.FOREVER, low_speed_bytes = 1, low_speed_ns = Clock.minutes(2),
    connect_timeout_ns = Clock.seconds(30),
    retry = { attempts = 4, statuses = { 429, 500, 502, 503, 504, 529 } } })
  if got == nil then return failed(send_why) end
  r.status, r.headers, r.request_id = got.status, kept_headers(got.headers), got.headers["request-id"]
  if got.status ~= 200 then
    local parts: mut {string} = {}
    while true do
      local chunk, _ = got.read()
      if chunk == nil then break end
      parts[#parts + 1] = chunk
    end
    got.close()
    local said = table.concat(parts)
    -- An id the API will not diagnose against (another model's, or one
    -- gone) is no reason to fail: the request goes again naming none.
    local named = s.last_reply
    if provider.diagnoses and got.status == 400 and named ~= nil and named ~= "" and
        (said:find("previous_message_id", 1, true) ~= nil or said:find("diagnostics", 1, true) ~= nil) then
      s.last_reply = ""
      return Request.call(s, r, warming)
    end
    r.reply = said
    return failed(provider.explain(got.status, said))
  end
  if warming ~= nil then
    local parts: mut {string} = {}
    while true do
      local chunk, _ = got.read()
      if chunk == nil then break end
      parts[#parts + 1] = chunk
    end
    got.close()
    local said = table.concat(parts)
    r.reply = said
    local reply, bad = Json.decode_object(said)
    if reply == nil then return failed("the reply is not a JSON object: " .. tostring(bad)) end
    r.ms = (Clock.now_ns() - started) // Clock.ms(1)
    local served, stop = reply["model"], reply["stop_reason"]
    r.served = if served is string then served else nil end
    r.stop_reason = if stop is string then stop else nil end
    counted(s, r, reply)
    s.sent_ns = started
    return reply, ""
  end
  -- What came, kept as it came where it cannot be put back together.
  local raw: mut {string} = {}
  -- A stop the user asks for (s.stopping: Ctrl-C, or the chat's /stop) ends the stream where it is, not when the
  -- reply is whole; asked at most every STOP_EVERY, as asking reads the terminal.
  local asked_at = 0
  -- The words so far, kept for a stop: what the person saw stays the model's reply.
  local words_so_far: mut {string} = {}
  local stopped_here = false
  s.cut = nil
  local function read(): string?, string
    local stopping = s.stopping
    local now = Clock.monotonic_ns()
    if stopping ~= nil and now - asked_at >= STOP_EVERY then
      asked_at = now
      if stopping() then
        stopped_here = true
        return nil, "stopped by the user"
      end
    end
    local chunk, read_why = got.read()
    if chunk == nil then return nil, read_why end
    raw[#raw + 1] = chunk
    return chunk, ""
  end
  -- The blocks whose tool call input has begun, told once each.
  local calling: mut {integer: boolean} = {}
  local function heard(piece: Streamed.Piece)
    if r.first_ms == nil then r.first_ms = (Clock.now_ns() - started) // Clock.ms(1) end
    local words = piece.text
    if words ~= nil and words ~= "" then
      words_so_far[#words_so_far + 1] = words
      Request.tell(s, { kind = "delta", text = words, index = piece.index })
    elseif piece.kind == "input_json_delta" and calling[piece.index] == nil then
      calling[piece.index] = true
      Request.tell(s, { kind = "delta", text = "", index = piece.index, calls = true })
    end
  end
  local reply: {string: Json.Value}? = nil
  local stream_why = ""
  local stopping = s.stopping
  if stopping == nil or Poll.in_task() then
    reply, stream_why = provider.message(read, heard)
  else
    -- The stream may send nothing for seconds (the API sends a tool call's input whole), and a read that waits asks
    -- nothing: so the stream is read in a task, and another asks every STOP_EVERY, cancelling the read on a stop.
    local stopped = false
    Poll.run(function()
      local tasks: mut {string: Poll.Task} = {}
      tasks["reader"] = Poll.spawn(function()
        reply, stream_why = provider.message(read, heard)
        local watcher = tasks["watcher"]
        if watcher ~= nil then watcher:cancel() end
      end)
      tasks["watcher"] = Poll.spawn(function()
        while true do
          local slept, _ = Clock.sleep(STOP_EVERY)
          if not slept then return end
          if stopping() then
            stopped, stopped_here = true, true
            local reader = tasks["reader"]
            if reader ~= nil then reader:cancel() end
            return
          end
        end
      end)
    end)
    if stopped then reply, stream_why = nil, "stopped by the user" end
  end
  got.close()
  local message = reply
  if message == nil then
    r.reply = table.concat(raw)
    if stopped_here and #words_so_far > 0 then s.cut = table.concat(words_so_far) end
    return failed(stream_why)
  end
  local assembled, _ = Json.encode(message)
  r.reply = assembled
  local reply_id = message["id"]
  if reply_id is string and provider.diagnoses then s.last_reply = reply_id end
  r.ms = (Clock.now_ns() - started) // Clock.ms(1)
  local served, stop = message["model"], message["stop_reason"]
  r.served = if served is string then served else nil end
  r.stop_reason = if stop is string then stop else nil end
  counted(s, r, message)
  if provider.warms and not compacted(message) then s.sent_ns = started end
  return message, ""
end

--- Keeps request `r` where `s` is kept, then tells `s.on` of it.
function Request.keep_request(s: Types.Session, r: Sessions.Request): boolean, string
  local db, id = s.db, s.id
  if db ~= nil and id ~= nil then
    local kept, why = Sessions.request(db, id, r)
    if kept == nil then return false, why end
  end
  Request.tell(s, { kind = "request", request = r })
  return true, ""
end

--- Sends `s`'s conversation as its last request sent it, asking for no
--- reply, and keeps that request: true, or false and why.
function Request.warm(s: Types.Session): boolean, string
  -- OpenRouter is not asked for a reply of no tokens: it may not take one, nor read the cache for it.
  if s.sent_ns == nil or not s.provider.warms then return true, "" end
  -- The last request ended at the user's last word: the API takes no
  -- conversation that ends in the model's.
  local last = #s.messages
  while last > 0 do
    local m, _ = Json.to_object(s.messages[last])
    if m ~= nil and m["role"] == "user" then break end
    last = last - 1
  end
  if last == 0 then return true, "" end
  local r = Request.request_of(s)
  local reply, why = Request.call(s, r, last)
  local kept, keep_why = Request.keep_request(s, r)
  if reply == nil then return false, why end
  if not kept then return false, keep_why end
  return true, ""
end

Request.TITLE_SYSTEM = "You name coding sessions. Read the conversation and answer with its name alone: " ..
  "2 to 4 plain words that say what the work is (\"fix flaky retry test\", \"htmx session palette\"), " ..
  "lower case, no quotes, no final period."
--- The most bytes of a conversation's words the namer reads.
local TITLE_READS <const> = 6000
--- The most tokens a name may take.
local TITLE_TOKENS <const> = 60
--- The fields of a request body that a name leaves out.
local TITLE_DROPS <const>: {string: boolean} = { tools = true, thinking = true, fallbacks = true, diagnostics = true,
  cache_control = true, context_management = true }

--- What the namer reads of `messages` (a conversation as the API takes it): each prompt's and reply's words,
--- "role: words", at most TITLE_READS bytes in all; nil where it has no words yet. A program that names a chat with
--- another model (bridge mode asks Claude Code) reads the same.
function Request.title_words(messages: {Json.Value}): string?
  local parts: mut {string} = {}
  local size = 0
  for _, m in ipairs(messages) do
    local message, _ = Json.to_object(m)
    if message ~= nil and size < TITLE_READS then
      local role, content = message["role"], message["content"]
      local words: mut {string} = {}
      if content is string then
        words[1] = content
      else
        local blocks, _ = Json.to_array(content)
        for _, b in ipairs(blocks or {}) do
          local block, _ = Json.to_object(b)
          local text = if block ~= nil then block["text"] else nil end
          if block ~= nil and block["type"] == "text" and text is string then
            words[#words + 1] = text
          end
        end
      end
      local said = table.concat(words, "\n")
      if said ~= "" and (role == "user" or role == "assistant") then
        local line = tostring(role) .. ": " .. said:sub(1, TITLE_READS - size)
        parts[#parts + 1] = line
        size = size + #line
      end
    end
  end
  if #parts == 0 then return nil end
  return table.concat(parts, "\n\n")
end

--- What a session's namer is told to write the one line the lists show under its title
--- ([`Request.summary`]): what the session does now.
Request.SUMMARY_SYSTEM = "You watch coding sessions. Read the end of the conversation and answer with one line alone: " ..
  "what the session is doing now or has just done, at most 12 plain words, like a status line " ..
  "(\"fixing the flaky retry test\", \"waiting for you to pick a theme\", \"added dark mode; tests pass\"), " ..
  "lower case, no quotes, no final period."
--- The most tokens a summary may take.
local SUMMARY_TOKENS <const> = 80

--- What [`Request.summary`] reads of `messages`: as [`Request.title_words`], but the last TITLE_READS bytes, so
--- it reads what the session does now; nil where it has no words yet.
function Request.recent_words(messages: {Json.Value}): string?
  -- From the last message back, as far as TITLE_READS bytes of words go (at least one message's).
  local first, size = #messages + 1, 0
  for i = #messages, 1, -1 do
    local m = messages[i]
    local said = if m ~= nil then Request.title_words({ m }) else nil end
    if said ~= nil then
      if size > 0 and size + #said > TITLE_READS then break end
      size = size + #said
      first = i
    end
  end
  local tail: mut {Json.Value} = {}
  for i, m in ipairs(messages) do
    if i >= first then tail[#tail + 1] = m end
  end
  local words = Request.title_words(tail)
  if words == nil then return nil end
  -- One long message: its end, where the work stands.
  if #words > TITLE_READS then words = words:sub(-TITLE_READS) end
  return words
end

--- Asks `s`'s namer: `system` and `words`, at most `tokens` back; its reply's first line, without quotes or a final
--- period, at most `most` bytes; or nil and why.
local function ask_namer(s: Types.Session, system: string, words: string, tokens: integer, most: integer): string?, string
  local namer = s.namer
  if namer == nil then return nil, "the session has no namer" end
  local provider = namer.provider
  local body = provider.body({ model = namer.model, effort = Types.effort(namer.model), system = system,
    where = "", tools = Json.array({}), messages = { { role = "user", content = words } },
    max_tokens = tokens, stream = true })
  -- What a turn asks for and a name does not: tools, thinking, a fallback to another model, a cache to
  -- diagnose or mark, and the server's compaction.
  local sent: mut {string: Json.Value} = {}
  for k, v in pairs(body) do
    if TITLE_DROPS[k] ~= true then sent[k] = v end
  end
  local text, bad = Json.encode(sent)
  if text == nil then return nil, tostring(bad) end
  local signed, sign_why = namer.sign()
  if signed == nil then return nil, sign_why end
  local send: Types.Send = s.send or open
  local got, why = send((namer.base_url or provider.base_url) .. provider.path, { method = "POST",
    headers = provider.headers(signed), body = text, timeout_ns = Clock.seconds(60),
    connect_timeout_ns = Clock.seconds(30) })
  if got == nil then return nil, why end
  if got.status ~= 200 then
    local pieces: mut {string} = {}
    while true do
      local chunk, _ = got.read()
      if chunk == nil then break end
      pieces[#pieces + 1] = chunk
    end
    got.close()
    return nil, provider.explain(got.status, table.concat(pieces))
  end
  local reply, stream_why = provider.message(function(): string?, string
    return got.read()
  end)
  got.close()
  if reply == nil then return nil, stream_why end
  local blocks, _ = Json.to_array(reply["content"])
  local name: string? = nil
  for _, b in ipairs(blocks or {}) do
    local block, _ = Json.to_object(b)
    local said = if block ~= nil and block["type"] == "text" then block["text"] else nil end
    if said is string and name == nil then name = said end
  end
  if name == nil then return nil, "the reply has no text" end
  local line = name:match("^[^\n]*") or ""
  line = line:gsub("^[%s\"'`]+", ""):gsub("[%s\"'`%.]+$", "")
  if line == "" then return nil, "the reply is blank" end
  return line:sub(1, most), ""
end

function Request.title(s: Types.Session): string?, string
  local words = Request.title_words(s.messages)
  if words == nil then return nil, "the conversation has no words yet" end
  return ask_namer(s, Request.TITLE_SYSTEM, words, TITLE_TOKENS, 60)
end

--- What `s` does now, in one line its namer writes from the end of the conversation ([`Request.SUMMARY_SYSTEM`]):
--- the line, or nil and why. Like [`Request.title`], no part of the conversation and not kept.
function Request.summary(s: Types.Session): string?, string
  local words = Request.recent_words(s.messages)
  if words == nil then return nil, "the conversation has no words yet" end
  return ask_namer(s, Request.SUMMARY_SYSTEM, words, SUMMARY_TOKENS, 120)
end

return Request
