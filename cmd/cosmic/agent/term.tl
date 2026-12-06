--- `cosmic agent chat` at a terminal: what it prints and the line it reads, drawn without a screen of its own. What
--- is done (the person's prompts, the model's words, a line for each run, a line for each turn) scrolls up as text;
--- below it a live area is drawn again as it changes: the words of the line streaming in, what the turn is doing,
--- and the line being typed ([`cmd.cosmic.agent.line_edit`]). The words for runs and errors are those the herdr mod
--- shows ([`cmd.cosmic.agent.herdr_entries`]). Only text, SGR, CR, cursor moves and erase are written: the sandbox's
--- terminal filter passes them all, and the herdr reports (OSC) go their own way.
---
---     local styled, fence = Term.style("**bold** and `code`", false, true)
---     assert(styled == "\27[1mbold\27[22m and \27[36mcode\27[39m" and not fence)

local Agent = require("cosmic.agent")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Entries = require("cmd.cosmic.agent.herdr_entries")
local Fs = require("cosmic.fs")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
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
    functions: {Function}
  end

  --- The functions the terminal's line offers: the chat's own from the mod's list, and /later, /more and /help.
  mut FUNCTIONS: {Function}
end

do
  local own: mut {Term.Function} = {}
  for _, f in ipairs(HerdrView.FUNCTIONS) do
    if f.act == "stop" or f.act == "send" then
      own[#own + 1] = { call = f.call, about = f.about }
    end
  end
  own[#own + 1] = { call = "/later", about = "send the rest of the line once the turn ends" }
  own[#own + 1] = { call = "/more", about = "show the last run whole: its code and what it printed" }
  own[#own + 1] = { call = "/help", about = "list these functions and the keys" }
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

--- The words after a turn: the model (less its provider), effort, context of its target and how long it took.
---
---     assert(Term.after("anthropic/claude-sonnet-5-5", "high", 42000, 250000, 12) == "claude-sonnet-5-5 · high · 42k/250k context · 12s")
function Term.after(model?: string, effort?: string, context: integer, target: integer, seconds: integer): string
  local words: mut {string} = {}
  if model ~= nil and model ~= "" then words[#words + 1] = model:match("[^/]*$") or model end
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

--- Takes the live area off the screen: the cursor at its top, nothing below.
local function clear(c: Term.Chat)
  if c.up > 0 then c.io.write("\27[" .. tostring(c.up) .. "A") end
  c.io.write("\r\27[J")
  c.up = 0
end

--- The live area's lines, and the cursor's: its line and the cells before it there.
local function area(c: Term.Chat): {string}, integer, integer
  local lines: mut {string} = {}
  if c.live ~= "" then
    local styled, _ = Term.style(c.live, c.fence, c.io.color)
    lines[#lines + 1] = styled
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

--- A run's line once its result came: ▸ and what it did and how long it took, or ✗ and why it failed, and below it
--- the files it changed.
local function ran(c: Term.Chat, r: Term.Run, changes?: {Tools.Change}): {string}
  local took = Entries.took((c.io.now() - r.started) // Clock.seconds(1))
  local lines: mut {string} = {}
  if r.is_error == true then
    local why = Entries.failure(r.output or "") or "failed"
    lines[1] = sgr(c.io.color, RED, "✗ ", PLAIN) .. sgr(c.io.color, DIM, plain(r.summary) .. " · ", NORMAL) .. plain(why)
  else
    lines[1] = sgr(c.io.color, DIM, "▸ " .. plain(r.summary) .. " · " .. took, NORMAL)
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
      local summary, _, _ = Entries.tool(e.name, input)
      c.last = { name = e.name, input = input, summary = summary, started = c.io.now() }
      Term.doing(c, "running " .. plain(Entries.cut(summary, 60)))
    elseif e.kind == "result" then
      local r = c.last
      if r ~= nil and r.name == e.name and r.output == nil then
        r.output = e.result.raw or e.result.text
        r.is_error = e.result.is_error
        c.doing = "working"
        -- A run with a reply and no code ran nothing: its reply shows as the turn's words.
        local reply_only = e.name == "run" and r.input["code"] == nil and r.input["reply"] ~= nil
        if not reply_only then Term.print(c, ran(c, r, e.result.changes)) else Term.draw(c) end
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
  local _, lang, code = Entries.tool(r.name, r.input)
  markdown(c, "```" .. lang .. "\n" .. code:gsub("\n+$", "") .. "\n```")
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
  lines[#lines + 1] = sgr(c.io.color, DIM, "Enter sends · Alt-Enter or \\ Enter: new line · ↑↓ history · Tab completes" ..
      " · Esc clears, then stops the turn · Ctrl-D ends", NORMAL)
  Term.print(c, lines)
end

--- Completes the function the line begins: one that fits takes its place, several print.
local function complete(c: Term.Chat)
  local text = c.line.text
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
end

--- Reads what is typed, waiting at most `ns` for it, edits the line by it and draws it: the lines sent (each printed
--- above as it was typed), "\27" for Esc on an empty line, and nil at the input's end (Ctrl-D on an empty line).
--- Esc on a line with words empties it. /more and /help are done here.
function Term.read(c: Term.Chat, ns: integer): {string}?
  local got = c.io.read(ns)
  if got == nil then return nil end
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
        local shown, _, _ = LineEdit.rows({ text = text, at = 0, history = {}, back = 0, draft = "" }, c.prompt)
        Term.print(c, shown)
        local word = text:match("^%s*(.-)%s*$")
        if word == "/more" then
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
  c.line.text, c.line.at, c.live, c.doing = "", 0, "", nil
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
