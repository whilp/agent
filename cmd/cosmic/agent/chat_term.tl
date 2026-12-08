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
local DocThreads = require("cmd.cosmic.agent.doc_threads")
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
    --- The chat's doc, where it has one: the terminal draws it in place of the log (doc mode), each paragraph
    --- numbered and each thread under its paragraph.
    mut doc?: DocThreads.Doc
    --- What the doc's screen last drew, so a view that changes nothing in it draws nothing.
    mut doc_drawn?: string
    --- Comments typed here and not sent yet (`N words`, `pN words`, other words): an empty Enter sends them.
    mut drafts: mut {string}
    -- The terminal's columns when the doc was drawn: a resize draws it again.
    mut doc_width?: integer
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
    choices = {}, labels = {}, drafts = {} }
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

-- The words of `text` in lines of at most `width` characters.
local function wrap(text: string, width: integer): {string}
  local lines: mut {string} = {}
  local line = ""
  for word in text:gmatch("%S+") do
    local n = utf8.len(line) or #line
    if line ~= "" and n + 1 + (utf8.len(word) or #word) > width then
      lines[#lines + 1] = line
      line = word
    else
      line = if line == "" then word else line .. " " .. word end
    end
  end
  if line ~= "" or #lines == 0 then lines[#lines + 1] = line end
  return lines
end

-- A thread's lines under its paragraph: open ones whole, done ones as one dim line.
local function thread_lines(c: ChatTerm.Chat, th: DocThreads.Thread, width: integer): {string}
  local out: mut {string} = {}
  local first = th.entries[1]
  if th.state == "done" then
    local words = Term.fit(plain(if first ~= nil then first.text else "" end), math.max(10, width - 16))
    out[1] = sgr(c, DIM, "    ✓ " .. tostring(th.id) .. " " .. words, NORMAL)
    return out
  end
  local mark = if th.state == "asked" then sgr(c, "\27[33m", "?", PLAIN) else sgr(c, "\27[34m", "▸", PLAIN) end
  for i, e in ipairs(th.entries) do
    local who = if e.who == "agent" then sgr(c, "\27[34m", "agent", PLAIN) else sgr(c, DIM, "you", NORMAL) end
    -- The first line holds the mark, the number and who: every line wraps to fit after them.
    local wrapped = wrap(plain(e.text), math.max(10, width - 15))
    local lead = if i == 1 then "    " .. mark .. " " .. sgr(c, "\27[1m", tostring(th.id), "\27[22m") .. " " else "      " end
    out[#out + 1] = lead .. who .. ": " .. wrapped[1]!
    for k = 2, #wrapped do
      out[#out + 1] = "        " .. wrapped[k]!
    end
  end
  if th.moved == true then
    for _, l in ipairs(wrap("(its words are gone: on this paragraph now)", math.max(10, width - 6))) do
      out[#out + 1] = sgr(c, DIM, "      " .. l, NORMAL)
    end
  end
  return out
end

-- Draws the doc's screen where it changed: the file's paragraphs numbered, each thread under its paragraph, the
-- comments not sent yet, and how to comment.
local function draw_doc(c: ChatTerm.Chat)
  local d = c.doc
  if d == nil then return end
  local t = c.term
  local columns, _ = t.io.size()
  local width = math.max(20, math.min(if columns > 0 then columns else 80 end, 72))
  local text = d.text or ""
  local key = table.concat({ tostring(width), text, (Json.encode(DocThreads.view(d)) or ""),
    table.concat(c.drafts, "\n") }, "\0")
  c.doc_width = columns
  if key == c.doc_drawn then return end
  c.doc_drawn = key
  local open = 0
  for _, th in ipairs(d.threads) do
    if th.state ~= "done" then open = open + 1 end
  end
  local lines: mut {string} = { sgr(c, "\27[1m", d.path:match("([^/]+)$") or d.path, "\27[22m") ..
      sgr(c, DIM, " · r" .. tostring(d.rev) .. " · " .. tostring(open) .. " open", NORMAL), "" }
  local placed: mut {integer: boolean} = {}
  local paragraphs = DocThreads.paragraphs(text)
  for n, p in ipairs(paragraphs) do
    local heading = p.text:match("^#") ~= nil
    local words = plain((p.text:gsub("^#+%s*", ""):gsub("%*%*", "")))
    local tag = sgr(c, DIM, string.format("¶%-2d", n), NORMAL) .. " "
    for i, l in ipairs(wrap(words, width - 4)) do
      lines[#lines + 1] = (if i == 1 then tag else "    " end) .. (if heading then sgr(c, "\27[1m", l, "\27[22m") else l end)
    end
    for _, th in ipairs(d.threads) do
      local at = th.start
      local next_p = paragraphs[n + 1]
      if th.quote ~= nil and at ~= nil and placed[th.id] == nil and at >= p.start and (next_p == nil or at < next_p.start) then
        placed[th.id] = true
        for _, l in ipairs(thread_lines(c, th, width)) do
          lines[#lines + 1] = l
        end
      end
    end
    lines[#lines + 1] = ""
  end
  for _, th in ipairs(d.threads) do
    if placed[th.id] == nil then
      for _, l in ipairs(thread_lines(c, th, width)) do
        lines[#lines + 1] = l
      end
    end
  end
  for _, draft in ipairs(c.drafts) do
    local label = draft:gsub("^%[re (%d+)%] ", "reply %1: "):gsub("^%[note [^\n]-%] ", "comment: ")
    lines[#lines + 1] = sgr(c, "\27[33m", "  not sent: ", PLAIN) .. Term.fit(plain(label), width - 14)
  end
  local hint = "N words: reply · pN words: comment · " ..
    (if #c.drafts > 0 then "Enter: send " .. tostring(#c.drafts) else "words: on the whole doc" end)
  for _, l in ipairs(wrap(hint, width)) do
    lines[#lines + 1] = sgr(c, DIM, l, NORMAL)
  end
  t.io.write("\27[H\27[2J\27[3J")
  t.up = 0
  Term.print(t, lines)
end

--- Draws the doc again where the terminal changed size (herdr's phone, a split): a doc screen is drawn whole, not
--- scrolled, so it does not reflow by itself.
function ChatTerm.resized(c: ChatTerm.Chat)
  if c.doc == nil or c.doc_width == nil then return end
  local columns, _ = c.term.io.size()
  if columns ~= c.doc_width then draw_doc(c) end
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

--- What a line the person typed sends: while an ask is on screen, its number sends that choice. With a doc, a line
--- is a comment kept until an empty Enter sends them all: `N words` replies in thread N, `pN words` comments on
--- paragraph N, other words on the whole doc; a function (/stop) or a protocol line ([key K]) goes at once. Else
--- the line.
function ChatTerm.typed(c: ChatTerm.Chat, line: string): string
  local n = math.tointeger(tonumber(line:match("^%s*(%d+)%s*$") or ""))
  local choice = if n ~= nil then c.choices[n] else nil end
  if choice ~= nil then return choice end
  local d = c.doc
  if d == nil then return line end
  local trimmed = line:match("^%s*(.-)%s*$") or line
  -- A protocol line ([key K], [note ...], [re N]) comes from a frontend that keeps its own drafts: send it as is.
  if trimmed:match("^/") or trimmed:match("^%[") then return line end
  if trimmed == "" then
    if #c.drafts == 0 then return "" end
    local sent = table.concat(c.drafts, "\n")
    c.drafts = {}
    draw_doc(c)
    return sent
  end
  local tn, words = trimmed:match("^(%d+)%s+(.+)$")
  local pn, pwords = trimmed:match("^[pP](%d+)%s+(.+)$")
  local id = math.tointeger(tonumber(tn or ""))
  local known = false
  for _, th in ipairs(d.threads) do
    if th.id == id then known = true end
  end
  local para = DocThreads.paragraphs(d.text or "")[math.tointeger(tonumber(pn or "")) or 0]
  if known and words ~= nil then
    local reply = "[re " .. tostring(id) .. "] " .. words
    c.drafts[#c.drafts + 1] = reply
  elseif para ~= nil and pwords ~= nil then
    local quote = (d.text or ""):sub(para.start + 1, para.stop)
    local note = "[note " .. d.path .. " " .. tostring(para.start) .. " " .. tostring(para.stop) .. " " ..
      Json.quote(quote) .. "] " .. pwords
    c.drafts[#c.drafts + 1] = note
  else
    c.drafts[#c.drafts + 1] = trimmed
  end
  draw_doc(c)
  return ""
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
function ChatTerm.show(c: ChatTerm.Chat, v: ChatView.View, doc?: DocThreads.Doc)
  local t = c.term
  c.doc = doc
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
    if doc ~= nil then
      -- Doc mode: the doc's screen shows the chat; the log is the herdr mod's, folded.
      c.printed[id] = true
      for _, r in ipairs(Json.array_of(entry["runs"]) or {}) do
        local run = Json.object_of(r) or {}
        if run["status"] == "running" then running = plain(Json.string_of(run["summary"]) or "") end
        c.printed[Json.string_of(run["id"]) or ""] = true
      end
    elseif kind == "runs" then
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
  if ended and doc == nil then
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
  if doc ~= nil then
    draw_doc(c)
    if #out > 0 then Term.print(t, out) else Term.draw(t) end
    return
  end
  if #out > 0 then Term.print(t, out) else Term.draw(t) end
end

return ChatTerm
