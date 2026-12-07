--- `cosmic agent bridge` (bridge mode): Claude Code, drawn by a frontend (herdr's cosmic mod). Cosmic runs `claude -p` as
--- its child in stream-json mode and speaks its control protocol: the prompts typed in the terminal (a frontend pastes
--- them) go to it as user messages, its messages and streamed words come back as JSON, and each permission it asks
--- for waits in the view as an ask the person answers ([`BridgeState.typed`]). Cosmic writes the same chat as `chat` does
--- ([`ChatView.view`]) for the frontend [`Fronts.open`] picks, tells it what the chat does, and asks it to start
--- `cosmic agent bridge --resume <id>` again where it loses the chat; it forgets that only when the person ends the
--- chat. A resumed chat reads its earlier messages from Claude Code's transcript once, and the answers to its asks
--- from cosmic's own record of them. With no frontend it refuses: nothing would draw it.
---
---
--- The steps are kept apart from the process, in [`cmd.cosmic.agent.bridge_state`]: a test drives them with lines.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local Fronts = require("cmd.cosmic.agent.fronts")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Rand = require("cosmic.rand")
local Stream = require("cosmic.stream")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Name = require("cmd.cosmic.agent.name")
local Defaults = require("cmd.cosmic.agent.defaults")
local Login = require("cmd.cosmic.agent.login")
local Usage = require("cmd.cosmic.agent.web.usage")
local BridgeState = require("cmd.cosmic.agent.bridge_state")
local ChatState = require("cmd.cosmic.agent.chat_state")

--- The kind of agent this process hosts: what its helpers and asks are ([`Kinds.Kind`]).
local KIND <const> = Kinds.BRIDGE

local record Bridge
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

  --- The effort Claude Code asks for by itself; see [`Bridge.effort`].
  EFFORT: string

  --- One Claude Code session kept for a folder ([`Bridge.sessions`]): its id, its title, when it last changed (ms).
  record Kept
    id: string
    title: string
    at: integer
  end
end

local FAILED = Base.FAILED
local REFUSED = Base.REFUSED
local cwd = Base.cwd

--- The longest line Claude Code may write.
local MAX_LINE <const> = 16 * 1024 * 1024

--- The command line that starts Claude Code for `s`: print mode, JSON lines both ways, streamed words, each prompt
--- echoed as Claude Code takes it, and its permission prompts asked of cosmic on standard input.
function Bridge.argv(s: Bridge.Start): {string}
  local argv: mut {string} = { s.program, "-p", "--input-format", "stream-json", "--output-format", "stream-json",
    "--verbose", "--include-partial-messages", "--replay-user-messages", "--permission-prompt-tool", "stdio" }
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

--- The command line that asks the agent (`program`, of kind `kind`) for helper `name` ([`Kinds.HELPERS`]: "name"
--- or "summarize"), the chat's words on standard input; nil where the kind offers none.
function Bridge.helper_argv(kind: Kinds.Kind, program: string, name: string): {string}?
  local once, helper = kind.once, Kinds.HELPERS[name]
  if once == nil or helper == nil then return nil end
  return once(program, helper.system)
end

--- Claude Code's effort when the chat names none: effortLevel in its settings.json (under CLAUDE_CONFIG_DIR, else
--- ~/.claude), else the effort Claude Code 2.1 asks of every model by itself (medium, seen in its requests).
Bridge.EFFORT = "medium"

function Bridge.effort(env: function(name: string): string?): string
  local config = env("CLAUDE_CONFIG_DIR")
  if config == nil or config == "" then
    local home = env("HOME")
    if home == nil then return Bridge.EFFORT end
    config = home .. "/.claude"
  end
  local text = Fs.read(config .. "/settings.json")
  local o = if text ~= nil then Json.object_of((Json.decode(text))) else nil end
  local level = if o ~= nil then Json.string_of(o["effortLevel"]) else nil end
  if level ~= nil and level ~= "" then return level end
  return Bridge.EFFORT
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

-- The title of a Claude Code transcript from its first `most` bytes: its own title (custom-title, ai-title, a
-- summary), else its first prompt's first line; "" where there is none.
local function transcript_title(text: string): string
  local first = ""
  for line in text:gmatch("[^\n]+") do
    local o = Json.object_of((Json.decode(line)))
    if o ~= nil then
      local kind = Json.string_of(o["type"])
      local own = Json.string_of(o["customTitle"]) or Json.string_of(o["aiTitle"]) or
        (if kind == "summary" then Json.string_of(o["summary"]) else nil end)
      if own ~= nil and own ~= "" then return own end
      if first == "" and kind == "user" and o["isSidechain"] ~= true then
        local content = Json.object_of(o["message"]) and Json.object_of(o["message"])!["content"]
        if content is string and content:sub(1, 1) ~= "<" then
          first = content:match("^%s*([^\n]*)") or ""
        end
      end
    end
  end
  return first
end

--- The Claude Code sessions kept for `folder` (its transcripts, under CLAUDE_CONFIG_DIR or ~/.claude), newest first,
--- at most `most`: each titled as the bridge named it (`<data>/agent/claude/<id>.title`), else as its transcript says.
function Bridge.sessions(env: function(name: string): string?, data: string?, folder: string, most: integer): {Bridge.Kept}
  local config = env("CLAUDE_CONFIG_DIR")
  if config == nil or config == "" then
    local home = env("HOME")
    if home == nil then return {} end
    config = home .. "/.claude"
  end
  local dir = config .. "/projects/" .. folder:gsub("[^%w]", "-")
  local found: mut {Bridge.Kept} = {}
  for _, name in ipairs((Fs.list(dir)) or {}) do
    local id = name:match("^([%x%-]+)%.jsonl$")
    local st, _ = Fs.stat(dir .. "/" .. name)
    if id ~= nil and st ~= nil then
      found[#found + 1] = { id = id, title = "", at = st.mtime * 1000 }
    end
  end
  table.sort(found, function(a: Bridge.Kept, b: Bridge.Kept): boolean return a.at > b.at end)
  local out: mut {Bridge.Kept} = {}
  for i, one in ipairs(found) do
    if i > most then break end
    local named = if data ~= nil then (Fs.read(data .. "/agent/claude/" .. one.id .. ".title", 1024)) else nil end
    local title = if named ~= nil then (named:gsub("%s+$", "")) else "" end
    if title == "" then
      local head, _ = Fs.read(dir .. "/" .. one.id .. ".jsonl", 64 * 1024)
      title = if head ~= nil then transcript_title(head) else "" end
    end
    -- A transcript with no prompt is a session that never began: nothing to open again.
    if title ~= "" then out[#out + 1] = { id = one.id, title = title, at = one.at } end
  end
  return out
end

--- The last lines Claude Code wrote to standard error, kept to say why it failed.
local MOST_STDERR <const> = 20

--- `cosmic agent bridge [--resume id] [--model m] [--effort e] [prompt...]`: Claude Code in this terminal, drawn by
--- its frontend. Words given are the first prompt. A resume of a session with no transcript yet (it
--- never took a prompt) starts it anew under the same id.
function Bridge.chat(r: Base.Run, got: Flags.Parsed): integer
  local found, _ = Proc.find("claude")
  if found == nil then
    r.complain("bridge: no claude program on PATH")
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
  -- The frontend first: with none, nothing would draw the chat, so it reads and writes nothing.
  local program = Base.tool_program()
  -- The effort named goes with the chat when herdr starts it again; the model comes back from the transcript.
  local named_effort = got.values["--effort"]
  local again_argv: {string} = if named_effort ~= nil
    then { program, "agent", "bridge", "--resume", session, "--effort", named_effort }
    else { program, "agent", "bridge", "--resume", session } end
  local view, front_why = Fronts.open(r, again_argv, nil, KIND.app)
  if view == nil then
    r.complain("bridge: " .. (if front_why ~= "" then front_why else
      "no frontend reads this chat (a herdr terminal, or COSMIC_CHAT_DIR and COSMIC_CHAT_NAME); in a plain terminal run claude" end))
    return REFUSED
  end
  local here_view: ChatFiles.Chat = view
  local here = cwd(r)
  local s = BridgeState.new(session)
  s.login = function(line: string): string
    return if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
  end
  local transcript = Bridge.transcript(r.io.env, here, session)
  local history = if transcript ~= nil then (Fs.read(transcript)) else nil end
  if history ~= nil then BridgeState.load_history(s, history) end
  -- How the person answered each ask is kept beside cosmic's other data, as Claude Code's transcript has no record
  -- of it, so a resumed chat shows it again.
  local asked_path: string? = nil
  -- And so is its title, where the namer or the person gave one.
  local title_path: string? = nil
  -- And what it does now, the summarize helper's line.
  local summary_path: string? = nil
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  if data ~= nil then
    local made, _ = Fs.mkdirs(data .. "/agent/claude", 0x1c0)
    if made then
      asked_path = data .. "/agent/claude/" .. session .. ".asked.jsonl"
      title_path = data .. "/agent/claude/" .. session .. ".title"
      summary_path = data .. "/agent/claude/" .. session .. ".doing"
    end
  end
  local saved = if asked_path ~= nil and history ~= nil then (Fs.read(asked_path)) else nil end
  if saved ~= nil then ChatState.load_asked(s, saved) end
  local kept_title = if title_path ~= nil and history ~= nil then (Fs.read(title_path)) else nil end
  local kept_summary = if summary_path ~= nil and history ~= nil then (Fs.read(summary_path)) else nil end
  if kept_summary ~= nil then s.summary = kept_summary:match("^%s*(.-)%s*$") end
  local kept_name = Name.rename("/rename " .. (kept_title or ""))
  if kept_name ~= nil and kept_name ~= "" and not s.named then
    s.title, s.named = kept_name, true
  end
  local function save_title()
    local path = title_path
    local title = s.title
    if path ~= nil and s.title_changed and title ~= nil then
      s.title_changed = false
      local _, _ = Fs.write(path, title .. "\n", 0x180)
    end
  end
  local effort = named_effort or Bridge.effort(r.io.env)
  local saved_summary = s.summary
  -- Claude Code as a backend of the chat loop: each link is one Claude Code child.
  local connect_of = function(io: ChatLoop.Io): (ChatLoop.Link?, string)
    local resume = history ~= nil or Bridge.transcript(r.io.env, here, session) ~= nil
    local started, start_why = Child.start(Bridge.argv({ program = found, session = session, resume = resume,
      model = got.values["--model"], effort = got.values["--effort"] }), { timeout_ns = Child.FOREVER,
        stdin = "stream", stdout = "stream", stderr = "stream", cwd = here })
    if started == nil then return nil, "starting Claude Code: " .. tostring(start_why) end
    local child = started
    local stderr: mut {string} = {}
    -- Writes `lines` to Claude Code; false, the link's end with why, where it cannot.
    local function send(lines: {string}): boolean
      local stdin = child.stdin_stream
      if io.ending() or stdin == nil then return false end
      for _, line in ipairs(lines) do
        local wrote, why = stdin:write(line .. "\n")
        if wrote == nil then
          io.fail("writing to Claude Code: " .. tostring(why))
          return false
        end
      end
      return true
    end
    local link: ChatLoop.Link = {
      typed = function(line: string): boolean
        return send(BridgeState.typed(s, line, nil, Attach.read))
      end,
      -- The prompts an earlier Claude Code never took go to this one first.
      -- Those it took are in the session's transcript by their uuids, and are not sent again.
      start = function()
        local path = Bridge.transcript(r.io.env, here, session)
        local had = if path ~= nil then Fs.read(path) else nil end
        local again = BridgeState.again(s, had or "")
        if #again > 0 then
          s.state = "working"
          send(again)
        elseif s.state == "working" and not s.running and #s.asks == 0 then
          s.state = "idle"
        end
      end,
      pump = function(): string?
        local errors = Poll.spawn(function()
          read_lines(assert(child.stderr_stream), function(line: string)
            stderr[#stderr + 1] = line
            if #stderr > MOST_STDERR then table.remove(stderr, 1) end
          end)
        end)
        local why = read_lines(assert(child.stdout_stream), function(line: string)
          local back, changed = BridgeState.take(s, line)
          send(back)
          io.changed(changed)
        end)
        local _, _ = errors:join()
        return if why ~= nil then "reading Claude Code: " .. why else nil end
      end,
      -- Claude Code finishes a turn under way before it reads the end of its input (the loop stops it first); it
      -- is ended if it is still there a few seconds later, so no second Claude Code runs on this session.
      close = function(): string?
        local stdin = child.stdin_stream
        if stdin ~= nil then local _, _ = stdin:close() end
        local done = (child:wait(Clock.seconds(5)))
        local how = if done == nil then "ended" elseif done.signal ~= nil then "ended by signal " ..
            tostring(done.signal) elseif done.ok then "ended" else "exited " .. tostring(done.code) end
        return "Claude Code " .. how .. (if #stderr > 0 then ": " .. table.concat(stderr, "\n") else "" end)
      end,
    }
    return link, ""
  end
  local helper_of = function(name: string, _system: string, words: string): string?
    local argv = Bridge.helper_argv(KIND, found, name)
    if argv == nil then return nil end
    local done, _ = Child.run(argv, { input = words, cwd = here, stdout = "capture", stderr = "null",
      timeout_ns = Clock.seconds(60) })
    return if done ~= nil and done.ok then done.stdout or "" else nil end
  end
  -- What Claude Code's transcript does not keep, kept beside cosmic's other data for a resume.
  local save_of = function()
    local path = asked_path
    if path ~= nil and s.asked_changed then
      s.asked_changed = false
      local _, _ = Fs.write(path, ChatState.asked_text(s), 0x180)
    end
    save_title()
    local summary, doing = s.summary, summary_path
    if summary ~= nil and summary ~= saved_summary and doing ~= nil then
      saved_summary = summary
      local _, _ = Fs.write(doing, summary .. "\n", 0x180)
    end
  end
  -- The chat is over: its answers go with it (Claude Code keeps its own transcript).
  local ended_of = function(by_person: boolean)
    if not by_person then return end
    local path = asked_path
    if path ~= nil then local _, _ = Fs.remove(path) end
    local named_path = title_path
    if named_path ~= nil then local _, _ = Fs.remove(named_path) end
  end
  local b: ChatLoop.Backend = { kind = KIND, state = s, effort = effort,
    target = Usage.target(Base.env_of(r)("CONTEXT_TARGET")), restart_note = "type to start Claude Code again",
    connect = connect_of, helper = helper_of, save = save_of, ended = ended_of }
  return ChatLoop.run(r, b, here_view, again_argv,
    { first = if #got.words > 0 then table.concat(got.words, " ") else nil end })
end

return Bridge
