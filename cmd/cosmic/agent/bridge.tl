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
local Front = require("cmd.cosmic.agent.front")
local Fronts = require("cmd.cosmic.agent.fronts")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Rand = require("cosmic.rand")
local Stream = require("cosmic.stream")
local Agent = require("cosmic.agent")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Name = require("cmd.cosmic.agent.name")
local Defaults = require("cmd.cosmic.agent.defaults")
local Login = require("cmd.cosmic.agent.login")
local Usage = require("cmd.cosmic.agent.web.usage")
local Upgrade = require("cmd.cosmic.agent.upgrade")
local BridgeState = require("cmd.cosmic.agent.bridge_state")
local ChatState = require("cmd.cosmic.agent.chat_state")
local TermInput = require("cmd.cosmic.agent.term_input")
local ChatTerm = require("cmd.cosmic.agent.chat_term")
local type ChatView = require("cmd.cosmic.agent.chat_view")
local Term = require("cmd.cosmic.agent.term")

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
end

local OK = Base.OK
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

--- The line in `said`, a summing up's answer: its first line, without quotes or a final period, at most the
--- helper's bytes; nil where it is blank or reads as a failure (no sign in, no credit).
---
---     assert(Bridge.summed_by("\"fixing the login redirect.\"\nmore") == "fixing the login redirect")
---     assert(Bridge.summed_by("Not logged in · Please run /login") == nil)
function Bridge.summed_by(said: string): string?
  local line = said:match("^%s*([^\n]*)") or ""
  line = line:gsub("^[%s\"'`]+", ""):gsub("[%s\"'`%.]+$", "")
  local lower = line:lower()
  if line == "" or lower:find("please run /login", 1, true) ~= nil or lower:find("credit balance", 1, true) ~= nil or
      lower:find("api error", 1, true) ~= nil then
    return nil
  end
  local helper = Kinds.HELPERS["summarize"]
  return line:sub(1, if helper ~= nil then helper.most else 120 end)
end

--- The title in `said`, the namer's answer: its first line, without quotes or a final period, where it is a short
--- title ([`Name.ok`]); else nil (a failure such as "Credit balance is too low" names nothing).
---
---     assert(Bridge.named_by("\"fix login redirect.\"\n") == "fix login redirect")
---     assert(Bridge.named_by("Credit balance is too low") == nil)
function Bridge.named_by(said: string): string?
  local line = said:match("^%s*([^\n]*)") or ""
  line = line:gsub("^[%s\"'`]+", ""):gsub("[%s\"'`%.]+$", "")
  if not Name.ok(line) then return nil end
  return line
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
  local view, front_why = Fronts.open(r, again_argv)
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
  local target = Usage.target(Base.env_of(r)("CONTEXT_TARGET"))
  -- The chat drawn in its own terminal too, where it is one: herdr's phone app and its other layouts show only the
  -- terminal ([`ChatTerm`]).
  local tty: ChatTerm.Chat? = nil
  local keys_saved: string? = nil
  if Term.wanted(r.io.env) then
    keys_saved = Term.keys_at_once(Fs.stdin)
    if keys_saved ~= nil then
      tty = ChatTerm.new(Term.new(Term.standard(r.io.env), Term.prompts(s.messages)), Kinds.BRIDGE)
    end
  end
  local function show(now: boolean)
    local c = tty
    if not now and c ~= nil then
      ChatTerm.live(c, if #s.live > 0 then table.concat(s.live) else "" end)
    end
    local messages, ats = ChatState.shown(s)
    local shown: ChatView.View = { terminal = here_view.name, cwd = here, model = s.model, effort = effort,
      state = if s.state == "blocked" then "working" else s.state end, error = s.error, note = s.note,
      live = if #s.live > 0 then table.concat(s.live) else nil end, messages = messages, ats = ats, asked = s.asked,
      dropped = s.dropped, title = s.title, summary = s.summary, context = s.context, target = target,
      ask = ChatState.ask_view(s, Kinds.BRIDGE),
      program = program, kind = Kinds.BRIDGE }
    here_view.show(shown, now)
    if now and c ~= nil then ChatTerm.show(c, shown) end
  end
  local reported = ""
  local function status()
    local state: Front.State = if s.state == "ended" then "clear" elseif s.state == "blocked" then "blocked" elseif
      s.state == "working" then "working" elseif s.state == "error" then "error" else "idle" end
    -- Blocked, it says on what, and what is asked: herdr's lists (the phone's Inbox) show it under "needs you".
    local ask_value = ChatState.ask_view(s, Kinds.BRIDGE)
    local ask = if ask_value ~= nil then Json.object_of(ask_value) else nil end
    local asked = if state == "blocked" and ask ~= nil then Json.string_of(ask["summary"]) else nil end
    local kind: Front.Waits? = if asked == nil then nil elseif ask ~= nil and ask["tool"] == "AskUserQuestion" then
      "question" else "permission" end
    local msg = if state == "error" then s.error else asked end
    local said = state .. "\0" .. (msg or "")
    if said ~= reported then
      reported = said
      here_view.front.status(state, msg, kind)
    end
  end
  here_view.front.resume(0)
  -- Drawn in the terminal, the chat reads keys itself (Term.read); else lines, as a frontend pastes them.
  local term: TermInput.Reader = if tty == nil then TermInput.open() else { tty = true, held = "", pasting = {} } end
  local function raw(on: boolean)
    if tty == nil then
      TermInput.raw(term, on)
      return
    end
    local _, _ = Base.put(if on then "\27[?2004h" else "\27[?2004l" end)
    if on then
      keys_saved = Term.keys_at_once(Fs.stdin)
    else
      local kept = keys_saved
      if kept ~= nil then Term.restore(Fs.stdin, kept) end
    end
  end
  if tty ~= nil then local _, _ = Base.put("\27[?2004h") end
  status()
  show(true)
  -- The lines typed in the terminal and not yet taken.
  local queued: mut {string} = {}
  local function next_input(still: function(): boolean): string?
    local c = tty
    if c == nil then return TermInput.next(term, still) end
    while true do
      if #queued > 0 then return table.remove(queued, 1) end
      if not still() then return "" end
      local lines = Term.read(c.term, Clock.ms(250))
      if lines == nil then return nil end
      for _, line in ipairs(lines) do
        local sent = ChatTerm.typed(c, line)
        queued[#queued + 1] = sent
      end
      Term.tick(c.term)
    end
  end
  -- Whether the person is typing a line not yet sent: an upgrade waits, as it would lose it.
  local function typing(): boolean
    local c = tty
    if c ~= nil then return c.term.line.text ~= "" or #queued > 0 end
    return TermInput.typing(term)
  end
  -- Each turn of this loop runs one Claude Code. Only the person ends the chat for good (/exit, or the terminal's
  -- end): then herdr forgets it. A signal, or a terminal that fails, ends it for herdr to start again. Claude Code
  -- ending by itself leaves the chat open, saying why; the next line starts Claude Code again, as its first prompt.
  local first = if #got.words > 0 then table.concat(got.words, " ") else nil end
  local by_person = false
  local signalled = false
  -- A newer cosmic, or /upgrade: between turns, this Claude Code ends and the chat starts again on it ([`Upgrade`]).
  local watch = Upgrade.watch(program)
  local upgrading = false
  -- The new cosmic as checked: the file run is the file checked.
  local upgrade_path = program
  -- The helpers (namer, summarize) at work: an upgrade waits for them, so what they say is kept.
  local helping = 0
  while true do
    -- The helpers of an earlier Claude Code were ended with it, uncounted.
    helping = 0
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
          local _, _ = Fs.write(path, ChatState.asked_text(s), 0x180)
        end
        save_title()
        return true
      end
      -- A line the person typed, to Claude Code; one it cannot take waits for the next Claude Code.
      local function deliver(line: string)
        if ended then
          first = line
          return
        end
        local before = #s.waiting
        if not send(BridgeState.typed(s, line, nil, Attach.read)) then
          if #s.waiting > before then ChatState.take_back(s) end
          first = line
        end
        status()
        show(true)
      end
      Poll.run(function()
        -- Ctrl-C stops the turn, not cosmic; SIGTERM ends the chat. A caught signal stays on its guard, failing
        -- each read and write of the child's streams, so each is taken on a guard of its own, closed once it has one.
        local signals = Poll.spawn(function()
          TermInput.signals(function(signal: integer)
            if signal == 15 then
              signalled = true
              ended = true
            else
              send(BridgeState.typed(s, "/stop"))
            end
          end, function(): boolean return not ended end, Clock.seconds(1))
        end)
        local errors = Poll.spawn(function()
          read_lines(assert(child.stderr_stream), function(line: string)
            stderr[#stderr + 1] = line
            if #stderr > MOST_STDERR then table.remove(stderr, 1) end
          end)
        end)
        -- The kind's helpers ([`Kinds.HELPERS`]) each answer in a run of their own, beside this one: `name` (after
        -- the first turn that ends well) and `summarize` (after each turn). `read` reads the helper's answer; `apply`
        -- takes it, where the chat goes on.
        local namers: mut {Poll.Task} = {}
        local function helper(name: string, words: string?, read: function(said: string): string?, apply: function(line: string))
          local argv = Bridge.helper_argv(KIND, found, name)
          if words == nil or argv == nil then return end
          helping = helping + 1
          local task = Poll.spawn(function()
            local done, _ = Child.run(argv, { input = words, cwd = here, stdout = "capture", stderr = "null",
              timeout_ns = Clock.seconds(60) })
            local line = if done ~= nil and done.ok then read(done.stdout or "") else nil end
            if line ~= nil and not ended then apply(line) end
            helping = helping - 1
          end)
          namers[#namers + 1] = task
        end
        local function name_chat()
          local words = Agent.title_words(s.messages)
          if words == nil then return end
          s.named = true
          local was = s.title
          helper("name", words, Bridge.named_by, function(title: string)
            -- The person may have named it meanwhile (/rename).
            if s.title ~= was then return end
            s.title, s.title_changed = title, true
            save_title()
            show(true)
          end)
        end
        -- The summary is the lists' line under the title, kept beside the title for a resume.
        local function sum_up()
          local turns = #s.messages
          helper("summarize", Agent.recent_words(s.messages), Bridge.summed_by, function(line: string)
            -- A turn begun meanwhile is not what this sums up.
            if #s.messages ~= turns or s.state == "working" then return end
            s.summary = line
            local path = summary_path
            if path ~= nil then local _, _ = Fs.write(path, line .. "\n", 0x180) end
            show(true)
          end)
        end
        local pump = Poll.spawn(function()
          local why = read_lines(assert(child.stdout_stream), function(line: string)
            local back, changed = BridgeState.take(s, line)
            send(back)
            status()
            if changed ~= "" then show(changed ~= "live") end
            if s.naming then
              s.naming = false
              name_chat()
            end
            if s.summing then
              s.summing = false
              sum_up()
            end
          end)
          if why ~= nil and failed == nil then failed = "reading Claude Code: " .. why end
          ended = true
        end)
        local again: mut {string} = {}
        for _, sent in ipairs(s.waiting) do
          again[#again + 1] = BridgeState.prompt_line(s, sent.content)
        end
        if #again > 0 then
          s.state = "working"
          send(again)
        end
        local prompt = first
        first = nil
        if prompt ~= nil then deliver(prompt) end
        -- Whether the chat may upgrade now: nothing under way, asked or waiting, and no helper at work.
        local function settled(): boolean
          -- Nor a line the person is typing at a plain terminal (TermInput.typing): it would be lost.
          return s.state == "idle" and #s.waiting == 0 and #s.asks == 0 and helping == 0 and first == nil and
            not typing()
        end
        while not ended do
          local input = next_input(function(): boolean
            local w = watch
            if not ended and w ~= nil and settled() and Upgrade.due(w) then
              -- The new cosmic is checked before Claude Code ends for it: one that does not start costs nothing.
              local ready, why = Upgrade.ready(program)
              if ready ~= nil then
                upgrading, upgrade_path = true, ready
              else
                Upgrade.seen(w)
                s.note = "could not upgrade: " .. why
                show(true)
              end
            end
            return not ended and not upgrading
          end)
          if upgrading then
            break
          elseif input == nil or ChatState.bare(input) == "/exit" then
            by_person = term.lost == nil
            break
          elseif ChatState.bare(input) == Upgrade.LINE then
            if watch == nil then
              s.note = "cannot upgrade: no " .. program .. " found to start again"
              show(true)
            else
              watch.asked = true
            end
          elseif input == "\27" then
            send(BridgeState.typed(s, "/stop"))
          elseif input ~= "" then
            deliver(input)
          end
        end
        -- Claude Code finishes a turn under way before it reads the end of its input: stop it first, and end it
        -- if it is still there a few seconds later, so no second Claude Code runs on this session after a restart.
        local stopping = not ended
        if stopping and (s.state == "working" or s.state == "blocked") then
          send(BridgeState.typed(s, "/stop"))
        end
        ended = true
        local stdin = child.stdin_stream
        if stdin ~= nil then local _, _ = stdin:close() end
        result = (child:wait(Clock.seconds(5)))
        local _, _ = pump:join()
        -- A namer still asking when the chat ends names nothing: its Claude Code is ended with it.
        for _, namer in ipairs(namers) do
          namer:cancel()
          local _, _ = namer:join()
        end
        local _, _ = errors:join()
        local _, _ = signals:join()
      end)
      if not by_person and not signalled and not upgrading and term.lost == nil and failed == nil then
        local done = result
        local how = if done == nil then "ended" elseif done.signal ~= nil then "ended by signal " ..
            tostring(done.signal) elseif done.ok then "ended" else "exited " .. tostring(done.code) end
        failed = "Claude Code " .. how .. (if #stderr > 0 then ": " .. table.concat(stderr, "\n") else "" end)
      end
    end
    if upgrading and not by_person and not signalled and term.lost == nil then
      -- Claude Code has ended: this process becomes the newer cosmic's bridge, which resumes the session. Where it
      -- cannot, the chat goes on here, saying why.
      upgrading = false
      s.note = "upgrading cosmic"
      show(true)
      local c = tty
      if c ~= nil then Term.close(c.term) end
      raw(false)
      local run: mut {string} = { upgrade_path }
      for i = 2, #again_argv do
        run[#run + 1] = again_argv[i]
      end
      local why_not = Upgrade.restart(run, watch)
      raw(true)
      s.note = "could not upgrade: " .. why_not
      show(true)
    else
      local why = failed
      if by_person or signalled or term.lost ~= nil or why == nil then break end
      s.state, s.error, s.note = "error", why, "type to start Claude Code again"
      -- The prompts Claude Code never took stay, shown, and go to the next Claude Code first.
      s.asks, s.stopping, s.running, s.live = {}, false, false, {}
      status()
      show(true)
      -- Wait for the next line; SIGTERM still ends the chat, and Ctrl-C does nothing here.
      local again: string? = first
      Poll.run(function()
        local waiting = again == nil
        local watcher = Poll.spawn(function()
          TermInput.signals(function(signal: integer)
            if signal == 15 then
              signalled = true
              waiting = false
            end
          end, function(): boolean return waiting end, Clock.seconds(1) // 4)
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
      end)
      if signalled or term.lost ~= nil then break end
      local line = again
      if line == nil or ChatState.bare(line) == "/exit" then
        by_person = true
        break
      end
      first = line
      s.error, s.note = nil, nil
    end
  end
  local c = tty
  if c ~= nil then Term.close(c.term) end
  raw(false)
  tty = nil
  if by_person then
    here_view.front.forget()
    -- The chat is over: its answers go with it (Claude Code keeps its own transcript).
    local path = asked_path
    if path ~= nil then local _, _ = Fs.remove(path) end
    local named_path = title_path
    if named_path ~= nil then local _, _ = Fs.remove(named_path) end
  end
  s.state = "ended"
  status()
  show(true)
  return OK
end

return Bridge
