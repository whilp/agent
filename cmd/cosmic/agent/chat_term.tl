--- A chat drawn in its own terminal from the views the bridge writes (doc/guides/internal/chat-protocol.md): one more frontend
--- beside herdr's mod, for where only the terminal shows (herdr's phone app, herdr's other layouts, ssh). What is
--- done scrolls up as text, as `cosmic agent chat` prints it ([`cmd.cosmic.agent.term`]): the model's words, a line
--- for each run, a line after each turn. The live area holds the line streaming in, what the turn does, and an ask
--- with its choices, which a number answers. Each entry prints once, when it is whole.
---
---     local out: {string} = {}
---     local io: Term.Io = { write = function(t: string) table.insert(out, t) end,
---       read = function(_: integer): string? return "" end, size = function(): (integer, integer) return 46, 30 end,
---       now = function(): integer return 0 end, color = false }
---     local c = ChatTerm.new(Term.new(io, {}), Kinds.BRIDGE)
---     ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "idle", messages = {
---       { role = "user", content = "hi" }, { role = "assistant", content = { { type = "text", text = "Hello." } } } } })
---     assert(table.concat(out):find("Hello.", 1, true) ~= nil)

local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Entries = require("cmd.cosmic.agent.chat_entries")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Term = require("cmd.cosmic.agent.term")

local record ChatTerm
  --- One chat's terminal: what it printed, and the turn it draws.
  record Chat
    term: Term.Chat
    kind: Kinds.Kind
    --- The entries (and runs of a group) printed, by id.
    printed: mut {string: boolean}
    --- Whether the first view was drawn: it prints the prompts too, as no one typed them here.
    mut drawn: boolean
    --- The state of the last view, when its turn began, and its note and error, printed once each.
    mut state: string
    mut began: integer
    mut note?: string
    --- The link's words last drawn, so a change prints once.
    mut link?: string
    mut error?: string
    --- The choices of the ask on screen, by number: what each sends.
    mut choices: mut {string}
    mut labels: mut {string}
    --- The last run whole, for /more.
    mut last?: {string: Json.Value}
  end
end

-- SGR: dim and its end, red for a failure's mark.
local DIM <const>, NORMAL <const>, RED <const>, PLAIN <const> = "\27[2m", "\27[22m", "\27[31m", "\27[39m"

local function sgr(c: ChatTerm.Chat, on: string, text: string, off: string): string
  if not c.term.io.color then return text end
  return on .. text .. off
end

--- `text` with control bytes but tab taken out.
local function plain(text: string): string
  local clean = text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\xC2[\x80-\x9F]", "")
  return clean
end

--- The lines of `text` (Markdown) styled as the terminal chat styles them.
local function styled(c: ChatTerm.Chat, text: string, fenced: boolean): {string}
  local out: mut {string} = {}
  local fence = fenced
  for l in (text .. "\n"):gmatch("(.-)\n") do
    local line: string
    line, fence = Term.style(l, fence, c.term.io.color)
    out[#out + 1] = line
  end
  if #out > 1 and out[#out] == "" then table.remove(out) end
  return out
end

--- The lines of an entry's parts: prose styled, code dim.
local function parts(c: ChatTerm.Chat, list: Json.Value?, mark: string): {string}
  local out: mut {string} = {}
  local items = if list ~= nil then Json.array_of(list) else nil end
  for _, p in ipairs(items or {}) do
    local part = Json.object_of(p) or {}
    local text = Json.string_of(part["text"]) or ""
    for _, l in ipairs(styled(c, text, part["kind"] == "code")) do
      out[#out + 1] = l
    end
  end
  if #out > 0 and mark ~= "" then out[1] = mark .. out[1] end
  return out
end

--- A run's line: ▸ what it did and how long it took, or ✗ and how it ended, and an ask the person denied; its
--- words cut to one line of the terminal, which a phone makes narrow. An allowed ask goes unsaid: most are.
local function run_line(c: ChatTerm.Chat, run: {string: Json.Value}): string
  local took = Json.string_of(run["took"])
  local asked = Json.string_of(run["asked"])
  local how = ""
  if run["status"] == "failed" then
    how = Json.string_of(run["ending"]) or Entries.failure(Json.string_of(run["output"]) or "") or "failed"
  elseif run["status"] == "stopped" then
    how = "stopped"
  end
  local denied = if asked ~= nil and asked ~= "you allowed" then " · " .. plain(asked) else "" end
  local said = plain(Json.string_of(run["summary"]) or "")
  local columns, _ = c.term.io.size()
  local width = (if columns > 0 then columns else 80 end) - 3
  local tail = (if how ~= "" then " · " .. plain(how) else "" end) .. (if took ~= nil then " · " .. took else "" end) ..
    denied
  -- Too wide: the time goes first, then the words are cut.
  if (utf8.len(said .. tail) or 0) > width then
    tail = (if how ~= "" then " · " .. plain(how) else "" end) .. denied
  end
  local summary = Term.fit(said, math.max(12, width - (utf8.len(tail) or #tail)))
  if run["status"] == "failed" then
    return sgr(c, RED, "✗ ", PLAIN) .. sgr(c, DIM, summary .. tail, NORMAL)
  end
  return sgr(c, DIM, "▸ " .. summary .. tail, NORMAL)
end

--- A chat drawn on `term`, of kind `kind`: its functions are the kind's, numbers answer an ask, and /more shows the
--- last run whole.
function ChatTerm.new(term: Term.Chat, kind: Kinds.Kind): ChatTerm.Chat
  local c: ChatTerm.Chat = { term = term, kind = kind, printed = {}, drawn = false, state = "idle", began = 0,
    choices = {}, labels = {} }
  local own: mut {Term.Function} = {}
  for _, f in ipairs(Json.array_of(ChatView.functions("cosmic", kind)) or {}) do
    local o = Json.object_of(f) or {}
    local call, about = Json.string_of(o["call"]), Json.string_of(o["about"])
    if call ~= nil and about ~= nil then own[#own + 1] = { call = call, about = about } end
  end
  own[#own + 1] = { call = "/more", about = "Show the last run whole: its code and what it printed" }
  own[#own + 1] = { call = "/help", about = "List these functions and the keys" }
  term.functions = own
  term.more = function() ChatTerm.more(c) end
  -- A number answering an ask echoes as the choice it names; so does the choice's call, as another view of the
  -- chat (the herdr mod's buttons) types it.
  term.echo = function(text: string): string
    local n = math.tointeger(tonumber(text:match("^%s*(%d+)%s*$") or ""))
    local label = if n ~= nil then c.labels[n] else nil end
    local trimmed = text:match("^%s*(.-)%s*$") or text
    for i, call in ipairs(c.choices) do
      if label == nil and call == trimmed then label = c.labels[i] end
    end
    if label == nil or label == "" then return text end
    return label
  end
  return c
end

--- Prints the last run whole: its code and what it printed.
function ChatTerm.more(c: ChatTerm.Chat)
  local run = c.last
  if run == nil then
    Term.note(c.term, "No run yet.")
    return
  end
  local lines: mut {string} = { run_line(c, run) }
  local code = Json.object_of(run["code"]) or {}
  for _, l in ipairs(styled(c, Json.string_of(code["text"]) or "", true)) do
    lines[#lines + 1] = l
  end
  local output = Json.string_of(run["output"])
  if output ~= nil and output ~= "" then
    for _, l in ipairs(styled(c, output, true)) do
      lines[#lines + 1] = l
    end
  end
  Term.print(c.term, lines)
end

--- What a line the person typed sends: while an ask is on screen, its number sends that choice; else the line.
function ChatTerm.typed(c: ChatTerm.Chat, line: string): string
  local n = math.tointeger(tonumber(line:match("^%s*(%d+)%s*$") or ""))
  local choice = if n ~= nil then c.choices[n] else nil end
  return choice or line
end

--- The live area's lines for `ask`: what Claude Code asks, and its choices numbered.
local function ask_lines(c: ChatTerm.Chat, ask: {string: Json.Value}): {string}
  local lines: mut {string} = {}
  local summary = plain(Json.string_of(ask["summary"]) or Json.string_of(ask["question"]) or "")
  lines[1] = sgr(c, "\27[1m", plain(Json.string_of(ask["tool"]) or "Ask") .. "? ", "\27[22m") .. summary
  local code = Json.object_of(ask["code"])
  local text = if code ~= nil then Json.string_of(code["text"]) else nil end
  if text ~= nil and text ~= summary then
    local shown = 0
    for l in (text .. "\n"):gmatch("(.-)\n") do
      shown = shown + 1
      if shown > 4 then
        lines[#lines + 1] = sgr(c, DIM, "  …", NORMAL)
        break
      end
      lines[#lines + 1] = sgr(c, DIM, "  " .. plain(l), NORMAL)
    end
  end
  local choices: mut {string} = {}
  local labels: mut {string} = {}
  local said: mut {string} = {}
  for i, ch in ipairs(Json.array_of(ask["choices"]) or {}) do
    local o = Json.object_of(ch) or {}
    local call = Json.string_of(o["call"]) or ""
    choices[#choices + 1] = call
    local word = plain(Json.string_of(o["label"]) or "")
    labels[#labels + 1] = word
    local label = tostring(i) .. " " .. word
    said[#said + 1] = label
  end
  c.choices, c.labels = choices, labels
  lines[#lines + 1] = table.concat(said, " · ")
  local typing = Json.string_of(ask["typing"])
  if typing ~= nil then lines[#lines + 1] = sgr(c, DIM, plain(typing), NORMAL) end
  return lines
end

--- Draws the words streaming in, `words`, alone: the cheap draw between views.
function ChatTerm.live(c: ChatTerm.Chat, words: string)
  local t = c.term
  t.live = words:match("([^\n]*)\n*$") or ""
  if words ~= "" and t.doing == "thinking" then t.doing = "writing" end
  Term.draw(t)
end

--- Draws view `v` (what the bridge gives its frontend): prints the entries that are whole and not printed yet, and
--- draws the live area again: the line streaming in, what the turn does, the ask.
function ChatTerm.show(c: ChatTerm.Chat, v: ChatView.View)
  local t = c.term
  local entries = Entries.entries(v.messages, v.ats, v.asked, v.dropped, v.state ~= "working" and v.state ~= "blocked",
    nil, c.kind.call, v.cwd)
  local out: mut {string} = {}
  local function add(line: string)
    out[#out + 1] = line
  end
  local running: string? = nil
  local function print_run(run: {string: Json.Value})
    local id = Json.string_of(run["id"]) or ""
    if run["status"] == "running" then
      running = plain(Json.string_of(run["summary"]) or "")
      return
    end
    c.last = run
    if c.printed[id] == true then return end
    c.printed[id] = true
    add(run_line(c, run))
  end
  for _, e in ipairs(entries) do
    local entry = Json.object_of(e) or {}
    local id = Json.string_of(entry["id"]) or ""
    local kind = entry["kind"]
    if kind == "runs" then
      for _, r in ipairs(Json.array_of(entry["runs"]) or {}) do
        print_run(Json.object_of(r) or {})
      end
    elseif kind == "run" then
      print_run(entry)
    elseif c.printed[id] == nil and entry["waiting"] ~= true then
      c.printed[id] = true
      if kind == "you" then
        -- A prompt typed here printed as it was sent: only the first view's (a resumed chat's) print.
        if not c.drawn then
          if #out > 0 then add("") end
          for _, l in ipairs(parts(c, entry["parts"], "> ")) do
            add(sgr(c, "\27[1m", l, "\27[22m"))
          end
        end
      elseif kind == "said" then
        if #out > 0 or c.drawn then add("") end
        for _, l in ipairs(parts(c, entry["parts"], "")) do
          add(l)
        end
      elseif kind == "note" or kind == "point" or kind == "quote" then
        add(sgr(c, DIM, plain(Json.string_of(entry["text"]) or ""), NORMAL))
      end
    end
  end
  c.drawn = true
  local working = v.state == "working" or v.state == "blocked"
  if working and c.state ~= "working" and c.state ~= "blocked" then c.began = t.io.now() end
  local ended = not working and (c.state == "working" or c.state == "blocked")
  c.state = v.state
  local why = v.error
  if why ~= nil and why ~= c.error then
    local said, _ = Entries.error_sentence(why)
    add(sgr(c, RED, "✗ ", PLAIN) .. plain(said))
  end
  c.error = why
  local note = v.note
  if note ~= nil and note ~= c.note then add(sgr(c, DIM, plain(note), NORMAL)) end
  c.note = note
  local link = v.link
  local link_said = if link ~= nil then link.said else nil end
  if link_said ~= nil and link_said ~= c.link then add(sgr(c, DIM, plain(link_said), NORMAL)) end
  c.link = link_said
  if ended then
    local seconds = (t.io.now() - c.began) // Clock.seconds(1)
    add(sgr(c, DIM, Term.after(v.model, v.effort, v.context or 0, v.target or 0, seconds), NORMAL))
    add("")
  end
  -- The live words: their last line, as it grows; the whole reply prints once it comes.
  local live = v.live or ""
  t.live = live:match("([^\n]*)\n*$") or ""
  local ask = Json.object_of(v.ask)
  if ask ~= nil then
    t.above = ask_lines(c, ask)
  else
    t.above, c.choices, c.labels = nil, {}, {}
  end
  local doing: string? = nil
  local run_now = running
  if ask ~= nil then
    doing = nil
  elseif run_now ~= nil then
    doing = "running " .. Term.fit(run_now, 40)
  elseif working then
    doing = if live ~= "" then "writing" else "thinking" end
  end
  if doing ~= nil and t.doing == nil then t.since = c.began end
  t.doing = doing
  if #out > 0 then Term.print(t, out) else Term.draw(t) end
end

return ChatTerm
