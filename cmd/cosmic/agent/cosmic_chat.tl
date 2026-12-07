--- The bridge's host for cosmic's own agent ([`CosmicChat.run`], `cosmic agent chat`): the agent runs in this process,
--- each turn a call of [`Session.turn`] whose events come back through a function, as Claude Code's come back as
--- lines to the bridge for it (cmd.cosmic.agent.bridge). Both write a chat as the chat protocol has it
--- ([`ChatFiles.open`]) for the frontend [`Fronts.open`] picks; the agent below names no frontend.

local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Clock = require("cosmic.clock")
local Defaults = require("cmd.cosmic.agent.defaults")
local Env = require("cosmic.env")
local Flags = require("cosmic.flags")
local Fronts = require("cmd.cosmic.agent.fronts")
local Fs = require("cosmic.fs")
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
local type ChatFiles = require("cmd.cosmic.agent.chat_files")
local ChatLoop = require("cmd.cosmic.agent.chat_loop")
local CosmicLink = require("cmd.cosmic.agent.cosmic_link")

local record CosmicChat
end

local type Run = Base.Run
local OK = Base.OK
local REFUSED = Base.REFUSED
local put = Base.put

--- Where typed lines come from for a chat a frontend draws, where `run`'s io is stood in (a test): a line read at
--- the prompt once the chat is idle, else one typed while the model works; nil where the io is the process's own,
--- which the loop reads itself.
local function stood_in(r: Run, c: CosmicLink.State): (function(still: function(): boolean): string?)?
  if r.io == Base.standard then return nil end
  return function(still: function(): boolean): string?
    while still() do
      if not c.running and #c.queued == 0 and c.state ~= "working" then
        return r.io.read_line("> ")
      end
      -- Typed while the model works: once the turn runs.
      local typed = if c.running then r.io.typed() else nil end
      if typed ~= nil then return typed end
      -- A test: no wait, so a line typed meanwhile is there by the turn's next look.
      local _, _ = Clock.sleep(0)
    end
    return ""
  end
end

--- A chat a frontend draws ([`Fronts.open`]): the chat loop every bridge backend runs in ([`ChatLoop.run`]), with
--- the agent in this process as its backend ([`CosmicLink`]).
local function drawn(r: Run, got: Flags.Parsed, first: string?, keep: integer, here: ChatFiles.Chat,
                     carried: {string}): integer
  local restart_with: {string}? = nil
  local restart_id: integer? = nil
  local code = Session.with_session(r, "chat", got, function(s: Agent.Session): integer
    local c = CosmicLink.state(s)
    local b = CosmicLink.backend(r, s, c, { keep = keep, chat = here })
    local id = s.id
    local program = Base.tool_program()
    -- The chat starts again as herdr starts it (cmd.cosmic.agent.fronts): the tool, `chat --session <id>`, and the
    -- options it was given.
    local again: {string} = if id ~= nil then Upgrade.again(program, id, carried) else { program, "agent", "chat" } end
    -- Held, the process outside starts it again, as the sandbox can neither see the new file nor replace that
    -- process (cmd.cosmic.agent.held).
    local handoff: Upgrade.Handoff? = nil
    if r.io.env("COSMIC_AGENT_HELD") == "1" and id ~= nil then
      local base = r.io.env(Upgrade.ENV)
      if base ~= nil and base ~= "" then handoff = Upgrade.handoff(base) end
      -- Not for the tools: a chat a run starts would take it for its own.
      local _, _ = Env.set(Upgrade.ENV, nil)
    end
    -- The session closes before the newer cosmic runs, so its worker and servers end with it.
    local o: ChatLoop.Options = { first = first, input = stood_in(r, c), handoff = handoff, handoff_id = id,
      defer_restart = true }
    local ended = ChatLoop.run(r, b, here, again, o)
    if ended == Upgrade.CODE and o.restarted ~= nil then
      restart_with, restart_id = o.restarted, id
    end
    return ended
  end, nil, { briefs = here.briefs, terminals = function(model: string?, full: boolean): Session.Terminals?
    return Fronts.terminals(r, model, full)
  end })
  local run, again_id = restart_with, restart_id
  if run == nil or again_id == nil then return code end
  r.complain("upgrade: " .. Upgrade.restart(run))
  -- It could not become the new cosmic: the chat goes on, in this process, on its session.
  Upgrade.resumed(got, again_id)
  return CosmicChat.run(r, got)
end

--- `cosmic agent chat`: a chat with cosmic's own agent, hosted in this process. Where a frontend draws it
--- ([`Fronts.open`]), it runs on the chat loop every bridge backend runs in ([`ChatLoop.run`], [`CosmicLink`]).
--- Else it reads prompts at a terminal ([`Term`], which draws the events) or from standard input (which it prints
--- to), and runs each as a turn of the session ([`Session.turn`]).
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
  if here ~= nil then return drawn(r, got, first, keep, here, carried) end
  -- No frontend: the chat draws at the terminal ([`Term`]), or reads lines and prints.
  return Session.with_session(r, "chat", got, function(s: Agent.Session): integer
    local later: mut {string} = {}
    if first ~= nil then later[1] = first end
    -- What a person types while the model works: /later waits for the turn to end.
    local steers: mut {string} = {}
    -- The lines of a bracketed paste not yet ended ([`Paste.joined`]).
    local pasting: mut {string} = {}
    -- /stop typed while the model works stops the turn, as Ctrl-C does. It holds until the turn ends, as the
    -- steering poll may read it before the stopping one asks.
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
    -- What the chat says that is no message: on its line at a terminal, else on standard error.
    local function say(said: string)
      if tty ~= nil then Term.note(tty, said) else r.io.err(said) end
    end
    local function complain(why: string)
      if tty ~= nil then Term.note(tty, "chat: " .. why) else r.complain("chat: " .. why) end
    end
    -- A /login line keeps its key: it never reaches the model or a log.
    local function login(line: string)
      say(if Defaults.is(line) then Defaults.line(r, line) else Login.line(r, line) end)
    end
    -- A /rename line names the chat ([`Name.rename`]): it never reaches the model.
    local db, id = s.db, s.id
    local function rename(name: string)
      local said: string
      if name == "" then
        said = Name.RENAME_HINT
      elseif db == nil or id == nil then
        said = "This chat keeps no session to name"
      else
        local renamed, why = Sessions.rename(db, id, name)
        said = if renamed then "Named " .. name else "Could not name it: " .. why end
      end
      if tty ~= nil then Term.note(tty, said) else r.complain("chat: " .. said) end
    end
    -- A line typed while the model works.
    local function steer(typed: string)
      local line = Attach.pasted(typed, Attach.is_file)
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      elseif line == "/stop" then
        stop_asked = true
      elseif line == "/exit" or line == Upgrade.LINE then
        later[#later + 1] = line
      elseif line:sub(1, 7) == "/later " then
        local rest = line:sub(8)
        later[#later + 1] = rest
      elseif Attach.carries(line) then
        -- Steering words go in as text: a prompt that carries files or comments waits for the turn to end.
        later[#later + 1] = line
      elseif not line:match("^%s*$") then
        steers[#steers + 1] = line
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
    local context = 0
    local target = Usage.target(Base.env_of(r)("CONTEXT_TARGET"))
    if tty ~= nil and db ~= nil and id ~= nil then
      -- A chat going on starts from the context its last request filled, not from empty.
      local last, _ = db:rows("SELECT context FROM requests WHERE session = ?1 AND context > 0 ORDER BY id DESC LIMIT 1",
        { { integer = id } })
      local row = if last ~= nil then last[1] else nil end
      if row ~= nil then context = row:integer(1) end
    end
    local shown: function(event: Agent.Event) = if tty ~= nil then Term.on(tty) else events end
    local on: function(event: Agent.Event) = shown
    -- The terminal's line after a turn says the context too.
    if tty ~= nil then
      on = function(e: Agent.Event)
        shown(e)
        if e.kind == "request" then
          local q = e.request
          local used = (q.input_tokens or 0) + (q.cache_read or 0) + (q.cache_write_5m or 0) + (q.cache_write_1h or 0)
          if used > 0 then context = used end
        end
      end
      -- Bracketed paste: a prompt of several lines a person pastes comes as one.
      local _, _ = put("\27[?2004h")
    end
    local function turn(go: Session.Go): boolean, string
      local started = Clock.monotonic_ns()
      stop_asked, s.stopped = false, false
      local tenths_before = if target > 0 then context * 10 // target else 0 end
      if tty ~= nil then Term.doing(tty, "working") end
      local ok, trouble = Session.turn(r, s, on, go, poll, steers)
      stop_asked = false
      local halted = not ok and s.stopped
      if halted then
        ok, trouble = true, ""
        -- Stop stops what waits too: the prompts typed during the turn are not sent. Only an /exit stays.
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
      if #s.messages == 0 and c.sky == nil and not sky_shown then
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
      end
    end
    while true do
      local queued = table.remove(steers, 1) or table.remove(later, 1)
      local line = queued or (if tty ~= nil then typed_line(tty) else Session.next_line(r, s, "chat", "> ", keep) end)
      if line ~= nil then line = Paste.joined(pasting, line) end
      while line == nil and #pasting > 0 do
        local more = r.io.read_line("")
        if more == nil then break end
        line = Paste.joined(pasting, more)
      end
      if line == nil or line == "/exit" then
        if tty ~= nil then
          Term.close(tty)
          if keys_saved ~= nil then Term.restore(Fs.stdin, keys_saved) end
          local _, _ = put("\27[?2004l")
        end
        return OK
      end
      line = Attach.pasted(line, Attach.is_file)
      local name = Name.rename(line)
      if name ~= nil then
        rename(name)
      elseif line == Upgrade.LINE then
        -- Only a chat a frontend draws starts again ([`Upgrade`]).
        complain("could not upgrade: only a chat a frontend draws starts again")
      elseif Login.is(line) or Defaults.is(line) then
        login(line)
      -- A /stop that came after its turn ended has nothing to stop.
      elseif line ~= "/stop" and not line:match("^%s*$") then
        local text, images = Attach.expand(line, Attach.read)
        local ok, trouble = turn(Session.prompting(text, images))
        if not ok and tty == nil then r.complain("chat: " .. trouble) end
      end
    end
  end, nil, { terminals = function(model: string?, full: boolean): Session.Terminals?
    return Fronts.terminals(r, model, full)
  end })
end

return CosmicChat
