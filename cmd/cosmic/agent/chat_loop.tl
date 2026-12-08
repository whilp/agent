--- The loop every bridge backend runs a chat in: whatever answers (a Claude Code child, an exec program's events),
--- the loop reads what the person types (a frontend's pastes, or keys where the chat draws in its own terminal),
--- writes the chat's view and tells the frontend what it does, takes Ctrl-C, SIGTERM, /exit and /upgrade, upgrades
--- onto a newer cosmic between turns, runs the kind's helpers (name, summarize), and starts the agent again where it
--- ends by itself. A backend gives the [`ChatLoop.Backend`]: its chat state, how to start a [`ChatLoop.Link`] to its
--- agent, and its hooks; the link sends typed lines and pumps what the agent says into the state.

local Agent = require("cosmic.agent")
local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local ChatFiles = require("cmd.cosmic.agent.chat_files")
local ChatState = require("cmd.cosmic.agent.chat_state")
local ChatTerm = require("cmd.cosmic.agent.chat_term")
local ChatView = require("cmd.cosmic.agent.chat_view")
local DocThreads = require("cmd.cosmic.agent.doc_threads")
local Clock = require("cosmic.clock")
local Front = require("cmd.cosmic.agent.front")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Name = require("cmd.cosmic.agent.name")
local Poll = require("cosmic.poll")
local Term = require("cmd.cosmic.agent.term")
local TermInput = require("cmd.cosmic.agent.term_input")
local Upgrade = require("cmd.cosmic.agent.upgrade")

local record ChatLoop
  --- What a link may do to the loop: redraw after the state changed (`changed`: "live" for streamed words alone,
  --- "view" for more), and ask whether the loop is ending.
  record Io
    mut changed: function(what: string)
    ending: function(): boolean
    --- The link broke (a write to the agent failed): the loop ends it, saying why.
    fail: function(why: string)
    --- The command line that starts this chat again from now on (program first): the frontend's resume and an
    --- upgrade's restart run it. A backend whose agent names its session only once it starts says it then.
    again: function(argv: {string})
  end

  --- One connection to the agent, from its start to its end: a child process, or a stream.
  record Link
    --- Sends what a typed line asks of the agent (it goes through the backend's state first); false where the
    --- link has ended and cannot take it.
    typed: function(line: string): boolean
    --- Runs first, in the loop's tasks, before any line is typed: a new link resends the prompts its agent never
    --- took.
    start?: function()
    --- Runs in a task of its own: takes what the agent says into the state, telling the loop ([`Io.changed`]),
    --- until the link ends. Why it failed, or nil.
    pump: function(): string?
    --- Ends the link (the loop has sent /stop first where a turn ran) and waits for it a little. Why it ended by
    --- itself, for the person, where it did.
    close: function(): string?
  end

  --- How [`ChatLoop.run`] runs, beyond the backend.
  record Options
    --- The first prompt, where words were given.
    first?: string
    --- Where typed lines come from in place of standard input (a test): the next line, "" where `still` turned
    --- false, nil at the input's end.
    input?: function(still: function(): boolean): string?
    --- False: no upgrade onto a newer cosmic, and no signals taken (a test).
    process?: boolean
    --- A held chat's upgrade: the process outside the sandbox starts it again ([`Upgrade.handoff`]), by the
    --- session's number. The loop asks it once the chat is settled, and returns its code where it says go.
    handoff?: Upgrade.Handoff
    handoff_id?: integer
    --- True: an upgrade ends the loop with [`Upgrade.CODE`], the command line to run left in `restarted`, for the
    --- caller to run once what it holds is closed (an in-process agent's session), rather than run here.
    defer_restart?: boolean
    mut restarted?: {string}
  end

  --- A backend: one kind of agent under the bridge.
  record Backend
    kind: Kinds.Kind
    --- The chat's state, which the backend's link translates its agent into.
    state: ChatState.Chat
    --- Starts a link to the agent: nil and why where it cannot.
    connect: function(io: Io): (Link?, string)
    --- The view's fields the state does not hold.
    effort?: string
    target?: integer
    --- What the person reads while the agent is down: "type to start Claude Code again".
    restart_note?: string
    --- One-shot helper of the agent ([`Kinds.HELPERS`]: name, summarize): the answer to `system` given the
    --- chat's `words`, or nil. Nil where the backend has none.
    helper?: function(name: string, system: string, words: string): string?
    --- Called after each change the loop draws whole: the backend keeps what must outlive the process (the
    --- answers, the title).
    save?: function()
    --- The chat ends: `by_person` where the person ended it (/exit, the terminal's end), not a signal or an error.
    ended?: function(by_person: boolean)
    --- Where the backend's agent itself takes /rename or a model: the loop calls it after the state took it.
    rename?: function(title: string)
    --- The session's number, where the agent keeps numbered sessions (cosmic's own): the view's `session`, and
    --- what the frontend's resume names.
    session?: integer
  end
end

local type Backend = ChatLoop.Backend
local type Link = ChatLoop.Link

--- The line in `said`, a helper's answer: its first line, without quotes or a final period, at most `most` bytes;
--- nil where it is blank or reads as a failure (no sign in, no credit).
---
---     assert(ChatLoop.line_of("\"fixing the login redirect.\"\nmore", 120) == "fixing the login redirect")
---     assert(ChatLoop.line_of("Not logged in · Please run /login", 120) == nil)
function ChatLoop.line_of(said: string, most: integer): string?
  local line = said:match("^%s*([^\n]*)") or ""
  line = line:gsub("^[%s\"'`]+", ""):gsub("[%s\"'`%.]+$", "")
  local lower = line:lower()
  if line == "" or lower:find("please run /login", 1, true) ~= nil or lower:find("credit balance", 1, true) ~= nil or
      lower:find("api error", 1, true) ~= nil then
    return nil
  end
  return line:sub(1, most)
end

--- Takes into `c` the prompt keys of `view` (the text of a view file an earlier run wrote; nil for none), where `c`
--- has none yet.
---
---     local c = ChatState.new()
---     ChatLoop.keep_keys(c, '{"keys":["k1","k2"]}')
---     assert(#c.keys! == 2 and ChatState.seen(c, "k1"))
function ChatLoop.keep_keys(c: ChatState.Chat, view?: string)
  if view == nil or (c.keys ~= nil and #c.keys! > 0) then return end
  local o = Json.object_of((Json.decode(view)))
  local keys: mut {string} = {}
  local listed = if o ~= nil then o["keys"] else nil end
  for _, one in ipairs(Json.array_of(listed) or {}) do
    local key = Json.string_of(one)
    if key ~= nil then keys[#keys + 1] = key end
  end
  if #keys > 0 then c.keys = keys end
end

--- Runs the chat of `b` for the frontend `chat` ([`Fronts.open`]) until it ends: OK. `again` is the command line
--- that starts it again (an upgrade runs it on the newer cosmic).
function ChatLoop.run(r: Base.Run, b: Backend, chat: ChatFiles.Chat, again: {string}, opts?: ChatLoop.Options): integer
  local o: ChatLoop.Options = opts or {}
  -- The command line as the backend last said it ([`Io.again`]).
  local restart: {string} = again
  local typed_in = o.input
  local whole = o.process ~= false
  local s = b.state
  -- The prompt keys an earlier run of this chat had (before an upgrade or a restart), from the view it wrote: a
  -- prompt sent again under one still runs once.
  local view_path = chat.path
  if view_path ~= nil then ChatLoop.keep_keys(s, (Fs.read(view_path))) end
  -- The chat's doc and its threads (/doc), as the earlier run's view had them; the file's words when the agent last
  -- saw them are kept beside the view, for what changed since.
  local doc: DocThreads.Doc? = if view_path ~= nil then DocThreads.kept((Fs.read(view_path))) else nil end
  local base_path = if view_path ~= nil then view_path .. ".doc-base" else nil end
  -- The messages (counting those let go) whose answers to comments the threads hold already.
  local answered_upto = s.dropped + #s.messages
  local kind = b.kind
  local here = Base.cwd(r)
  local program = Base.tool_program()
  -- The chat drawn in its own terminal too, where it is one: herdr's phone app and its other layouts show only the
  -- terminal ([`ChatTerm`]).
  local tty: ChatTerm.Chat? = nil
  local keys_saved: string? = nil
  if typed_in == nil and Term.wanted(r.io.env) then
    keys_saved = Term.keys_at_once(Fs.stdin)
    if keys_saved ~= nil then
      local io = Term.standard(r.io.env)
      -- The chat prints all it holds at its first view: in herdr, the screen an earlier run of it filled (before an
      -- upgrade or a restart) goes first, so its terminal holds the chat once. Elsewhere, and for a new chat, the
      -- screen and its scrollback are the person's.
      local herdr_terminal = r.io.env("HC_TERMINAL_ID")
      if herdr_terminal ~= nil and herdr_terminal ~= "" and #s.messages > 0 then
        io.write("\27[H\27[2J\27[3J")
      end
      tty = ChatTerm.new(Term.new(io, Term.prompts(s.messages)), kind)
    end
  end
  local function show(now: boolean)
    -- The words streaming in are joined only for a view that is written: each delta would join them all again.
    if not now and not chat.due() then return end
    local c = tty
    if not now and c ~= nil then
      ChatTerm.live(c, if #s.live > 0 then table.concat(s.live) else "" end)
    end
    local save = b.save
    if now and save ~= nil then save() end
    local messages, ats = ChatState.shown(s)
    local shown: ChatView.View = { terminal = chat.name, session = b.session, cwd = here, model = s.model,
      effort = b.effort, writing = if s.writing == true and s.state == "working" then true else nil end,
      state = if s.state == "blocked" then "working" else s.state end, error = s.error, note = s.note, link = s.link,
      live = if #s.live > 0 then table.concat(s.live) else nil end, messages = messages, ats = ats, asked = s.asked,
      dropped = s.dropped, title = s.title, summary = s.summary, context = s.context, target = b.target,
      ask = ChatState.ask_view(s, kind), program = program, kind = kind, keys = s.keys,
      places = ChatState.places(s) }
    local d = doc
    if d ~= nil then
      -- The file may have changed (the person, the agent): the threads follow their words.
      if now then
        local text = Fs.read(d.path)
        if text ~= nil and text ~= d.text then DocThreads.refind(d, text) end
      end
      shown.doc = DocThreads.view(d)
    end
    chat.show(shown, now)
    if now and c ~= nil then ChatTerm.show(c, shown, d) end
  end
  local reported = ""
  local function status()
    local state: Front.State = if s.state == "ended" then "clear" elseif s.state == "blocked" then "blocked" elseif
      s.state == "working" then "working" elseif s.state == "error" then "error" else "idle" end
    -- Blocked, it says on what, and what is asked: herdr's lists (the phone's Inbox) show it under "needs you".
    local ask_value = ChatState.ask_view(s, kind)
    local ask = if ask_value ~= nil then Json.object_of(ask_value) else nil end
    local asked = if state == "blocked" and ask ~= nil then Json.string_of(ask["summary"]) else nil end
    local waits: Front.Waits? = if asked == nil then nil elseif ask ~= nil and ask["tool"] == "AskUserQuestion" then
      "question" else "permission" end
    -- An answer in the doc's threads that asks the person something: the chat waits on them, as for a question.
    local d = doc
    local doc_ask = if d ~= nil and state == "idle" then DocThreads.asking(d) else nil end
    if doc_ask ~= nil then
      local last = doc_ask.entries[#doc_ask.entries]
      state, waits = "blocked", "question"
      asked = "comment " .. tostring(doc_ask.id) .. ": " .. (if last ~= nil then last.text:sub(1, 200) else "" end)
    end
    local msg = if state == "error" then s.error else asked end
    local said = state .. "\0" .. (msg or "")
    if said ~= reported then
      reported = said
      chat.front.status(state, msg, waits)
    end
  end
  -- The agent's answers to comments ([re N]) in the replies of the turn that ended go to their threads.
  local function doc_answers(): boolean
    local d = doc
    if d == nil or s.running then return false end
    local total = s.dropped + #s.messages
    if total <= answered_upto then return false end
    local took = 0
    for i = math.max(1, answered_upto - s.dropped + 1), #s.messages do
      local m = Json.object_of(s.messages[i]) or {}
      if m["role"] == "assistant" then
        local content = m["content"]
        local text = Json.string_of(content)
        if text == nil then
          local said: mut {string} = {}
          for _, block in ipairs(Json.array_of(content) or {}) do
            local part = Json.object_of(block) or {}
            if part["type"] == "text" then said[#said + 1] = Json.string_of(part["text"]) or "" end
          end
          text = table.concat(said, "\n")
        end
        took = took + DocThreads.replied(d, text, Clock.now_ns() // Clock.seconds(1))
      end
    end
    answered_upto = total
    return took > 0
  end
  -- /doc PATH: the chat's doc, made where missing (a title line), relative to the chat's folder; no path:
  -- notes/<title>.md.
  local function open_doc(given: string)
    local rel = given
    if rel == "" then
      local slug = (s.title or "doc"):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
      rel = "notes/" .. (if slug == "" then "doc" else slug end) .. ".md"
    end
    local path = rel
    if rel:sub(1, 2) == "~/" then
      path = (r.io.env("HOME") or "") .. rel:sub(2)
    elseif rel:sub(1, 1) ~= "/" then
      path = here .. "/" .. rel
    end
    if Fs.read(path) == nil then
      local dir = path:match("^(.*)/[^/]*$")
      if dir ~= nil and dir ~= "" then local _, _ = Fs.mkdirs(dir) end
      local wrote, why = Fs.write(path, "# " .. (s.title or "Notes") .. "\n\n")
      if wrote == nil then
        s.note = "could not make " .. rel .. ": " .. tostring(why)
        show(true)
        return
      end
    end
    local d = doc
    if d == nil or d.path ~= path then doc = DocThreads.new(path) end
    s.note = "doc: " .. rel
    status()
    show(true)
  end
  chat.front.resume(b.session or 0)
  -- Drawn in the terminal, the chat reads keys itself (Term.read); else lines, as a frontend pastes them.
  local term: TermInput.Reader = if typed_in ~= nil then { tty = false, held = "", pasting = {} } elseif tty == nil then
    TermInput.open() else { tty = true, held = "", pasting = {} } end
  local function raw(on: boolean)
    if typed_in ~= nil then return end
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
  local function read_input(still: function(): boolean): string?
    if typed_in ~= nil then return typed_in(still) end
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
      -- A doc edited while the chat waits (the person in an editor): its threads follow the words at once.
      local d = doc
      if d ~= nil and #lines == 0 then
        local text = Fs.read(d.path)
        if text ~= nil and text ~= d.text then show(true) end
      end
      ChatTerm.resized(c)
      Term.tick(c.term)
    end
  end
  -- A line that is only a file's path (herdr pastes a dropped file so, and its phone a photo) attaches the file.
  local function next_input(still: function(): boolean): string?
    local line = read_input(still)
    if line == nil or line == "" or line == "\27" then return line end
    return Attach.pasted(line, Attach.is_file)
  end
  -- Whether the person is typing a line or doc comments not yet sent: an upgrade waits, as it would lose them.
  local function typing(): boolean
    if typed_in ~= nil then return false end
    local c = tty
    -- Doc comments not sent yet live only in this process, as a typed line does.
    if c ~= nil then return c.term.line.text ~= "" or #queued > 0 or #c.drafts > 0 end
    return TermInput.typing(term)
  end
  -- Each turn of this loop runs one link. Only the person ends the chat for good (/exit, or the terminal's end):
  -- then the frontend forgets it. A signal, or a terminal that fails, ends it for the frontend to start again. A
  -- link ending by itself leaves the chat open, saying why; the next line starts a link again, as its first prompt.
  local first = o.first
  local by_person = false
  local signalled = false
  -- A newer cosmic, or /upgrade: between turns, the link ends and the chat starts again on it ([`Upgrade`]). Held,
  -- the process outside answers a handoff instead, as the sandbox can neither see the new file nor replace that
  -- process (cmd.cosmic.agent.held).
  local handoff, handoff_id = o.handoff, o.handoff_id
  local watch = if whole and handoff == nil then Upgrade.watch(program) else nil end
  local upgrading = false
  -- Held: /upgrade asked for it, and the code the process outside said go with.
  local handoff_wanted = false
  local handoff_code: integer? = nil
  -- The new cosmic as checked: the file run is the file checked.
  local upgrade_path = program
  -- The helpers (namer, summarize) at work: an upgrade waits for them, so what they say is kept.
  local helping = 0
  while true do
    helping = 0
    local ended = false
    local failed: string? = nil
    local io: ChatLoop.Io = {
      changed = function(what: string)
        status()
        if what ~= "" then show(what ~= "live") end
      end,
      ending = function(): boolean return ended end,
      fail = function(why: string)
        if failed == nil then failed = why end
        ended = true
      end,
      again = function(argv: {string})
        restart = argv
        chat.front.again(argv)
      end,
    }
    local link, connect_why = b.connect(io)
    if link == nil then failed = connect_why end
    if link ~= nil then
      local here_link: Link = link
      -- A line the person typed, to the agent; one it cannot take waits for the next link.
      local function deliver(line: string)
        if ended then
          first = line
          return
        end
        -- With a doc, a prompt's comments go to its threads, and the agent reads them with what changed.
        local d = doc
        if d ~= nil and #s.asks == 0 then
          local key = ChatView.key_of(line)
          local body = if key ~= nil then ChatView.unkeyed(line) else line end
          local repeated = false
          for _, k in ipairs(s.keys or {}) do
            if k == key then repeated = true end
          end
          if not repeated and body:match("%S") ~= nil and ChatState.bare(body):match("^/") == nil then
            local now_text = Fs.read(d.path) or d.text or ""
            local base: string? = if base_path ~= nil then Fs.read(base_path) else nil end
            local said = DocThreads.prompt(d, body, now_text, Clock.now_ns() // Clock.seconds(1), base)
            if base_path ~= nil then local _, _ = Fs.write(base_path, now_text) end
            line = (if key ~= nil then "[key " .. key .. "]\n" else "" end) .. said
          end
        end
        local before = #s.waiting
        local named_before = s.title
        if not here_link.typed(line) then
          if #s.waiting > before then ChatState.take_back(s) end
          first = line
        end
        local rename = b.rename
        local title = s.title
        if rename ~= nil and title ~= nil and title ~= named_before then rename(title) end
        status()
        show(true)
      end
      Poll.run(function()
        -- Ctrl-C stops the turn, not cosmic; SIGTERM ends the chat. A caught signal stays on its guard, failing
        -- each read and write of a child's streams, so each is taken on a guard of its own, closed once it has one.
        local signals = Poll.spawn(function()
          if not whole then return end
          TermInput.signals(function(signal: integer)
            if signal == 15 then
              signalled = true
              ended = true
            else
              here_link.typed("/stop")
            end
          end, function(): boolean return not ended end, Clock.seconds(1))
        end)
        -- The kind's helpers ([`Kinds.HELPERS`]) each answer in a task of their own: `name` (after the first turn
        -- that ends well) and `summarize` (after each turn).
        local helpers: mut {Poll.Task} = {}
        local function helper(name: string, words: string?, apply: function(line: string), gave_none?: function())
          local ask, known = b.helper, Kinds.HELPERS[name]
          if words == nil or ask == nil or known == nil then return end
          local asking: function(name: string, system: string, words: string): string? = ask
          local wanted: Kinds.Helper = known
          local given: string = words
          helping = helping + 1
          local task = Poll.spawn(function()
            local said = asking(name, wanted.system, given)
            local line = if said ~= nil then ChatLoop.line_of(said, wanted.most) else nil end
            if line ~= nil and not ended then
              apply(line)
            elseif gave_none ~= nil then
              gave_none()
            end
            helping = helping - 1
          end)
          helpers[#helpers + 1] = task
        end
        local function helpers_due()
          if s.naming then
            s.naming = false
            local words = if kind.names_itself == true then nil else Agent.title_words(s.messages) end
            if words ~= nil then
              s.named = true
              local was = s.title
              helper("name", words, function(title: string)
                -- The person may have named it meanwhile (/rename); a title must read as one.
                if s.title ~= was then return end
                if not Name.ok(title) then
                  -- Not a title: the namer is asked again after the next turn.
                  s.named = false
                  return
                end
                s.title, s.title_changed = title, true
                show(true)
              end, function()
                -- It gave none (a timeout, no credit): asked again after the next turn, unless named meanwhile.
                if s.title == was then s.named = false end
              end)
            end
          end
          if s.summing then
            s.summing = false
            local turns = #s.messages
            helper("summarize", Agent.recent_words(s.messages), function(line: string)
              -- A turn begun meanwhile is not what this sums up.
              if #s.messages ~= turns or s.state == "working" then return end
              s.summary = line
              show(true)
            end)
          end
        end
        local changed = io.changed
        io.changed = function(what: string)
          changed(what)
          helpers_due()
          if doc_answers() then
            status()
            show(true)
          end
        end
        local pump = Poll.spawn(function()
          local why = here_link.pump()
          if why ~= nil and failed == nil then failed = why end
          ended = true
        end)
        local start = here_link.start
        if start ~= nil then start() end
        local prompt = first
        first = nil
        if prompt ~= nil then deliver(prompt) end
        -- Whether the chat may upgrade now: nothing under way, asked or waiting, no helper at work, and no line
        -- the person is typing (it would be lost).
        local function settled(): boolean
          return s.state == "idle" and #s.waiting == 0 and #s.asks == 0 and helping == 0 and first == nil and
            not typing()
        end
        while not ended do
          local input = next_input(function(): boolean
            local h = handoff
            if not ended and h ~= nil and handoff_id ~= nil and settled() and
                (handoff_wanted or Upgrade.answered(h)) then
              handoff_wanted = false
              local code, not_yet = Upgrade.ask(h, handoff_id)
              if code ~= nil then
                handoff_code = code
              elseif not_yet ~= "" then
                s.note = "could not upgrade: " .. not_yet
                show(true)
              end
            end
            if handoff_code ~= nil then return false end
            local w = watch
            if not ended and w ~= nil and settled() and Upgrade.due(w) then
              -- The new cosmic is checked before the link ends for it: one that does not start costs nothing.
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
          if upgrading or handoff_code ~= nil then
            break
          elseif input == nil or ChatState.bare(input) == "/exit" then
            by_person = term.lost == nil
            break
          elseif ChatState.bare(ChatView.unkeyed(input)):match("^/doc%f[%s%z]") ~= nil then
            local key = ChatView.key_of(input)
            if key ~= nil then local _ = ChatState.seen(s, key) end
            open_doc(ChatState.bare(ChatView.unkeyed(input)):match("^/doc%s*(.-)%s*$") or "")
          elseif ChatState.bare(input) == Upgrade.LINE then
            if handoff ~= nil then
              handoff_wanted = true
            elseif watch == nil then
              s.note = "cannot upgrade: no " .. program .. " found to start again"
              show(true)
            else
              watch.asked = true
            end
          elseif input == "\27" then
            deliver("/stop")
          elseif input ~= "" then
            deliver(input)
          end
        end
        -- An agent finishes a turn under way before it reads the end of its input: stop it first, so no second
        -- agent runs on this session after a restart.
        if not ended and (s.state == "working" or s.state == "blocked") then
          here_link.typed("/stop")
        end
        ended = true
        local why_ended = here_link.close()
        local _, _ = pump:join()
        -- A helper still asking when the chat ends gives nothing: it is ended with it.
        for _, task in ipairs(helpers) do
          task:cancel()
          local _, _ = task:join()
        end
        local _, _ = signals:join()
        if not by_person and not signalled and not upgrading and handoff_code == nil and term.lost == nil and
            failed == nil then
          failed = why_ended or (kind.agent .. " ended")
        end
      end)
    end
    local code = handoff_code
    if code ~= nil then
      -- Held, the process outside starts the chat again once this one exits with the code it said go with: the
      -- terminal as /exit leaves it.
      local c = tty
      if c ~= nil then Term.close(c.term) end
      raw(false)
      return code
    end
    if upgrading and not by_person and not signalled and term.lost == nil and o.defer_restart == true then
      -- The caller runs it, once what it holds is closed.
      local run: mut {string} = { upgrade_path }
      for i = 2, #restart do
        run[#run + 1] = restart[i]
      end
      o.restarted = run
      s.note = "upgrading cosmic"
      show(true)
      local c = tty
      if c ~= nil then Term.close(c.term) end
      raw(false)
      return Upgrade.CODE
    end
    if upgrading and not by_person and not signalled and term.lost == nil then
      -- The link has ended: this process becomes the newer cosmic's, which resumes the chat. Where it cannot, the
      -- chat goes on here, saying why.
      upgrading = false
      s.note = "upgrading cosmic"
      show(true)
      local c = tty
      if c ~= nil then Term.close(c.term) end
      raw(false)
      local run: mut {string} = { upgrade_path }
      for i = 2, #restart do
        run[#run + 1] = restart[i]
      end
      local why_not = Upgrade.restart(run, watch)
      raw(true)
      s.note = "could not upgrade: " .. why_not
      show(true)
    else
      local why = failed
      if by_person or signalled or term.lost ~= nil or why == nil then break end
      local again_note = b.restart_note or ("type to start " .. kind.agent .. " again")
      s.state, s.error, s.note = "error", why, again_note
      -- A link that never came up took no line: the one that started it is not sent again by itself, or a link
      -- refused at once starts again at once, forever, and reads no /exit.
      local unsent = if link == nil then first else nil end
      if unsent ~= nil then
        s.note = "not sent: " .. unsent .. "; " .. again_note
        first = nil
      end
      -- The prompts never taken stay, shown, and go to the next link first.
      s.asks, s.stopping, s.running, s.live = {}, false, false, {}
      status()
      show(true)
      -- Wait for the next line; SIGTERM still ends the chat, and Ctrl-C does nothing here.
      local typed: string? = first
      Poll.run(function()
        local waiting = typed == nil
        local watcher = Poll.spawn(function()
          if not whole then return end
          TermInput.signals(function(signal: integer)
            if signal == 15 then
              signalled = true
              waiting = false
            end
          end, function(): boolean return waiting end, Clock.seconds(1) // 4)
        end)
        while waiting do
          local input = next_input(function(): boolean return waiting end)
          if input ~= nil and ChatState.own_line(input) then
            -- A /login (a new token, say) is taken now, so the next link starts with it.
            local _ = ChatState.typed(s, kind, input)
            show(true)
          elseif input ~= "\27" and input ~= "" then
            typed = input
            waiting = false
          elseif input == "" then
            break
          end
        end
        waiting = false
        local _, _ = watcher:join()
      end)
      if signalled or term.lost ~= nil then break end
      local line = typed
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
  if by_person then chat.front.forget() end
  local ended_hook = b.ended
  if ended_hook ~= nil then ended_hook(by_person) end
  s.state = "ended"
  status()
  show(true)
  return Base.OK
end

return ChatLoop
