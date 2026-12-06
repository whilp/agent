--- `cosmic agent chat` at a terminal: what it prints and the line it reads, drawn without a screen of its own. What
--- is done (the person's prompts, the model's words, a line for each run, a line for each turn) scrolls up as text;
--- below it a live area is drawn again as it changes: the words of the line streaming in, what the turn is doing,
--- and the line being typed ([`cmd.cosmic.agent.line_edit`]). The words for runs and errors are those the herdr mod
--- shows ([`cmd.cosmic.agent.chat_entries`]). Only text, SGR, CR, cursor moves and erase are written: the sandbox's
--- terminal filter passes them all, and the herdr reports (OSC) go their own way.
---
---     local styled, fence = Term.style("**bold** and `code`", false, true)
---     assert(styled == "\27[1mbold\27[22m and \27[36mcode\27[39m" and not fence)

local Agent = require("cosmic.agent")
local Assets = require("cosmic.web.assets")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Entries = require("cmd.cosmic.agent.chat_entries")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Fs = require("cosmic.fs")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Json = require("cosmic.json")
local LineEdit = require("cmd.cosmic.agent.line_edit")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local String = require("cosmic.string")
local sys = require("cosmic.sys")
local Tools = require("cosmic.agent.tools")

local record Term
  --- What the chat reads and writes: the terminal, or a test's.
  record Io
    write: function(text: string)
    --- The bytes typed, waiting at most `ns` for some: "" where none came, nil at the input's end.
    read: function(ns: integer): string?
    --- The terminal's columns and rows.
    size: function(): integer, integer
    --- The time, in nanoseconds, for how long a turn and a run take.
    now: function(): integer
    --- Whether to write colour (SGR) at all.
    color: boolean
  end

  --- One of the functions the line offers: what to type and what it does.
  record Function
    call: string
    about: string
  end

  --- A run the chat saw: its call, and its result once it came.
  record Run
    name: string
    input: {string: Json.Value}
    summary: string
    started: integer
    mut output?: string
    mut is_error?: boolean
  end

  --- A star of the sky: its cell, its character and its twinkle group.
  record Star
    x: integer
    y: integer
    ch: string
    group: integer
  end

  --- The sky an empty chat opens with ([`Term.sky`]): "cosmic" in stars among others, drifting apart.
  record Sky
    --- When it began, and when the word starts to drift apart (sooner once a key is typed).
    started: integer
    mut drift_at: integer
    --- The word's dots, in dots (two a cell across, four down), and where each goes as it drifts: its push across.
    dots: {{integer}}
    pushes: {integer}
    stars: {Star}
    --- Its cells across.
    columns: integer
  end

  --- The chat's terminal: what is drawn and the line typed.
  record Chat
    io: Io
    line: LineEdit.Editor
    --- The bytes read and not yet taken (a key not yet whole).
    mut held: string
    --- The prompt the line is drawn behind.
    prompt: string
    --- The rows from the live area's top to the cursor, as last drawn: what to go back up to draw it again.
    mut up: integer
    --- The model's line streaming in, not yet ended.
    mut live: string
    --- Whether a code fence is open in the words streaming in.
    mut fence: boolean
    --- How many deltas came since the last text: a text that came in pieces is shown already.
    mut pieces: integer
    --- What the turn is doing (nil between turns) and since when.
    mut doing?: string
    mut since: integer
    --- The second the live area was last drawn in, for the turn's clock.
    mut drawn_second: integer
    --- The last run, for /more, and the one running.
    mut last?: Run
    mut functions: {Function}
    --- The sky drawn above the line, while an empty chat opens.
    mut sky?: Sky
    --- When a shooting star began to cross the live area ([`Term.comet`]); nil for none.
    mut comet?: integer
    --- The functions a Tab listed, and the one the next Tab puts in the line, while the line is still what the
    --- last Tab left (`shown`): Tab after Tab goes through them, and wraps at the end.
    mut cycle?: Cycle
    --- Lines drawn between the streaming line and what the turn does: an ask and its choices (bridge mode's).
    mut above?: {string}
    --- What /more does, where the chat's runs are not cosmic's ([`Term.more`] otherwise).
    mut more?: function()
    --- How a line sent shows above the live area, where not as typed (an ask's number as the choice it names).
    mut echo?: function(text: string): string
  end
  record Cycle
    fits: {Function}
    mut at: integer
    mut shown: string
  end

  --- The functions the terminal's line offers: the chat's own from the mod's list, and /later, /more and /help.
  mut FUNCTIONS: {Function}
end

do
  local own: mut {Term.Function} = {}
  for _, f in ipairs(ChatView.FUNCTIONS) do
    if f.act == "stop" or f.act == "send" then
      own[#own + 1] = { call = f.call, about = f.about }
    end
  end
  own[#own + 1] = { call = "/later", about = "Send the rest of the line once the turn ends" }
  own[#own + 1] = { call = "/more", about = "Show the last run whole: its code and what it printed" }
  own[#own + 1] = { call = "/help", about = "List these functions and the keys" }
  Term.FUNCTIONS = own
end

-- SGR: bold, dim, their end; code colour and its end; red for a failure's mark.
local BOLD <const>, DIM <const>, NORMAL <const> = "\27[1m", "\27[2m", "\27[22m"
local CODE <const>, PLAIN <const> = "\27[36m", "\27[39m"
local RED <const> = "\27[31m"

--- `text` in `on` ... `off` where colour is written.
local function sgr(color: boolean, on: string, text: string, off: string): string
  if not color then return text end
  return on .. text .. off
end

--- `text` with control bytes but tab taken out: what the model, a file or a program says must not move the cursor.
local function plain(text: string): string
  local clean = text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\xC2[\x80-\x9F]", "")
  return clean
end

--- `line`, a line of Markdown, styled for a terminal: headings and **bold** bold, `code` in the code colour, a
--- bullet as •, a quote dim, and a code fence's lines dim. `fence` says whether a fence is open before the line; the
--- second result whether one is open after it. Without `color` the words are as written.
function Term.style(line: string, fence: boolean, color: boolean): string, boolean
  local text = plain(line)
  if text:match("^%s*```") ~= nil or text:match("^%s*~~~") ~= nil then
    return sgr(color, DIM, text, NORMAL), not fence
  end
  if fence then return sgr(color, DIM, text, NORMAL), true end
  if not color then return text, false end
  local heading = text:match("^#+%s+(.*)$")
  if heading ~= nil then return BOLD .. heading .. NORMAL, false end
  local quoted = text:match("^>%s?(.*)$")
  if quoted ~= nil then return DIM .. "│ " .. quoted .. NORMAL, false end
  local lead, rest = text:match("^(%s*)[-*+]%s+(.*)$")
  if lead ~= nil then text = lead .. "• " .. rest! end
  text = text:gsub("`([^`]+)`", CODE .. "%1" .. PLAIN)
  text = text:gsub("%*%*(.-)%*%*", BOLD .. "%1" .. NORMAL)
  return text, false
end

--- `n` in a few characters: 950, 12k, 1.2M.
function Term.human(n: integer): string
  if n < 1000 then return tostring(n) end
  if n < 1000000 then return tostring((n + 500) // 1000) .. "k" end
  return string.format("%.1fM", n / 1e6)
end

--- The words after a turn: the model (its short name), effort, context of its target and how long it took.
---
---     assert(Term.after("anthropic/claude-sonnet-5-5", "high", 52000, 250000, 12) == "✦✦ · Sonnet 5.5 · high · 52k/250k context · 12s")
function Term.after(model?: string, effort?: string, context: integer, target: integer, seconds: integer): string
  local words: mut {string} = {}
  -- A star for each tenth of the target the context fills, brighter as it nears it: the mod's sky in a line.
  local tenths = if target > 0 then math.min(10, context * 10 // target) else 0 end
  if tenths > 0 then
    words[#words + 1] = string.rep("·", math.max(0, tenths - 2)) .. string.rep("✦", math.min(2, tenths))
  end
  -- The model's short name ("Sonnet 5.5"): the line fits a phone's width.
  if model ~= nil and model ~= "" then
    words[#words + 1] = ChatView.model_name(model):match("[^/]*$") or model
  end
  if effort ~= nil and effort ~= "" then words[#words + 1] = effort end
  if context > 0 then
    words[#words + 1] = Term.human(context) .. "/" .. Term.human(target) .. " context"
  end
  words[#words + 1] = Entries.took(seconds)
  return table.concat(words, " · ")
end

--- What the person typed in `messages` (the API's), oldest first: the line's history.
function Term.prompts(messages: {Json.Value}): {string}
  local out: mut {string} = {}
  for _, m in ipairs(messages) do
    local msg = Json.object_of(m)
    if msg ~= nil and Json.string_of(msg["role"]) == "user" then
      local content = msg["content"]
      local text = Json.string_of(content)
      if text == nil then
        local blocks = Json.array_of(content)
        local first = if blocks ~= nil then Json.object_of(blocks[1]) else nil end
        if first ~= nil and Json.string_of(first["type"]) == "text" then
          text = Json.string_of(first["text"])
        end
      end
      if text ~= nil and text:match("^%s*$") == nil and out[#out] ~= text then
        out[#out + 1] = text
      end
    end
  end
  return out
end

--- A chat on `io`, its line's history `history` (oldest first).
function Term.new(io: Term.Io, history: {string}): Term.Chat
  return { io = io, line = LineEdit.new(history), held = "", prompt = "> ", up = 0, live = "", fence = false,
    pieces = 0, since = 0, drawn_second = -1, functions = Term.FUNCTIONS }
end

-- The sky's rows: a row of stars, the word's four, a row of stars.
local SKY_ROWS <const> = 6
-- How long the word stands before it drifts, and how long the drift takes, in ms.
local SKY_HOLD_MS <const> = 1600
local SKY_DRIFT_MS <const> = 700
-- How many stars a sky has for each ten cells across.
local SKY_STARS_PER_TEN <const> = 2

--- The word the herdr mod spells in stars, read from its sky.js (WORD) so both spell it alike: its rows of `#`.
function Term.word(source: Assets.Source): {string}
  local asset, _ = source:get("sky.js")
  if asset == nil then return {} end
  local body = asset.data:match("const WORD = %[(.-)%];")
  if body == nil then return {} end
  local rows: mut {string} = {}
  for row in body:gmatch('"([# ]*)"') do
    rows[#rows + 1] = row
  end
  return rows
end

--- The word the tool carries (its herdr kit's sky.js), else the checkout's.
function Term.carried_word(): {string}
  local carried = Assets.under(Assets.embedded(), "herdr/")
  local found = Term.word(carried)
  if #found > 0 then return found end
  return Term.word(Assets.directory("cmd/cosmic/static/herdr"))
end

--- mulberry32, the herdr mod's seeded random source, so a chat's sky is its own.
local function seeded(seed: integer): function(): number
  local state = seed & 0xffffffff
  local function mul(a: integer, b: integer): integer return (a * b) & 0xffffffff end
  return function(): number
    state = (state + 0x6d2b79f5) & 0xffffffff
    local t = mul(state ~ (state >> 15), 1 | state)
    t = ((t + mul(t ~ (t >> 7), 61 | t)) & 0xffffffff) ~ t
    return ((t ~ (t >> 14)) & 0xffffffff) / 4294967296
  end
end

--- Opens an empty chat with a sky: `word` (rows of `#`, as [`Term.word`] reads them) in stars, centred, among
--- others from `seed`, `columns` cells across; the word drifts apart after a moment, or at the first key, and the
--- sky goes. Nothing where the word is wider than the terminal.
function Term.sky(c: Term.Chat, word: {string}, seed: integer)
  local columns, _ = c.io.size()
  local wide = 0
  for _, row in ipairs(word) do
    wide = math.max(wide, #row)
  end
  local cells = (wide + 1) // 2
  if #word == 0 or cells + 4 > columns or #word > (SKY_ROWS - 2) * 4 then return end
  local r = seeded(seed)
  -- The word in dots, centred: two dots a cell across, four a row down, below the first row.
  local left = ((columns - cells) // 2) * 2
  local top = 4 + ((SKY_ROWS - 2) * 4 - #word) // 2
  local dots: mut {{integer}} = {}
  local pushes: mut {integer} = {}
  for y, row in ipairs(word) do
    for x = 1, #row do
      if row:sub(x, x) == "#" then
        dots[#dots + 1] = { left + x - 1, top + y - 1 }
        -- Each dot drifts out to its side of the word, some far, some near.
        local side = if x <= wide // 2 then -1 else 1 end
        pushes[#pushes + 1] = side * math.floor(8 + r() * columns)
      end
    end
  end
  local stars: mut {Term.Star} = {}
  local glyphs <const> = { "·", "·", "·", "∙", "✦" }
  for _ = 1, columns * SKY_STARS_PER_TEN // 10 do
    local y = math.floor(r() * SKY_ROWS)
    local x = math.floor(r() * columns)
    stars[#stars + 1] = { x = x, y = y, ch = glyphs[1 + math.floor(r() * #glyphs)]!, group = math.floor(r() * 6) }
  end
  local now = c.io.now()
  c.sky = { started = now, drift_at = now + Clock.ms(SKY_HOLD_MS), dots = dots, pushes = pushes, stars = stars,
    columns = columns }
end

-- How long a shooting star takes to cross, in ms, and its tail.
local COMET_MS <const> = 900
local COMET_TAIL <const> = { "✦", "∙", "·", "·", " ", "·" }

--- A shooting star across the live area, as the herdr mod sends one at each tenth of the context's target.
function Term.comet(c: Term.Chat)
  c.comet = c.io.now()
end

local function comet_line(c: Term.Chat, started: integer): string
  local columns, _ = c.io.size()
  local p = math.min(1, (c.io.now() - started) / Clock.ms(COMET_MS))
  -- It falls from the right to the left, eased in.
  local head = math.floor((columns - 1) * (1 - p * p))
  local out: mut {string} = {}
  for x = 0, columns - 1 do
    local back = x - head
    out[#out + 1] = if back >= 0 and back < #COMET_TAIL then COMET_TAIL[back + 1]! else " " end
  end
  return sgr(c.io.color, DIM, (table.concat(out):gsub("%s+$", "")), NORMAL)
end

--- How long the chat may wait for a key before the sky or a shooting star must be drawn again: `most` without one.
function Term.wait_ns(c: Term.Chat, most: integer): integer
  if c.sky ~= nil or c.comet ~= nil then return Clock.ms(50) end
  return most
end

--- Draws the sky's next frame, and lets it go once it has drifted away; the same for a shooting star.
function Term.animate(c: Term.Chat)
  local sky, comet = c.sky, c.comet
  if sky == nil and comet == nil then return end
  local now = c.io.now()
  if sky ~= nil and now >= sky.drift_at + Clock.ms(SKY_DRIFT_MS) then c.sky = nil end
  if comet ~= nil and now >= comet + Clock.ms(COMET_MS) then c.comet = nil end
  Term.draw(c)
end

-- The bit of each dot of a Braille cell, by its place: across (1, 2), then down (1 to 4).
local BRAILLE <const>: {{integer}} = { { 0x1, 0x2, 0x4, 0x40 }, { 0x8, 0x10, 0x20, 0x80 } }

local function sky_lines(c: Term.Chat, sky: Term.Sky): {string}
  local now = c.io.now()
  local columns = sky.columns
  -- How far the drift has gone, eased: 0 before it starts, 1 at its end.
  local p = math.max(0, math.min(1, (now - sky.drift_at) / Clock.ms(SKY_DRIFT_MS)))
  p = 1 - (1 - p) * (1 - p) * (1 - p)
  local cells: mut {integer: integer} = {}
  for i, d in ipairs(sky.dots) do
    local x = d[1]! + math.floor(sky.pushes[i]! * 2 * p)
    local y = d[2]!
    if x >= 0 and x < columns * 2 then
      local key = (y // 4) * 100000 + x // 2
      cells[key] = (cells[key] or 0) | BRAILLE[x % 2 + 1]![y % 4 + 1]!
    end
  end
  local starred: mut {integer: Term.Star} = {}
  for _, st in ipairs(sky.stars) do
    starred[st.y * 100000 + st.x] = st
  end
  local t = (now - sky.started) // Clock.ms(1)
  -- The word fades in, then out as it drifts; stars twinkle by group, each on its own period.
  local word_sgr = if t < 300 or p > 0.6 then DIM else "" end
  local lines: mut {string} = {}
  for row = 0, SKY_ROWS - 1 do
    local out: mut {string} = {}
    for x = 0, columns - 1 do
      local bits = cells[row * 100000 + x]
      local st = starred[row * 100000 + x]
      if bits ~= nil then
        out[#out + 1] = sgr(c.io.color and word_sgr ~= "", word_sgr, utf8.char(0x2800 + bits), NORMAL)
      elseif st ~= nil and p < 1 then
        local period = 2300 + 900 * st.group
        local phase = (t + st.group * 700) % period
        local bright = if phase < period // 6 then BOLD elseif phase < period // 2 then "" else DIM end
        out[#out + 1] = sgr(c.io.color and bright ~= "", bright, st.ch, NORMAL)
      else
        out[#out + 1] = " "
      end
    end
    lines[#lines + 1] = (table.concat(out):gsub("%s+$", ""))
  end
  return lines
end

--- Takes the live area off the screen: the cursor at its top, nothing below.
local function clear(c: Term.Chat)
  if c.up > 0 then c.io.write("\27[" .. tostring(c.up) .. "A") end
  c.io.write("\r\27[J")
  c.up = 0
end

--- The live area's lines, and the cursor's: its line and the cells before it there.
local function area(c: Term.Chat): {string}, integer, integer
  local lines: mut {string} = {}
  local sky = c.sky
  if sky ~= nil then
    for _, l in ipairs(sky_lines(c, sky)) do
      lines[#lines + 1] = l
    end
  end
  local comet = c.comet
  if comet ~= nil then lines[#lines + 1] = comet_line(c, comet) end
  if c.live ~= "" then
    local styled, _ = Term.style(c.live, c.fence, c.io.color)
    lines[#lines + 1] = styled
  end
  for _, l in ipairs(c.above or {}) do
    lines[#lines + 1] = l
  end
  local doing = c.doing
  if doing ~= nil then
    local seconds = (c.io.now() - c.since) // Clock.seconds(1)
    lines[#lines + 1] = sgr(c.io.color, DIM, doing .. " " .. Entries.took(seconds) .. " · Esc to stop", NORMAL)
  end
  local rows, line, col = LineEdit.rows(c.line, c.prompt)
  local first = #lines
  for _, r in ipairs(rows) do
    lines[#lines + 1] = r
  end
  return lines, first + line, col
end

--- Draws the live area again, where it was.
function Term.draw(c: Term.Chat)
  local lines, cursor_line, cursor_col = area(c)
  local columns, height = c.io.size()
  if columns <= 0 then columns = 80 end
  if height <= 0 then height = 24 end
  local heights: mut {integer} = {}
  local total = 0
  for i, l in ipairs(lines) do
    local w = LineEdit.width(l)
    local h = math.max(1, (w + columns - 1) // columns)
    heights[i] = h
    total = total + h
  end
  -- An area taller than the screen could not be gone back up to: its first lines are left out.
  local skip = 0
  while total > height - 1 and skip < cursor_line - 1 do
    skip = skip + 1
    total = total - heights[skip]!
  end
  clear(c)
  local out: mut {string} = {}
  local row, target_row = 0, 0
  for i = skip + 1, #lines do
    if i == cursor_line then target_row = row + cursor_col // columns end
    out[#out + 1] = lines[i]!
    if i < #lines then out[#out + 1] = "\r\n" end
    row = row + heights[i]!
  end
  local end_row = row - 1
  local target_col = cursor_col % columns
  if target_row > end_row then
    out[#out + 1] = "\r\n"
    end_row = end_row + 1
  end
  if end_row > target_row then out[#out + 1] = "\27[" .. tostring(end_row - target_row) .. "A" end
  out[#out + 1] = "\r"
  if target_col > 0 then out[#out + 1] = "\27[" .. tostring(target_col) .. "C" end
  c.io.write(table.concat(out))
  c.up = target_row
  c.drawn_second = (c.io.now() - c.since) // Clock.seconds(1)
end

--- Prints `lines` above the live area, which is drawn again below them.
function Term.print(c: Term.Chat, lines: {string})
  if #lines == 0 then return end
  clear(c)
  local out: mut {string} = {}
  for _, l in ipairs(lines) do
    out[#out + 1] = l
    out[#out + 1] = "\27[0m\r\n"
  end
  c.io.write(table.concat(out))
  Term.draw(c)
end

--- Prints `text`, a note for the person (a complaint, a state), dim.
function Term.note(c: Term.Chat, text: string)
  local lines: mut {string} = {}
  for l in (plain((text:gsub("\t", "    "))) .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = sgr(c.io.color, DIM, l, NORMAL)
  end
  if lines[#lines] == sgr(c.io.color, DIM, "", NORMAL) and #lines > 1 then table.remove(lines) end
  Term.print(c, lines)
end

--- Prints the Markdown `text` styled, line by line.
local function markdown(c: Term.Chat, text: string)
  local lines: mut {string} = {}
  local fence = false
  for l in (text .. "\n"):gmatch("(.-)\n") do
    local styled: string
    styled, fence = Term.style(l, fence, c.io.color)
    lines[#lines + 1] = styled
  end
  if #lines > 1 and lines[#lines] == "" then table.remove(lines) end
  Term.print(c, lines)
end

--- The turn is doing `what` from now (nil: it ended).
function Term.doing(c: Term.Chat, what?: string)
  if what ~= nil and c.doing == nil then c.since = c.io.now() end
  c.doing = what
  Term.draw(c)
end

--- Draws the turn's clock again where its second changed.
function Term.tick(c: Term.Chat)
  if c.doing == nil then return end
  if (c.io.now() - c.since) // Clock.seconds(1) ~= c.drawn_second then Term.draw(c) end
end

--- The line after a turn: `words` dim, or the turn's error as the mod says it.
function Term.ended(c: Term.Chat, words: string, trouble?: string, stopped?: boolean)
  c.doing = nil
  if c.live ~= "" then
    local styled, _ = Term.style(c.live, c.fence, c.io.color)
    c.live = ""
    Term.print(c, { styled })
  end
  c.fence, c.pieces = false, 0
  local lines: mut {string} = {}
  if trouble ~= nil and trouble ~= "" then
    local said, _ = Entries.error_sentence(trouble)
    lines[#lines + 1] = sgr(c.io.color, RED, "✗ ", PLAIN) .. plain(said)
  elseif stopped == true then
    lines[#lines + 1] = sgr(c.io.color, DIM, "Stopped.", NORMAL)
  end
  lines[#lines + 1] = sgr(c.io.color, DIM, words, NORMAL)
  lines[#lines + 1] = ""
  Term.print(c, lines)
end

--- `text` on one line of at most `most` characters, "…" ending it where it is cut.
---
---     assert(Term.fit("read the whole file", 10) == "read the …" and Term.fit("short", 10) == "short")
function Term.fit(text: string, most: integer): string
  local line = text:match("^[^\n]*") or ""
  local n = utf8.len(line) or #line
  if n <= most and line == text then return text end
  local cut = utf8.offset(line, math.max(1, most)) or (#line + 1)
  return line:sub(1, cut - 1) .. "…"
end

--- A run's line once its result came: ▸ and what it did and how long it took, or ✗ and why it failed, and below it
--- the files it changed.
local function ran(c: Term.Chat, r: Term.Run, changes?: {Tools.Change}): {string}
  local took = Entries.took((c.io.now() - r.started) // Clock.seconds(1))
  local lines: mut {string} = {}
  -- One line of the terminal, which a phone makes narrow (about 46 cells): the words are cut, never wrapped.
  local columns, _ = c.io.size()
  local width = (if columns > 0 then columns else 80 end) - 3
  if r.is_error == true then
    local why = plain(Entries.failure(r.output or "") or "failed")
    local summary = Term.fit(plain(r.summary), math.max(12, width - 3 - (utf8.len(why) or #why)))
    lines[1] = sgr(c.io.color, RED, "✗ ", PLAIN) .. sgr(c.io.color, DIM, summary .. " · ", NORMAL) .. why
  else
    local summary = Term.fit(plain(r.summary), math.max(12, width - 3 - #took))
    lines[1] = sgr(c.io.color, DIM, "▸ " .. summary .. " · " .. took, NORMAL)
  end
  for _, ch in ipairs(changes or {}) do
    local more = ch.more
    local said = if more ~= nil then String.counted(more, "more change") elseif ch.edits ~= nil then "edit " .. ch.path
      else "write " .. ch.path .. " (" .. String.counted(ch.lines or 0, "line") .. ")" end
    lines[#lines + 1] = sgr(c.io.color, DIM, "  " .. plain(said), NORMAL)
  end
  return lines
end

--- What hears the agent's events: words as they stream in, a line a run, nothing of the rest.
function Term.on(c: Term.Chat): function(event: Agent.Event)
  return function(e: Agent.Event)
    if e.kind == "delta" then
      c.pieces = c.pieces + 1
      c.live = c.live .. e.text
      local done: mut {string} = {}
      while true do
        local nl = c.live:find("\n", 1, true)
        if nl == nil then break end
        local styled: string
        styled, c.fence = Term.style(c.live:sub(1, nl - 1), c.fence, c.io.color)
        done[#done + 1] = styled
        c.live = c.live:sub(nl + 1)
      end
      if #done > 0 then Term.print(c, done) else Term.draw(c) end
    elseif e.kind == "text" then
      if c.pieces > 0 then
        if c.live ~= "" then
          local styled, _ = Term.style(c.live, c.fence, c.io.color)
          c.live = ""
          Term.print(c, { styled })
        end
      else
        markdown(c, e.text)
      end
      c.pieces, c.fence = 0, false
    elseif e.kind == "tool" then
      local input = e.input
      local summary = Kinds.COSMIC.call(e.name, input).summary
      c.last = { name = e.name, input = input, summary = summary, started = c.io.now() }
      Term.doing(c, "running " .. plain(Entries.cut(summary, 60)))
    elseif e.kind == "result" then
      local r = c.last
      if r ~= nil and r.name == e.name and r.output == nil then
        r.output = e.result.raw or e.result.text
        r.is_error = e.result.is_error
        c.doing = "working"
        -- A run with a reply and no code ran nothing: its reply shows as the turn's words.
        if Kinds.COSMIC.call(r.name, r.input).quiet ~= true then
          Term.print(c, ran(c, r, e.result.changes))
        else
          Term.draw(c)
        end
      end
    elseif e.kind == "blocked" then
      Term.print(c, { sgr(c.io.color, RED, "✗ ", PLAIN) .. sgr(c.io.color, DIM, "blocked " .. plain(e.name) .. ": " ..
          plain(e.reason), NORMAL) })
    end
  end
end

--- Prints the last run whole: its code and what it printed.
function Term.more(c: Term.Chat)
  local r = c.last
  if r == nil then
    Term.note(c, "No run yet.")
    return
  end
  local call = Kinds.COSMIC.call(r.name, r.input)
  markdown(c, "```" .. call.lang .. "\n" .. call.code:gsub("\n+$", "") .. "\n```")
  local output = r.output
  if output ~= nil and output ~= "" then
    markdown(c, "```output\n" .. output:gsub("\n+$", "") .. "\n```")
  end
end

--- Prints the functions and the keys.
function Term.help(c: Term.Chat)
  local lines: mut {string} = {}
  local wide = 0
  for _, f in ipairs(c.functions) do
    wide = math.max(wide, #f.call)
  end
  for _, f in ipairs(c.functions) do
    lines[#lines + 1] = sgr(c.io.color, BOLD, f.call, NORMAL) .. string.rep(" ", wide - #f.call + 2) ..
      sgr(c.io.color, DIM, f.about, NORMAL)
  end
  lines[#lines + 1] = sgr(c.io.color, DIM, "Enter sends · Alt-Enter or \\ Enter: new line · ↑↓ history · Tab completes, again goes through them" ..
      " · Esc clears, then stops the turn · Ctrl-D ends", NORMAL)
  Term.print(c, lines)
end

--- Completes the function the line begins: one that fits takes its place, several print.
local function complete(c: Term.Chat)
  local text = c.line.text
  local cycle = c.cycle
  if cycle ~= nil and cycle.shown == text then
    cycle.at = cycle.at % #cycle.fits + 1
    cycle.shown = cycle.fits[cycle.at]!.call
    LineEdit.set(c.line, cycle.shown)
    Term.draw(c)
    return
  end
  c.cycle = nil
  if text:match("^/%S*$") == nil then return end
  local fits: mut {Term.Function} = {}
  for _, f in ipairs(c.functions) do
    if f.call:sub(1, #text) == text then fits[#fits + 1] = f end
  end
  if #fits == 0 then return end
  if #fits == 1 then
    LineEdit.set(c.line, fits[1]!.call .. " ")
    Term.draw(c)
    return
  end
  -- What they all begin with, where it is longer than what is typed; else the list.
  local common = fits[1]!.call
  for _, f in ipairs(fits) do
    while f.call:sub(1, #common) ~= common do common = common:sub(1, -2) end
  end
  if #common > #text then
    LineEdit.set(c.line, common)
    Term.draw(c)
    return
  end
  local lines: mut {string} = {}
  for _, f in ipairs(fits) do
    lines[#lines + 1] = sgr(c.io.color, DIM, f.call .. "  " .. f.about, NORMAL)
  end
  Term.print(c, lines)
  c.cycle = { fits = fits, at = 0, shown = text }
end

--- Reads what is typed, waiting at most `ns` for it, edits the line by it and draws it: the lines sent (each printed
--- above as it was typed), "\27" for Esc on an empty line, and nil at the input's end (Ctrl-D on an empty line).
--- Esc on a line with words empties it. /more and /help are done here.
function Term.read(c: Term.Chat, ns: integer): {string}?
  local got = c.io.read(ns)
  if got == nil then return nil end
  local sky = c.sky
  if sky ~= nil and got ~= "" then sky.drift_at = math.min(sky.drift_at, c.io.now()) end
  local quiet = got == ""
  -- An Esc at the end may begin a key whose next bytes are still coming: one short wait says.
  if not quiet and got:sub(-1) == "\27" then
    local more = c.io.read(Clock.ms(30))
    if more ~= nil then got = got .. more end
    quiet = more == nil or more == ""
  end
  if got == "" and c.held == "" then return {} end
  local out: mut {string} = {}
  local ended = false
  local bytes = c.held .. got
  c.held = ""
  while bytes ~= "" do
    local rest, inputs = LineEdit.feed(c.line, bytes, quiet)
    local last = inputs[#inputs]
    -- Tab stops the feed (its completion goes first): the bytes after it are fed next.
    if last ~= nil and last.kind == "tab" then bytes = rest else bytes, c.held = "", rest end
    for _, i in ipairs(inputs) do
      if i.kind == "send" then
        local text = i.text or ""
        local echo = c.echo
        local echoed = if echo ~= nil then echo(text) else text end
        local shown, _, _ = LineEdit.rows({ text = echoed, at = 0, history = {}, back = 0, draft = "", cut = "" }, c.prompt)
        Term.print(c, shown)
        local word = text:match("^%s*(.-)%s*$")
        local more = c.more
        if word == "/more" and more ~= nil then
          more()
        elseif word == "/more" then
          Term.more(c)
        elseif word == "/help" then
          Term.help(c)
        else
          out[#out + 1] = text
        end
      elseif i.kind == "esc" then
        if c.line.text ~= "" then LineEdit.set(c.line, "") else out[#out + 1] = "\27" end
      elseif i.kind == "eof" then
        ended = true
      elseif i.kind == "tab" then
        complete(c)
      end
    end
  end
  Term.draw(c)
  if ended and #out == 0 then return nil end
  return out
end

--- Ends the chat's drawing: the live area off the screen.
function Term.close(c: Term.Chat)
  c.line.text, c.line.at, c.live, c.doing, c.sky, c.comet = "", 0, "", nil, nil, nil
  clear(c)
end

--- Whether the chat draws this way: standard input and output a terminal, TERM not dumb, and
--- COSMIC_AGENT_PLAIN not set.
function Term.wanted(env: function(name: string): string?): boolean
  if not Proc.is_tty(Fs.stdin) or not Proc.is_tty(Fs.stdout) then return false end
  if env("TERM") == "dumb" then return false end
  local plain_asked = env("COSMIC_AGENT_PLAIN")
  return plain_asked == nil or plain_asked == ""
end

--- The terminal on standard input and output.
function Term.standard(env: function(name: string): string?): Term.Io
  local no_color = env("NO_COLOR")
  return {
    write = function(text: string) local _, _ = Fs.put(Fs.stdout, text) end,
    read = function(ns: integer): string?
      local ready, _ = Poll.readable(Fs.stdin, math.max(0, ns))
      if not ready then return "" end
      local chunk, _ = Fs.take(Fs.stdin, 4096)
      if chunk == nil or chunk == "" then return nil end
      return chunk
    end,
    size = function(): integer, integer
      local size, _ = sys.winsize(Fs.stdout)
      if size == nil then return 80, 24 end
      return size.columns, size.rows
    end,
    now = Clock.monotonic_ns,
    color = no_color == nil or no_color == "",
  }
end

--- Turns off the terminal's line discipline on `fd` ([`Child.uncooked`]), so keys come at once and the chat draws
--- them; Ctrl-C is still a signal. The state to give [`Term.restore`], or nil where it could not. A terminal whose
--- discipline is off already (a held session's, which may not set it: the process outside started its pty so) is
--- taken as it is.
function Term.keys_at_once(fd: integer): string?
  local saved, _ = sys.tcgetattr(fd)
  if saved == nil then return nil end
  local changed = Child.uncooked(saved)
  if changed == nil then return nil end
  if changed == saved then return saved end
  local ok, _ = sys.tcsetattr(fd, changed)
  if not ok then return nil end
  return saved
end

--- Gives `fd` back the state [`Term.keys_at_once`] saved.
function Term.restore(fd: integer, saved: string)
  local _, _ = sys.tcsetattr(fd, saved)
end

return Term
