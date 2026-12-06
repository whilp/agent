--- The bridge's host for cosmic's own agent ([`CosmicChat.run`], `cosmic agent chat`): the agent runs in this process,
--- each turn a call of [`Session.turn`] whose events come back through a function, as Claude Code's come back as
--- lines to the bridge for it (cmd.cosmic.agent.bridge). Both write a chat as the chat protocol has it
--- ([`ChatFiles.open`]) for the frontend [`Fronts.open`] picks; the agent below names no frontend.

local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Clock = require("cosmic.clock")
local Defaults = require("cmd.cosmic.agent.defaults")
local Env = require("cosmic.env")
local Flags = require("cosmic.flags")
local Fronts = require("cmd.cosmic.agent.fronts")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local LineEdit = require("cmd.cosmic.agent.line_edit")
local Login = require("cmd.cosmic.agent.login")
local Name = require("cmd.cosmic.agent.name")
local Paste = require("cmd.cosmic.agent.paste")
local Session = require("cmd.cosmic.agent.session")
local Sessions = require("cosmic.agent.sessions")
local Show = require("cosmic.agent.show")
local Term = require("cmd.cosmic.agent.term")
local Upgrade = require("cmd.cosmic.agent.upgrade")
local Usage = require("cmd.cosmic.agent.web.usage")
local Agent = require("cosmic.agent")

local record CosmicChat
end

local type Run = Base.Run
local OK = Base.OK
local REFUSED = Base.REFUSED
local put = Base.put
local cwd = Base.cwd

-- The prompts typed during a turn that it has not taken yet, as the view shows them waiting: the steering
-- lines, then those kept for after the turn but /exit, each without the lines that name files or comments
-- ([`Attach.split`], [`Attach.split_points`]), which the chat reads only when it takes the prompt.
local function waiting_prompts(steers: {string}, later: {string}): {string}
  local out: mut {string} = {}
  for _, list in ipairs({ steers, later }) do
    for _, line in ipairs(list) do
      if line ~= "/exit" then
        local _, after_files = Attach.split(line)
        local _, text = Attach.split_points(after_files)
        if not text:match("^%s*$") then out[#out + 1] = text end
      end
    end
  end
  return out
end

--- `cosmic agent chat`: a chat with cosmic's own agent, hosted in this process. It reads prompts (from a terminal, or
--- as a frontend pastes them: [`Paste.joined`]), runs each as a turn of the session ([`Session.turn`]), whose events
--- it draws at a terminal ([`Term`]) or prints, and writes the chat for its frontend ([`Fronts.open`]): the view, the
--- words streaming in, and what it does. The session knows no frontend; this asks for one and gives the session what
--- it gives ([`Session.Host`]).
function CosmicChat.run(r: Run, got: Flags.Parsed): integer
  -- Words are the first prompt, as herdr and hc start an agent with its task (`chat "fix the build"`).
  local first = if #got.words > 0 then table.concat(got.words, " ") else nil end
  local keep, keep_why = Session.warm_for(got)
  if keep == nil then
    r.complain("chat: " .. keep_why)
    return REFUSED
  end
  local events = Show.text(r.io.out, r.io.err)
  -- The frontend the chat writes for, if any reads it ([`Fronts.open`]); one that asked and cannot be served refuses.
  -- The options a restart keeps (herdr's resume, an upgrade).
  local carried = Upgrade.carried(got)
  local here, front_why = Fronts.open(r, nil, carried)
  if front_why ~= "" then
    r.complain("chat: " .. front_why)
    return REFUSED
  end
  -- What the chat runs once its session is closed, where it upgrades unheld, and the session's number.
  local restart_with: {string}? = nil
  local restart_id: integer? = nil
  local code = Session.with_session(r, "chat", got, function(s: Agent.Session): integer
    local later: mut {string} = {}
    if first ~= nil then later[1] = first end
    local steers: mut {string} = {}
    -- What a person types while the model works: /later waits for the turn to end.
    -- The lines of a bracketed paste not yet ended ([`Paste.joined`]): a frontend pastes each prompt as one.
    local pasting: mut {string} = {}
    -- /stop typed while the model works stops the turn, as Ctrl-C does: herdr's mod sends it for Esc and /stop.
    -- It holds until the turn ends, as the steering poll may read it before the stopping one asks.
    local stop_asked = false
    -- At a terminal the chat draws its own line and the words as they stream in ([`Term`]); else it reads lines and
    -- prints as it always did, for a pipe, a dumb terminal or COSMIC_AGENT_PLAIN.
    local tty: Term.Chat? = nil
    local keys_saved: string? = nil
    if r.io.tty() and Term.wanted(r.io.env) then
      keys_saved = Term.keys_at_once(Fs.stdin)
      if keys_saved ~= nil then
        tty = Term.new(Term.standard(r.io.env), Term.prompts(s.messages))
      end
    end
    local function complain(why: string)
      if tty ~= nil then Term.note(tty, "chat: " .. why) else r.complain("chat: " .. why) end
    end
    -- What a /login said ([`Login.line`]), shown in the herdr view until the next prompt.
    local told: string? = nil
    local show_now: function(now: boolean) = function(_: boolean) end
    -- A /login line keeps its key here: it never reaches the model, the view's messages or a log. Set once the
    -- herdr view is known.
    local login: function(line: string) = function(_: string) end
    -- A /rename line names the chat ([`Name.rename`]): it never reaches the model. Set once the session is known.
    local rename: function(name: string) = function(_: string) end
    -- A chat a frontend draws starts again on a newer cosmic, once one is there or the person asks (/upgrade):
    -- between turns ([`Upgrade`]). Unheld it watches the file itself; held, the process outside answers its handoff.
    local held_here = r.io.env("COSMIC_AGENT_HELD") == "1"
    local watch: Upgrade.Watch? = nil
    local handoff: Upgrade.Handoff? = nil
    local wanted = false
    local function upgrade_due(): boolean
      local h = handoff
      return Upgrade.due(watch) or (h ~= nil and Upgrade.answered(h))
    end
    -- A line typed while the model works.
    local function steer(line: string)
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif line == Upgrade.LINE then
        -- It waits for the turn to end, as an upgrade always does.
        wanted = true
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      elseif line == "/stop" then
        -- Said at once ("Stopping…"): the turn ends at its next look, a moment later.
        if not stop_asked then
          stop_asked = true
          show_now(true)
        end
      elseif line == "/exit" then
        later[#later + 1] = line
      elseif line:sub(1, 7) == "/later " then
        local rest = line:sub(8)
        later[#later + 1] = rest
      elseif Attach.carries(line) then
        -- Steering words go in as text: a prompt that carries files or comments waits for the turn to end.
        later[#later + 1] = line
        show_now(true)
      elseif not line:match("^%s*$") then
        steers[#steers + 1] = line
        -- The person sees it at once, waiting, until the turn takes it beside a tool result.
        show_now(true)
      end
    end
    local function poll(): boolean
      if tty ~= nil then
        local typed = Term.read(tty, 0)
        for _, line in ipairs(typed or { "/exit" }) do
          if line == "\27" then steer("/stop") else steer(line) end
        end
        Term.tick(tty)
        return stop_asked
      end
      if not r.io.tty() then return stop_asked end
      while true do
        local typed = r.io.typed()
        if typed == nil then return stop_asked end
        local line = Paste.joined(pasting, typed)
        if line ~= nil then steer(line) end
      end
    end
    login = function(line: string)
      local said = if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end
      -- Both where both are: the herdr view is what the cosmic layout shows, the terminal what herdr's others do.
      if here ~= nil then
        told = said
        show_now(true)
      end
      if tty ~= nil then
        Term.note(tty, said)
      elseif here == nil then
        r.io.err(said)
      end
    end
    local here_cwd = cwd(r)
    -- What the herdr view shows besides the messages: the turn's state, why it failed, the words streaming in.
    local state = "idle"
    local failed = ""
    local live: mut {string} = {}
    -- Whether the model writes an action now (a tool call's input streams in, to come whole).
    local writing = false
    -- When each message came, by its place: the kept times, then the time each new one is first shown.
    local ats: mut {integer} = {}
    local context = 0
    local first_words = 0
    -- Whether the person stopped the last turn: no failure, the chat waits for the next prompt.
    local halted = false
    local target = Usage.target(Base.env_of(r)("CONTEXT_TARGET"))
    -- The chat's name, as the namer gave it after its first turn: the herdr view's title.
    local chat_name: string? = nil
    -- What the chat does now, as the namer sums up its last turn: the lists' line under the title. A turn under way
    -- has none yet (the lists show its prompt).
    local summary: string? = nil
    local db, id = s.db, s.id
    if (here ~= nil or tty ~= nil) and db ~= nil and id ~= nil then
      local loaded, _ = Sessions.load(db, id)
      if loaded ~= nil then
        for _, at in ipairs(loaded.ats or {}) do
          ats[#ats + 1] = at
        end
      end
      -- A chat going on starts from the context its last request filled, not from empty.
      local last, _ = db:rows("SELECT context FROM requests WHERE session = ?1 AND context > 0 ORDER BY id DESC LIMIT 1",
        { { integer = id } })
      local row = if last ~= nil then last[1] else nil end
      if row ~= nil then context = row:integer(1) end
      local named, _ = db:rows("SELECT name FROM sessions WHERE id = ?1", { { integer = id } })
      local named_row = if named ~= nil then named[1] else nil end
      if named_row ~= nil and not named_row:is_null(1) then chat_name = named_row:text(1) end
      -- What it did last, as the namer summed it up: the lists' line, kept across a restart.
      summary = Sessions.doing(db, id)
    end
    -- Messages kept with no time (older sessions) have none: 0.
    while #ats < #s.messages do ats[#ats + 1] = 0 end
    -- When each prompt waiting now was first shown, by its words; one taken leaves, so the same words sent again
    -- later get their own time.
    local waited: {string: integer} = {}
    local function show(now: boolean)
      if here == nil then return end
      -- The words streaming in are joined only for a view that is written.
      if not now and not here.due() then return end
      -- Messages only grow; should they shrink, the times past the end go.
      while #ats > #s.messages do table.remove(ats) end
      local at = Clock.now_ns() // Clock.seconds(1)
      while #ats < #s.messages do ats[#ats + 1] = at end
      -- A turn resumed from a session that kept no times: its last message counts from when it is first shown, so
      -- "Thinking" counts up from there rather than from each view.
      local n = #ats
      if state == "working" and n > 0 and ats[n] == 0 then
        table.remove(ats)
        ats[#ats + 1] = at
      end
      -- Then the prompts typed during the turn that it has not taken yet, marked waiting.
      local messages, shown_ats = s.messages, ats
      local queued = waiting_prompts(steers, later)
      local still: mut {string: integer} = {}
      if #queued > 0 then
        local all: mut {Json.Value} = {}
        local all_ats: mut {integer} = {}
        for i, m in ipairs(s.messages) do
          all[i], all_ats[i] = m, ats[i] or 0
        end
        for _, line in ipairs(queued) do
          local first_at = still[line] or waited[line] or at
          still[line] = first_at
          all[#all + 1] = { role = "user", content = line, waiting = true }
          all_ats[#all_ats + 1] = first_at
        end
        messages, shown_ats = all, all_ats
      end
      waited = still
      here.show({ terminal = here.name, session = s.id, cwd = here_cwd, model = s.model, effort = s.effort,
        state = state, writing = if writing and state == "working" then true else nil end,
        error = if failed ~= "" then failed else nil end, live = if #live > 0 then table.concat(live) else nil end,
        messages = messages, ats = shown_ats, context = context, target = target, program = Base.tool_program(),
        title = chat_name, summary = summary, kind = Kinds.COSMIC,
        note = told or (if halted then ChatView.STOPPED elseif stop_asked and state == "working" then ChatView.STOPPING else nil end) },
        now)
    end
    show_now = show
    rename = function(name: string)
      local said: string
      if name == "" then
        said = Name.RENAME_HINT
      elseif db == nil or id == nil then
        said = "This chat keeps no session to name"
      else
        local renamed, why = Sessions.rename(db, id, name)
        if renamed then
          chat_name = name
          said = "Named " .. name
        else
          said = "Could not name it: " .. why
        end
      end
      -- In herdr the title shows the new name, with a quiet note only where it did not take; a terminal says it.
      if here ~= nil then
        told = if name ~= "" and chat_name == name then nil else said end
        show(true)
      end
      if tty ~= nil then
        Term.note(tty, said)
      elseif here == nil then
        r.complain("chat: " .. said)
      end
    end
    local shown: function(event: Agent.Event) = if tty ~= nil then Term.on(tty) else events end
    local on: function(event: Agent.Event) = shown
    -- The terminal's line after a turn says the context too.
    if here ~= nil or tty ~= nil then
      on = function(e: Agent.Event)
        shown(e)
        if e.kind == "delta" and e.calls == true then
          -- The model writes an action, which comes whole: the view says so rather than Thinking.
          writing = true
          show(true)
        elseif e.kind == "delta" then
          if first_words == 0 then first_words = Clock.monotonic_ns() end
          live[#live + 1] = e.text
          show(false)
        elseif e.kind == "message" then
          live, writing = {}, false
          show(true)
        elseif e.kind == "request" then
          local q = e.request
          local used = (q.input_tokens or 0) + (q.cache_read or 0) + (q.cache_write_5m or 0) + (q.cache_write_1h or 0)
          if used > 0 then context = used end
        end
      end
    end
    if here ~= nil then
      if id ~= nil then here.front.resume(id) end
      here.front.status("idle")
      show(true)
    end
    -- Bracketed paste: a prompt of several lines that hc send (or a person) pastes comes as one.
    if here ~= nil or tty ~= nil then local _, _ = put("\27[?2004h") end
    -- A turn, told to herdr: working, then idle, or error and why.
    local function turn(go: Session.Go): boolean, string
      local started = Clock.monotonic_ns()
      first_words = 0
      if here ~= nil then
        state, failed = "working", ""
        live, summary, writing = {}, nil, false
        here.front.status("working")
        local _ = here.perf()
        show(true)
      end
      stop_asked, s.stopped, halted = false, false, false
      local tenths_before = if target > 0 then context * 10 // target else 0 end
      if tty ~= nil then Term.doing(tty, "working") end
      local ok, trouble = Session.turn(r, s, on, go, poll, steers)
      stop_asked = false
      halted = not ok and s.stopped
      if halted then
        ok, trouble = true, ""
        -- Stop stops what waits too, as Claude Code's interrupt does in bridge mode: the prompts typed during the
        -- turn are not sent (the mod puts their words back in the line). Only an /exit stays.
        for i = #steers, 1, -1 do
          table.remove(steers, i)
        end
        for i = #later, 1, -1 do
          if later[i] ~= "/exit" then table.remove(later, i) end
        end
      end
      if tty ~= nil then
        -- A shooting star crosses the line at each tenth of the context's target, as in the mod.
        if target > 0 and context * 10 // target > tenths_before then Term.comet(tty) end
        local seconds = (Clock.monotonic_ns() - started) // Clock.seconds(1)
        Term.ended(tty, Term.after(s.model, s.effort, context, target, seconds), if ok then nil else trouble end, halted)
      end
      if here ~= nil then
        -- One perf line a turn: how long it took, until the first words, and what writing its views cost.
        local fields: mut {string: Json.Value} = here.perf()
        fields["kind"], fields["ok"] = "turn", ok
        fields["turn_ms"] = (Clock.monotonic_ns() - started) / 1e6
        if first_words > 0 then fields["first_words_ms"] = (first_words - started) / 1e6 end
        fields["messages"], fields["context"] = #s.messages, context
        here.note(fields)
        state = if ok then "idle" else "error" end
        failed = if ok then "" else trouble end
        live = {}
        here.front.status(if ok then "idle" else "error" end, failed)
        show(true)
        -- A chat is named after its first turn, in a few words the namer reads from it, not its first words cut.
        if chat_name == nil and db ~= nil and id ~= nil and #s.messages > 0 then
          local said, _ = s:title()
          if said ~= nil and Name.ok(said) then
            local name = said:match("^%s*(.-)%s*$") or said
            local renamed, _ = Sessions.rename(db, id, name)
            if renamed then
              chat_name = name
              show(true)
            end
          end
        end
        -- Then what it does now, in a line the namer writes from the conversation's end (Will): the lists show it.
        if #s.messages > 0 then
          local asked = Clock.monotonic_ns()
          local line, why = s:summary()
          here.note({ kind = "summary", ok = line ~= nil, why = why,
            ms = (Clock.monotonic_ns() - asked) / 1e6 })
          if line ~= nil and line ~= "" and state ~= "working" then
            summary = line
            if db ~= nil and id ~= nil then local _, _ = Sessions.keep_doing(db, id, line) end
            show(true)
          end
        end
      end
      if not ok then return false, trouble end
      return true, ""
    end
    if s:unfinished() then
      local ok, trouble = turn(Session.resuming)
      if not ok and tty == nil then r.complain("chat: the unfinished turn: " .. trouble) end
    end
    -- The next line typed at the terminal, keeping the cache warm while it waits as [`Session.next_line`] does: nil
    -- at the input's end, or Ctrl-C on an empty line. Ctrl-C on a line with words empties it.
    local sky_shown = false
    local function typed_line(c: Term.Chat): string?
      local idle = Clock.now_ns()
      local sent = s.sent_ns
      local due: integer? = if sent ~= nil and keep > 0 then idle + Session.WARM_EVERY - (idle - sent) else nil end
      Term.draw(c)
      local held_signals = r.io.hold()
      -- An empty chat opens with a sky, as the herdr mod's does; it waits on no key.
      if #s.messages == 0 and c.sky == nil and not sky_shown and here == nil then
        sky_shown = true
        Term.sky(c, Term.carried_word(), s.id or 7)
      end
      local function done(line?: string): string?
        local caught = held_signals.caught()
        -- A signal but Ctrl-C ends the run as the hold ends: the terminal is given back first.
        if caught ~= 0 and caught ~= 2 and keys_saved ~= nil then
          Term.close(c)
          Term.restore(Fs.stdin, keys_saved)
        end
        held_signals.release()
        return line
      end
      while true do
        local caught = held_signals.caught()
        if caught == 2 then
          if c.line.text == "" then return done(nil) end
          held_signals.release()
          held_signals = r.io.hold()
          LineEdit.set(c.line, "")
          Term.draw(c)
        elseif caught ~= 0 then
          return done(nil)
        end
        local now = Clock.now_ns()
        if due ~= nil and now >= due then
          if now - idle >= keep then
            due = nil
          else
            local before = s.on
            s.on = nil
            local ok, why = s:warm()
            s.on = before
            if ok then
              due = Clock.now_ns() + Session.WARM_EVERY
            else
              due = nil
              complain("keeping the cache warm: " .. why)
            end
          end
        end
        local lines = Term.read(c, Term.wait_ns(c, Clock.ms(250)))
        Term.animate(c)
        if lines == nil then return done(nil) end
        local next_one: string? = nil
        for _, l in ipairs(lines) do
          if l ~= "\27" then
            if next_one == nil then next_one = l else later[#later + 1] = l end
          end
        end
        if next_one ~= nil then return done(next_one) end
        -- Not while the person types a line: it would be lost.
        if c.line.text == "" and upgrade_due() then return done(Upgrade.LINE) end
      end
    end
    -- The chat starts again as herdr starts it (cmd.cosmic.agent.fronts): the tool, `chat --session <id>`, and the
    -- options it was given. Held, the process outside does it, as the sandbox can neither see the new file nor
    -- replace that process (cmd.cosmic.agent.held).
    local program = Base.tool_program()
    if here ~= nil and id ~= nil then
      if held_here then
        local base = r.io.env(Upgrade.ENV)
        if base ~= nil and base ~= "" then handoff = Upgrade.handoff(base) end
        -- Not for the tools: a chat a run starts would take it for its own.
        local _, _ = Env.set(Upgrade.ENV, nil)
      else
        watch = Upgrade.watch(program)
      end
    end
    -- Upgrades the chat: returns only where it cannot, saying why, or, held, the code that asks the process outside.
    local function upgrade(): integer?
      wanted = false
      local why: string
      local w, h = watch, handoff
      if here == nil or id == nil then
        why = "only a chat a frontend draws starts again"
      elseif held_here then
        if h == nil then
          why = "the process outside the sandbox does not start it again"
        else
          local code, not_yet = Upgrade.ask(h, assert(id))
          if code ~= nil then return code end
          -- It answers within a moment: go, or why not.
          if not_yet == "" then return nil end
          why = not_yet
        end
      elseif w == nil then
        why = "no " .. program .. " found to start again"
      else
        -- Checked before the terminal is given back: one that does not start costs nothing.
        local ready, not_ready = Upgrade.ready(program)
        if ready == nil then
          Upgrade.seen(w)
          why = not_ready
        else
          -- The chat ends first, as /exit ends it, so the session closes (its worker and servers end with it);
          -- this process becomes the new cosmic after.
          restart_with, restart_id = Upgrade.again(ready, assert(id), carried), id
          return Upgrade.CODE
        end
      end
      told = "could not upgrade: " .. why
      show(true)
      return nil
    end
    local function cut(): string?
      return if upgrade_due() then Upgrade.LINE else nil end
    end
    while true do
      -- A /upgrade typed during the turn comes first, now the turn is over.
      local queued = (if wanted then Upgrade.LINE else nil end) or table.remove(steers, 1) or table.remove(later, 1)
      local line = queued or (if tty ~= nil then typed_line(tty) else Session.next_line(r, s, "chat", "> ", keep, nil,
        if watch ~= nil or handoff ~= nil then cut else nil end) end)
      local pasted = queued == nil and line ~= nil and line:sub(1, 6) == "\27[200~"
      local read = 1
      if line ~= nil then line = Paste.joined(pasting, line) end
      while line == nil and #pasting > 0 do
        local more = r.io.read_line("")
        if more == nil then break end
        read = read + 1
        line = Paste.joined(pasting, more)
      end
      -- The terminal echoed the paste with its marks: write the prompt again without them.
      if pasted and line ~= nil and here ~= nil and r.io.tty() then
        local _, _ = put(Paste.reecho(read, "> ", line))
      end
      if line == nil or line == "/exit" then
        if tty ~= nil then
          Term.close(tty)
          if keys_saved ~= nil then Term.restore(Fs.stdin, keys_saved) end
        end
        if here ~= nil or tty ~= nil then local _, _ = put("\27[?2004l") end
        -- Ended by the person: herdr is not to start it again, and the mod shows it ended.
        if here ~= nil then
          here.front.forget()
          here.front.status("clear")
          state = "ended"
          show(true)
        end
        return OK
      end
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif line == Upgrade.LINE then
        local code = upgrade()
        if code ~= nil then
          -- Started again, by the process outside or after the session closes: the terminal as /exit leaves it.
          if tty ~= nil then
            Term.close(tty)
            if keys_saved ~= nil then Term.restore(Fs.stdin, keys_saved) end
          end
          local _, _ = put("\27[?2004l")
          return code
        end
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      -- A /stop that came after its turn ended has nothing to stop.
      elseif line ~= "/stop" and not line:match("^%s*$") then
        told = nil
        -- Files the mod attached, and images commented on, are read here, where the chat runs: the mod sends paths.
        local text, images = Attach.expand(line, Attach.read)
        local ok, trouble = turn(Session.prompting(text, images))
        if not ok and tty == nil then r.complain("chat: " .. trouble) end
      end
    end
  end, nil, { briefs = if here ~= nil then here.briefs else nil end,
    terminals = function(model: string?, full: boolean): Session.Terminals?
      return Fronts.terminals(r, model, full)
    end })
  local run, again_id = restart_with, restart_id
  if run == nil or again_id == nil then return code end
  r.complain("upgrade: " .. Upgrade.restart(run))
  -- It could not become the new cosmic: the chat goes on, in this process, on its session.
  Upgrade.resumed(got, again_id)
  return CosmicChat.run(r, got)
end

return CosmicChat
