--- `cosmic agent bridge` (bridge mode): Claude Code in a herdr terminal, drawn by cosmic's mod. Cosmic runs `claude -p` as its child
--- in stream-json mode and speaks its control protocol: the prompts typed in the terminal (the mod sends them with `hc
--- send`) go to it as user messages, its messages and streamed words come back as JSON, and each permission it asks
--- for waits in the view as an ask the person answers ([`Bridge.typed`]). Cosmic writes the same view as
--- `chat` does ([`Herdr.view`]), reports OSC 7501, and asks herdr-core by OSC 7577 to start `cosmic agent bridge
--- --resume <id>` again after a reboot; it forgets that only when the person ends the chat. A resumed chat reads its
--- earlier messages from Claude Code's transcript once, and the answers to its asks from cosmic's own record of them.
--- Outside herdr it refuses: nothing would draw it.
---
--- The steps are kept apart from the process, so a test drives them with lines: [`Bridge.take`] takes one line Claude
--- Code wrote and [`Bridge.typed`] one line the person typed; each returns the lines to write to Claude Code.
---
---     local s = Bridge.new("2f1c0e7a-0000-4000-8000-000000000000")
---     local out = Bridge.typed(s, "hello")
---     assert(#out == 1 and s.state == "working")

local Child = require("cosmic.child")
local Image = require("cosmic.agent.image")
local Clock = require("cosmic.clock")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Herdr = require("cmd.cosmic.agent.herdr")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Rand = require("cosmic.rand")
local Signal = require("cosmic.signal")
local Stream = require("cosmic.stream")
local Time = require("cosmic.time")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Session = require("cmd.cosmic.agent.session")
local Usage = require("cmd.cosmic.agent.web.usage")

local record Bridge
  --- A permission Claude Code asks for, waiting for the person.
  record Ask
    --- Its number, as /allow takes it.
    n: integer
    --- Claude Code's id of the request, which the answer names.
    request: string
    tool: string
    input: {string: Json.Value}
    --- The rules Claude Code suggests keeping, which /always keeps.
    suggestions?: Json.Value
    --- The id of the tool call it asks about, which its record names.
    use?: string
  end

  --- One Claude Code chat as cosmic holds it.
  record State
    --- Claude Code's session id.
    mut session: string
    --- The conversation, as the API takes it: the prompts sent, Claude Code's messages and the tool results.
    mut messages: mut {Json.Value}
    --- When each message came, in seconds since 1970, by its place.
    mut ats: mut {integer}
    --- The words of the message under way.
    mut live: mut {string}
    --- The permissions waiting, oldest first.
    mut asks: mut {Bridge.Ask}
    --- The number the next ask takes.
    mut next_ask: integer
    --- The id of the request the next control request of cosmic's own takes.
    mut next_request: integer
    --- idle, working, blocked, error or ended.
    mut state: string
    --- Why the last turn failed.
    mut error?: string
    mut model?: string
    --- The input tokens of the last request, cache reads and writes too.
    mut context: integer
    --- A line for the person that is no message (an answer to an ask that is not waiting).
    mut note?: string
    --- Whether the person stopped the turn under way: its end is no failure.
    mut stopping: boolean
    --- How the person answered each ask, by the tool call's id: {answer (allowed, always allowed, denied, answered
    --- or stopped), said (the words they gave, if any), at}. The view shows it on the run.
    mut asked: mut {string: Json.Value}
    --- Whether `asked` changed since it was last saved ([`Bridge.asked_text`]).
    mut asked_changed: boolean
    --- The prompts sent whose turns have not ended: Claude Code queues a prompt sent during a turn.
    mut turns: integer
    --- How many of the oldest messages were let go: cosmic holds only the newest the view draws, as Claude Code
    --- holds the conversation itself.
    mut dropped: integer
    --- The chat's title, kept before its first prompt is let go.
    mut title?: string
  end

  --- What [`Bridge.argv`] starts Claude Code with.
  record Start
    --- The claude program.
    program: string
    session: string
    --- Whether the session goes on (--resume), not starts (--session-id).
    resume: boolean
    model?: string
    effort?: string
  end
end

local type State = Bridge.State
local type Ask = Bridge.Ask

local OK = Base.OK
local FAILED = Base.FAILED
local REFUSED = Base.REFUSED
local put = Base.put
local cwd = Base.cwd

--- The longest line Claude Code may write.
local MAX_LINE <const> = 16 * 1024 * 1024

--- A new chat of Claude Code session `session`, with no messages.
function Bridge.new(session: string): State
  return { session = session, messages = {}, ats = {}, live = {}, asks = {}, next_ask = 1, next_request = 1,
    state = "idle", context = 0, stopping = false, asked = {}, asked_changed = false,
    dropped = 0, turns = 0 }
end

--- The command line that starts Claude Code for `s`: print mode, JSON lines both ways, streamed words, and its
--- permission prompts asked of cosmic on standard input.
function Bridge.argv(s: Bridge.Start): {string}
  local argv: mut {string} = { s.program, "-p", "--input-format", "stream-json", "--output-format", "stream-json",
    "--verbose", "--include-partial-messages", "--permission-prompt-tool", "stdio" }
  argv[#argv + 1] = if s.resume then "--resume" else "--session-id" end
  argv[#argv + 1] = s.session
  local model, effort = s.model, s.effort
  if model ~= nil then
    argv[#argv + 1] = "--model"
    argv[#argv + 1] = model
  end
  if effort ~= nil then
    argv[#argv + 1] = "--effort"
    argv[#argv + 1] = effort
  end
  return argv
end

local function encoded(value: {string: Json.Value}): string
  local text, _ = Json.encode(value)
  return text or "{}"
end

local function now_seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- Lets the oldest messages go once `s` holds twice what the view draws (Herdr.MOST_MESSAGES), down to that many;
--- the title and the count of messages let go stay, and so do the answers to asks of the messages kept.
function Bridge.trim(s: State)
  local keep = Herdr.MOST_MESSAGES
  if #s.messages <= 2 * keep then return end
  if s.title == nil then s.title = Herdr.named(s.messages) end
  local gone = #s.messages - keep
  local uses: mut {string: boolean} = {}
  for i = 1, gone do
    for _, one in ipairs(Json.array_of((Json.object_of(s.messages[i]) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then uses[use] = true end
    end
  end
  local messages: mut {Json.Value} = {}
  local ats: mut {integer} = {}
  for i, m in ipairs(s.messages) do
    if i > gone then
      messages[#messages + 1] = m
      ats[#ats + 1] = s.ats[i] or 0
    end
  end
  s.messages, s.ats = messages, ats
  s.dropped = s.dropped + gone
  for use in pairs(uses) do
    if s.asked[use] ~= nil then
      s.asked[use] = nil
      s.asked_changed = true
    end
  end
end

--- Adds `message` to the conversation, at `at`. Claude Code writes each block of a reply as a message of its own with
--- the reply's id: a block of the reply the conversation ends with joins it.
local function add(s: State, message: {string: Json.Value}, at: integer)
  local n = #s.messages
  local last = Json.object_of(s.messages[n])
  local id = Json.string_of(message["id"])
  local kept: mut {string: Json.Value} = { role = Json.string_of(message["role"]) or "user" }
  local content = message["content"]
  kept["content"] = if content ~= nil then content else "" end
  if id ~= nil then kept["id"] = id end
  if n > 0 and last ~= nil and id ~= nil and last["role"] == "assistant" and Json.string_of(last["id"]) == id then
    local joined: mut {Json.Value} = {}
    for _, block in ipairs(Json.array_of(last["content"]) or {}) do
      joined[#joined + 1] = block
    end
    for _, block in ipairs(Json.array_of(message["content"]) or {}) do
      joined[#joined + 1] = block
    end
    kept["content"] = Json.array(joined)
    table.remove(s.messages)
    s.messages[#s.messages + 1] = kept
    return
  end
  s.messages[#s.messages + 1] = kept
  s.ats[#s.ats + 1] = at
  Bridge.trim(s)
end

--- The answer to Claude Code's control request `id`: `response` where given, else an error saying `why`.
local function control_response(id: string, response?: {string: Json.Value}, why?: string): string
  if response ~= nil then
    return encoded({ type = "control_response", response = { subtype = "success", request_id = id, response = response } })
  end
  return encoded({ type = "control_response", response = { subtype = "error", request_id = id, error = why or "not done" } })
end

--- Takes one line Claude Code wrote to its standard output: the lines to write back to it, and what changed for the
--- view ("live" for streamed words alone, "view" for more, "" for nothing).
function Bridge.take(s: State, line: string, at?: integer): {string}, string
  local o = Json.object_of((Json.decode(line)))
  if o == nil then return {}, "" end
  local kind = Json.string_of(o["type"])
  local when = at or now_seconds()
  -- A subagent's messages belong to its Task call, not to the conversation.
  if o["parent_tool_use_id"] is string then return {}, "" end
  if kind == "system" then
    local subtype = Json.string_of(o["subtype"])
    if subtype == "init" then
      -- Its session_id is the one cosmic gave (--session-id or --resume): the resume command, the transcript and the
      -- answers' file all go by that.
      s.model = Json.string_of(o["model"]) or s.model
      return {}, "view"
    elseif subtype == "status" and o["status"] == "requesting" and s.state ~= "blocked" then
      if s.state ~= "working" then
        s.state = "working"
        return {}, "view"
      end
    end
    return {}, ""
  elseif kind == "stream_event" then
    local event = Json.object_of(o["event"]) or {}
    local etype = Json.string_of(event["type"])
    if etype == "content_block_delta" then
      local delta = Json.object_of(event["delta"]) or {}
      local text = Json.string_of(delta["text"])
      if delta["type"] == "text_delta" and text ~= nil then
        s.live[#s.live + 1] = text
        return {}, "live"
      end
    elseif etype == "message_start" then
      local message = Json.object_of(event["message"]) or {}
      local usage = Json.object_of(message["usage"]) or {}
      local used = (Json.integer_of(usage["input_tokens"]) or 0) + (Json.integer_of(usage["cache_read_input_tokens"]) or 0) +
        (Json.integer_of(usage["cache_creation_input_tokens"]) or 0)
      if used > 0 then s.context = used end
      local model = Json.string_of(message["model"])
      if model ~= nil then s.model = model end
    end
    return {}, ""
  elseif kind == "assistant" or kind == "user" then
    local message = Json.object_of(o["message"])
    if message == nil then return {}, "" end
    if kind == "assistant" then s.live = {} end
    add(s, message, when)
    return {}, "view"
  elseif kind == "control_request" then
    local id = Json.string_of(o["request_id"]) or ""
    local request = Json.object_of(o["request"]) or {}
    if request["subtype"] ~= "can_use_tool" then
      return { control_response(id, nil, "cosmic does not answer " .. tostring(request["subtype"])) }, ""
    end
    local input = Json.object_of(request["input"]) or {}
    local tool = Json.string_of(request["tool_name"]) or "tool"
    -- The line answers one question at a time; Claude Code asks the rest again, one each.
    if tool == "AskUserQuestion" and #(Json.array_of(input["questions"]) or {}) > 1 then
      return { control_response(id, { behavior = "deny",
        message = "This person's screen answers one question at a time: ask each question on its own." }) }, ""
    end
    local ask: Ask = { n = s.next_ask, request = id, tool = tool, input = input,
      suggestions = request["permission_suggestions"], use = Json.string_of(request["tool_use_id"]) }
    s.next_ask = s.next_ask + 1
    s.asks[#s.asks + 1] = ask
    s.state = "blocked"
    return {}, "view"
  elseif kind == "control_cancel_request" then
    local id = Json.string_of(o["request_id"])
    for i, ask in ipairs(s.asks) do
      if ask.request == id then
        table.remove(s.asks, i)
        break
      end
    end
    if #s.asks == 0 and s.state == "blocked" then s.state = "working" end
    return {}, "view"
  elseif kind == "result" then
    -- One turn ended; a prompt queued during it starts the next, so the chat stays working until none is left.
    s.live = {}
    s.asks = {}
    s.turns = math.max(0, s.turns - 1)
    if s.stopping then
      -- A stopped turn takes the prompts queued behind it with it.
      s.turns = 0
      s.error = nil
      s.note = "stopped"
    elseif o["is_error"] == true then
      s.error = Json.string_of(o["result"]) or Json.string_of(o["subtype"]) or "the turn failed"
    else
      s.error = nil
    end
    if s.turns > 0 then
      s.state = "working"
    else
      s.stopping = false
      s.state = if s.error ~= nil then "error" else "idle" end
    end
    return {}, "view"
  end
  return {}, ""
end

--- The place of the ask numbered `n` (the oldest where nil); 0 where none waits.
local function ask_at(s: State, n?: integer): integer
  for i, ask in ipairs(s.asks) do
    if n == nil or ask.n == n then return i end
  end
  return 0
end

--- The question of an AskUserQuestion call, and its options' labels.
local function question_of(ask: Ask): string?, {string}
  local first = Json.object_of((Json.array_of(ask.input["questions"]) or {})[1])
  if first == nil then return nil, {} end
  local labels: mut {string} = {}
  for _, option in ipairs(Json.array_of(first["options"]) or {}) do
    local label = Json.string_of((Json.object_of(option) or {})["label"])
    if label ~= nil then labels[#labels + 1] = label end
  end
  return Json.string_of(first["question"]), labels
end

--- Keeps how the person answered `ask`: `word` (allowed, always allowed, denied, answered, stopped) and the words
--- they gave.
local function record(s: State, ask: Ask, word: string, said?: string, at?: integer)
  local use = ask.use
  if use == nil then return end
  local when = at or now_seconds()
  local kept: mut {string: Json.Value} = { answer = word, at = when }
  if said ~= nil and said:match("%S") ~= nil then kept["said"] = said end
  s.asked[use] = kept
  s.asked_changed = true
end

--- The answers kept in `s.asked`, as the file cosmic saves them in: a JSON line {use, answer, said, at} each, sorted.
--- Only the answers to asks of the messages held are kept ([`Bridge.trim`]), so the file stays small.
function Bridge.asked_text(s: State): string
  local uses: mut {string} = {}
  for use in pairs(s.asked) do
    uses[#uses + 1] = use
  end
  table.sort(uses)
  local lines: mut {string} = {}
  for _, use in ipairs(uses) do
    local line: mut {string: Json.Value} = { use = use }
    for k, v in pairs(Json.object_of(s.asked[use]) or {}) do
      line[k] = v
    end
    lines[#lines + 1] = encoded(line)
  end
  return table.concat(lines, "\n") .. (if #lines > 0 then "\n" else "" end)
end

--- Takes the answers saved ([`Bridge.asked_text`]) into `s`, keeping only those to asks of the messages it holds.
function Bridge.load_asked(s: State, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local use = if o ~= nil then Json.string_of(o["use"]) else nil end
    if o ~= nil and use ~= nil then
      local kept: mut {string: Json.Value} = { answer = Json.string_of(o["answer"]) or "answered",
        at = Json.integer_of(o["at"]) or 0 }
      local said = Json.string_of(o["said"])
      if said ~= nil then kept["said"] = said end
      s.asked[use] = kept
    end
  end
  local held: mut {string: boolean} = {}
  for _, m in ipairs(s.messages) do
    for _, one in ipairs(Json.array_of((Json.object_of(m) or {})["content"]) or {}) do
      local block = Json.object_of(one) or {}
      local use = Json.string_of(block["id"])
      if block["type"] == "tool_use" and use ~= nil then held[use] = true end
    end
  end
  if #s.messages == 0 then return end
  for use in pairs(s.asked) do
    if held[use] == nil then
      s.asked[use] = nil
      s.asked_changed = true
    end
  end
end

local function answer(s: State, ask: Ask, i: integer, response: {string: Json.Value}, word: string, said?: string,
                      at?: integer): {string}
  record(s, ask, word, said, at)
  table.remove(s.asks, i)
  if #s.asks == 0 and s.state == "blocked" then s.state = "working" end
  s.note = nil
  return { control_response(ask.request, response) }
end

--- Takes one line the person typed (the mod sends each with `hc send`): the lines to write to Claude Code. /allow,
--- /always and /deny [why] answer the ask they number, or the oldest; /answer picks an option of a question; /stop
--- interrupts the turn, denying each ask first. Any other line, a slash command for Claude Code too, answers the
--- oldest waiting ask, as Claude Code's own "tell Claude what to do differently" does: it denies it with the line as
--- the reason, or answers a question with it. With no ask waiting, it is a prompt, and `read` reads the files it
--- attaches ([`Attach.expand`]).
function Bridge.typed(s: State, line: string, at?: integer, read?: Attach.Read): {string}
  local word, rest = line:match("^(/%a+)%s*(.-)%s*$")
  if word == "/allow" or word == "/always" or word == "/deny" or word == "/answer" then
    local number, more = (rest or ""):match("^(%d*)%s*(.-)$")
    local i = ask_at(s, math.tointeger(tonumber(number or "")))
    local ask = s.asks[i]
    if ask == nil then
      s.note = "nothing waits for " .. word
      return {}
    end
    if word == "/deny" then
      local why = if more ~= nil and more ~= "" then "The person denied this: " .. more else "The person denied this." end
      return answer(s, ask, i, { behavior = "deny", message = why }, "denied", more, at)
    end
    local input: mut {string: Json.Value} = {}
    for k, v in pairs(ask.input) do
      input[k] = v
    end
    if word == "/answer" then
      local question, labels = question_of(ask)
      local pick = more or ""
      local n = math.tointeger(tonumber(pick))
      if n ~= nil and labels[n] ~= nil then pick = labels[n] end
      if question == nil or pick == "" then
        s.note = "/answer takes the ask's number and an option"
        return {}
      end
      input["answers"] = { [question] = pick }
      return answer(s, ask, i, { behavior = "allow", updatedInput = input }, "answered", pick, at)
    end
    local response: mut {string: Json.Value} = { behavior = "allow", updatedInput = input }
    local suggestions = ask.suggestions
    local always = word == "/always" and suggestions ~= nil
    if always and suggestions ~= nil then response["updatedPermissions"] = suggestions end
    return answer(s, ask, i, response, if always then "always allowed" else "allowed" end, nil, at)
  elseif word == "/stop" then
    -- Claude Code waits for an answer to each permission it asked for, so each is denied first, stopping the turn.
    local out: mut {string} = {}
    for _, ask in ipairs(s.asks) do
      record(s, ask, "stopped", nil, at)
      out[#out + 1] = control_response(ask.request, { behavior = "deny", message = "The person stopped the turn.",
        interrupt = true })
    end
    s.asks = {}
    if s.state == "working" or s.state == "blocked" then s.stopping = true end
    local id = "cosmic-" .. tostring(s.next_request)
    s.next_request = s.next_request + 1
    out[#out + 1] = encoded({ type = "control_request", request_id = id, request = { subtype = "interrupt" } })
    return out
  end
  local waiting = s.asks[1]
  if waiting ~= nil then
    local ask = waiting
    local question = question_of(ask)
    if ask.tool == "AskUserQuestion" and question ~= nil then
      local input: mut {string: Json.Value} = {}
      for k, v in pairs(ask.input) do
        input[k] = v
      end
      input["answers"] = { [question] = line }
      return answer(s, ask, 1, { behavior = "allow", updatedInput = input }, "answered", line, at)
    end
    return answer(s, ask, 1, { behavior = "deny", message = "The person denied this: " .. line }, "denied", line, at)
  end
  local when = at or now_seconds()
  -- Files the mod attached (`[attach /path]` lines) are read here: a text file's words and each file's line go in
  -- the prompt's text, and images as image blocks after it, as Claude Code's stream-json takes them.
  local content: Json.Value = line
  if read ~= nil then
    local text, images = Attach.expand(line, read)
    content = text
    if #images > 0 then
      local blocks: mut {Json.Value} = { { type = "text", text = text } }
      for _, image in ipairs(images) do
        blocks[#blocks + 1] = Image.block(image)
      end
      content = Json.array(blocks)
    end
  end
  s.messages[#s.messages + 1] = { role = "user", content = content }
  s.ats[#s.ats + 1] = when
  Bridge.trim(s)
  s.turns = s.turns + 1
  s.state = "working"
  s.error = nil
  s.note = nil
  return { encoded({ type = "user", session_id = s.session, message = { role = "user", content = content } }) }
end

--- What the view shows of the oldest ask: {n, tool, summary, code = {lang, text}, choices = {{label, call}}, waiting =
--- how many asks wait, typing = what a typed line does}; nil where none waits.
function Bridge.ask_view(s: State): Json.Value?
  local ask = s.asks[1]
  if ask == nil then return nil end
  local summary, lang, code = Herdr.tool(ask.tool, ask.input)
  local n = tostring(ask.n)
  local choices: mut {Json.Value} = {}
  local question, labels = question_of(ask)
  if ask.tool == "AskUserQuestion" and question ~= nil then
    summary = question
    for i, label in ipairs(labels) do
      choices[#choices + 1] = { label = label, call = "/answer " .. n .. " " .. tostring(i) }
    end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. n }
  else
    choices[#choices + 1] = { label = "Allow", call = "/allow " .. n }
    if #(Json.array_of(ask.suggestions) or {}) > 0 then
      choices[#choices + 1] = { label = "Always", call = "/always " .. n }
    end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. n }
  end
  local view: {string: Json.Value} = { n = ask.n, tool = ask.tool, summary = summary, code = { lang = lang, text = code },
    choices = Json.array(choices), waiting = #s.asks,
    typing = if ask.tool == "AskUserQuestion" then "Or type an answer" else "Or type what to do instead" end }
  return view
end

--- Takes the conversation of a Claude Code transcript (its session JSONL) into `s`: its prompts and replies in order,
--- a reply's blocks joined, a subagent's left out, each at its record's timestamp; the newest only ([`Bridge.trim`]).
function Bridge.load_history(s: State, text: string)
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    local kind = if o ~= nil then o["type"] else nil end
    if o ~= nil and (kind == "user" or kind == "assistant") and o["isSidechain"] ~= true and o["isMeta"] ~= true then
      local message = Json.object_of(o["message"])
      local stamp = Json.string_of(o["timestamp"])
      local ns = if stamp ~= nil then (Time.parse_rfc3339(stamp)) else nil end
      if message ~= nil then
        add(s, message, if ns ~= nil then ns // Clock.seconds(1) else 0 end)
        -- The model line shows the last model that answered, until Claude Code's start says which it runs.
        local model = Json.string_of(message["model"])
        if kind == "assistant" and model ~= nil and model:sub(1, 1) ~= "<" then s.model = model end
      end
    end
  end
end

--- Where Claude Code keeps session `id`'s transcript: under its config directory (CLAUDE_CONFIG_DIR, else
--- ~/.claude), in projects/ by the working directory, else in whichever project directory holds it.
function Bridge.transcript(env: function(name: string): string?, here: string, id: string): string?
  local config = env("CLAUDE_CONFIG_DIR")
  local home = env("HOME")
  if config == nil or config == "" then
    if home == nil then return nil end
    config = home .. "/.claude"
  end
  local projects = config .. "/projects"
  local name = id .. ".jsonl"
  local direct = projects .. "/" .. here:gsub("[^%w]", "-") .. "/" .. name
  local found, _ = Fs.stat(direct)
  if found ~= nil then return direct end
  local dirs, _ = Fs.list(projects)
  for _, dir in ipairs(dirs or {}) do
    local path = projects .. "/" .. dir .. "/" .. name
    local there, _ = Fs.stat(path)
    if there ~= nil then return path end
  end
  return nil
end

--- Reads `stream` a line at a time into `each` until its end: nil there, else why it could not.
local function read_lines(stream: Stream.Reader, each: function(line: string)): string?
  local lines = Stream.lines(stream, MAX_LINE)
  while true do
    local line, why = lines:read()
    if line == false then return nil end
    if line == nil then
      if why.kind ~= "cancelled" then return tostring(why) end
      local _, _ = Clock.sleep(Clock.seconds(1) // 50)
    else
      each(line)
    end
  end
end

--- The bytes left of `held`, the bytes typed so far, and the next input in them: a line (a bracketed paste, its lines in
--- `pasting` meanwhile, joined into one), "\27" for a lone Esc, or nil where `held` holds no whole one yet. An Esc
--- that ends `held` may begin a paste mark or a key whose bytes come in the next read: it is Esc only when `quiet`
--- says none came. Esc [ and Esc O begin keys and marks, not Esc.
---
---     local rest, line = Bridge.split("hi\nthere", {}, false)
---     assert(line == "hi" and rest == "there")
function Bridge.split(held: string, pasting: mut {string}, quiet: boolean): string, string?
  local rest = held
  while rest ~= "" do
    if rest:sub(1, 1) == "\27" then
      if #rest == 1 and not quiet then return rest, nil end
      local after = rest:sub(2, 2)
      if after ~= "[" and after ~= "O" then return rest:sub(2), "\27" end
    end
    local nl = rest:find("\n", 1, true)
    if nl == nil then return rest, nil end
    local typed = rest:sub(1, nl - 1):gsub("\r$", "")
    rest = rest:sub(nl + 1)
    local line = Herdr.joined(pasting, typed)
    if line ~= nil and not line:match("^%s*$") then return rest, line end
  end
  return rest, nil
end

--- Takes back the prompt [`Bridge.typed`] just added, which could not be sent.
function Bridge.take_back(s: State)
  table.remove(s.messages)
  table.remove(s.ats)
  s.turns = math.max(0, s.turns - 1)
  if s.turns == 0 and s.state == "working" then s.state = "idle" end
end

--- The last lines Claude Code wrote to standard error, kept to say why it failed.
local MOST_STDERR <const> = 20

--- `cosmic agent bridge [--resume id] [--model m] [--effort e] [prompt...]`: Claude Code in this herdr terminal,
--- drawn by cosmic's herdr mod. Words given are the first prompt. A resume of a session with no transcript yet (it
--- never took a prompt) starts it anew under the same id.
function Bridge.chat(r: Base.Run, got: Flags.Parsed): integer
  local found, _ = Proc.find("claude")
  if found == nil then
    r.complain("bridge: no claude program on PATH")
    return REFUSED
  end
  local terminal = r.io.env("HC_TERMINAL_ID")
  if terminal == nil or terminal == "" then
    r.complain("bridge: runs in a herdr terminal, which draws it with cosmic's mod; in a plain terminal run claude")
    return REFUSED
  end
  local id = got.values["--resume"]
  if id ~= nil and id:match("^%x+%-%x+%-%x+%-%x+%-%x+$") == nil then
    r.complain("bridge: --resume takes a Claude Code session id (a UUID), not " .. id)
    return REFUSED
  end
  if id == nil then
    local made, why = Rand.uuid()
    if made == nil then
      r.complain("bridge: " .. tostring(why))
      return FAILED
    end
    id = made
  end
  local session: string = id
  local here = cwd(r)
  local s = Bridge.new(session)
  local transcript = Bridge.transcript(r.io.env, here, session)
  local history = if transcript ~= nil then (Fs.read(transcript)) else nil end
  if history ~= nil then Bridge.load_history(s, history) end
  -- How the person answered each ask is kept beside cosmic's other data, as Claude Code's transcript has no record
  -- of it, so a resumed chat shows it again.
  local asked_path: string? = nil
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  if data ~= nil then
    local made, _ = Fs.mkdirs(data .. "/agent/claude", 0x1c0)
    if made then asked_path = data .. "/agent/claude/" .. session .. ".asked.jsonl" end
  end
  local saved = if asked_path ~= nil and history ~= nil then (Fs.read(asked_path)) else nil end
  if saved ~= nil then Bridge.load_asked(s, saved) end
  local program = Base.tool_program()
  local view = Session.herdr(r, { program, "agent", "bridge", "--resume", session })
  if view == nil then
    r.complain("bridge: no herdr terminal")
    return FAILED
  end
  local here_view: Herdr.Here = view
  local target = Usage.target(Base.env_of(r)("CONTEXT_TARGET"))
  local function show(now: boolean)
    here_view.show({ terminal = here_view.terminal, cwd = here, model = s.model, effort = got.values["--effort"],
      state = if s.state == "blocked" then "working" else s.state end, error = s.error, note = s.note,
      live = if #s.live > 0 then table.concat(s.live) else nil end, messages = s.messages, ats = s.ats, asked = s.asked,
      dropped = s.dropped, title = s.title, context = s.context, target = target, ask = Bridge.ask_view(s),
      program = program, agent = "Claude Code" }, now)
  end
  local reported = ""
  local function status()
    local state: Herdr.State = if s.state == "ended" then "clear" elseif s.state == "blocked" then "blocked" elseif
      s.state == "working" then "working" elseif s.state == "error" then "error" else "idle" end
    if state ~= reported then
      reported = state
      here_view.report.status(state, if state == "error" then s.error else nil end)
    end
  end
  here_view.report.resume(0)
  -- Bracketed paste: a prompt of several lines that hc send pastes comes as one.
  local _, _ = put("\27[?2004h")
  local tty = Proc.is_tty(Fs.stdin)
  local function stty(mode: string)
    local program_stty, _ = Proc.find("stty")
    if not tty or program_stty == nil then return end
    -- In a group of its own it would be a background job, stopped (SIGTTOU) as it sets the terminal.
    local _, _ = Child.run({ program_stty, mode }, { timeout_ns = Clock.seconds(5), process_group = false })
  end
  stty("-icanon")
  status()
  show(true)
  -- The terminal reads a byte at a time (stty -icanon), so Esc, which herdr's stop key (`hc interrupt`) presses,
  -- comes at once. `next_input` waits for the next input ([`Bridge.split`]): a line, "\27" for Esc, nil at the end
  -- of input (the terminal closed: with -icanon, Ctrl-D is a byte, not the end; or the terminal failed: `lost` says
  -- why), "" once `still` says to stop waiting.
  local held = ""
  local pasting: mut {string} = {}
  local lost: string? = nil
  local function next_input(still: function(): boolean): string?
    local quiet = false
    while true do
      local rest, input = Bridge.split(held, pasting, quiet)
      held = rest
      if input ~= nil then return input end
      if not still() then return "" end
      -- An Esc at the end may begin a paste mark split across reads: it counts once no more bytes come.
      local esc = held:sub(-1) == "\27"
      local ready, _ = Poll.readable(Fs.stdin, if esc then Clock.seconds(1) // 20 else Clock.seconds(1) // 4 end)
      if ready then
        local chunk, why = Fs.take(Fs.stdin, 4096)
        if chunk == nil then lost = "reading the terminal: " .. tostring(why) end
        if chunk == nil or chunk == "" then return nil end
        held = held .. chunk
        quiet = false
      else
        quiet = esc
      end
    end
  end
  -- Each turn of this loop runs one Claude Code. Only the person ends the chat for good (/exit, or the terminal's
  -- end): then herdr forgets it. A signal, or a terminal that fails, ends it for herdr to start again. Claude Code
  -- ending by itself leaves the chat open, saying why; the next line starts Claude Code again, as its first prompt.
  local first = if #got.words > 0 then table.concat(got.words, " ") else nil end
  local by_person = false
  local signalled = false
  while true do
    local resume = history ~= nil or Bridge.transcript(r.io.env, here, session) ~= nil
    local started, start_why = Child.start(Bridge.argv({ program = found, session = session, resume = resume,
      model = got.values["--model"], effort = got.values["--effort"] }), { timeout_ns = Child.FOREVER,
        stdin = "stream", stdout = "stream", stderr = "stream", cwd = here })
    local failed: string? = if started == nil then "starting Claude Code: " .. tostring(start_why) else nil end
    if started ~= nil then
      local child = started
      local ended = false
      local stderr: mut {string} = {}
      local result: Child.Result? = nil
      -- Writes `lines` to Claude Code; false, the chat's end with why, where it cannot.
      local function send(lines: {string}): boolean
        local stdin = child.stdin_stream
        if ended or stdin == nil then return false end
        for _, line in ipairs(lines) do
          local wrote, why = stdin:write(line .. "\n")
          if wrote == nil then
            failed = "writing to Claude Code: " .. tostring(why)
            ended = true
            return false
          end
        end
        local path = asked_path
        if path ~= nil and s.asked_changed then
          s.asked_changed = false
          local _, _ = Fs.write(path, Bridge.asked_text(s), 0x180)
        end
        return true
      end
      -- A line the person typed, to Claude Code; one it cannot take waits for the next Claude Code.
      local function deliver(line: string)
        if ended then
          first = line
          return
        end
        local before = #s.messages
        if not send(Bridge.typed(s, line, nil, Attach.read)) then
          if #s.messages > before then Bridge.take_back(s) end
          first = line
        end
        status()
        show(true)
      end
      Poll.run(function()
        -- Ctrl-C stops the turn, not cosmic; SIGTERM ends the chat. A caught signal stays on its guard, failing
        -- each read and write of the child's streams, so each is taken on a guard of its own, closed once it has one.
        local guard: Signal.Guard? = (Signal.guard())
        local signals = Poll.spawn(function()
          while not ended do
            local g = guard
            if g == nil then break end
            local signal, _ = g:wait(Clock.seconds(1))
            if signal ~= nil then
              local _, _ = g:release()
              guard = (Signal.guard())
              if signal == 15 then
                signalled = true
                ended = true
              else
                send(Bridge.typed(s, "/stop"))
              end
            end
          end
        end)
        local errors = Poll.spawn(function()
          read_lines(assert(child.stderr_stream), function(line: string)
            stderr[#stderr + 1] = line
            if #stderr > MOST_STDERR then table.remove(stderr, 1) end
          end)
        end)
        local pump = Poll.spawn(function()
          local why = read_lines(assert(child.stdout_stream), function(line: string)
            local back, changed = Bridge.take(s, line)
            send(back)
            status()
            if changed ~= "" then show(changed ~= "live") end
          end)
          if why ~= nil and failed == nil then failed = "reading Claude Code: " .. why end
          ended = true
        end)
        local prompt = first
        first = nil
        if prompt ~= nil then deliver(prompt) end
        while not ended do
          local input = next_input(function(): boolean return not ended end)
          if input == nil or input == "/exit" then
            by_person = lost == nil
            break
          elseif input == "\27" then
            send(Bridge.typed(s, "/stop"))
          elseif input ~= "" then
            deliver(input)
          end
        end
        -- Claude Code finishes a turn under way before it reads the end of its input: stop it first, and end it
        -- if it is still there a few seconds later, so no second Claude Code runs on this session after a restart.
        local stopping = not ended
        if stopping and (s.state == "working" or s.state == "blocked") then
          send(Bridge.typed(s, "/stop"))
        end
        ended = true
        local stdin = child.stdin_stream
        if stdin ~= nil then local _, _ = stdin:close() end
        result = (child:wait(Clock.seconds(5)))
        local _, _ = pump:join()
        local _, _ = errors:join()
        local _, _ = signals:join()
        local g = guard
        if g ~= nil then local _, _ = g:release() end
      end)
      if not by_person and not signalled and lost == nil and failed == nil then
        local done = result
        local how = if done == nil then "ended" elseif done.signal ~= nil then "ended by signal " ..
            tostring(done.signal) elseif done.ok then "ended" else "exited " .. tostring(done.code) end
        failed = "Claude Code " .. how .. (if #stderr > 0 then ": " .. table.concat(stderr, "\n") else "" end)
      end
    end
    local why = failed
    if by_person or signalled or lost ~= nil or why == nil then break end
    s.state, s.error, s.note = "error", why, "type to start Claude Code again"
    s.asks, s.turns, s.stopping, s.live = {}, 0, false, {}
    status()
    show(true)
    -- Wait for the next line; SIGTERM still ends the chat, and Ctrl-C does nothing here.
    local again: string? = first
    Poll.run(function()
      local waiting = again == nil
      local guard: Signal.Guard? = (Signal.guard())
      local watcher = Poll.spawn(function()
        while waiting do
          local g = guard
          if g == nil then break end
          local signal, _ = g:wait(Clock.seconds(1) // 4)
          if signal ~= nil then
            local _, _ = g:release()
            guard = (Signal.guard())
            if signal == 15 then
              signalled = true
              waiting = false
            end
          end
        end
      end)
      while waiting do
        local input = next_input(function(): boolean return waiting end)
        if input ~= "\27" and input ~= "" then
          again = input
          waiting = false
        elseif input == "" then
          break
        end
      end
      waiting = false
      local _, _ = watcher:join()
      local g = guard
      if g ~= nil then local _, _ = g:release() end
    end)
    if signalled or lost ~= nil then break end
    local line = again
    if line == nil or line == "/exit" then
      by_person = true
      break
    end
    first = line
    s.error, s.note = nil, nil
  end
  stty("icanon")
  local _, _ = put("\27[?2004l")
  if by_person then
    here_view.report.forget()
    -- The chat is over: its answers go with it (Claude Code keeps its own transcript).
    local path = asked_path
    if path ~= nil then local _, _ = Fs.remove(path) end
  end
  s.state = "ended"
  status()
  show(true)
  return OK
end

return Bridge
