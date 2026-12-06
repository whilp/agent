--- The line `cosmic agent chat` reads at a terminal: the keys a person types (and the bracketed pastes `hc send`
--- types) edit it, and Enter sends it. Pure: [`LineEdit.feed`] takes the bytes read and gives what they ask for;
--- [`LineEdit.rows`] gives the rows that draw it. [`cmd.cosmic.agent.term`] reads the terminal and draws.
---
---     local e = LineEdit.new({})
---     local _, got = LineEdit.feed(e, "hi\27[Dx\n", true)
---     assert(got[1].kind == "send" and got[1].text == "hxi")

local LineKeys = require("cmd.cosmic.agent.line_keys")
local String = require("cosmic.string")

local record LineEdit
  --- A line being typed.
  record Editor
    --- What is typed: newlines too, for a line of several.
    mut text: string
    --- The bytes of `text` before the cursor.
    mut at: integer
    --- The lines sent before, oldest first: Up and Down bring them back.
    history: mut {string}
    --- How far back in `history` the line is: 0 for the person's own.
    mut back: integer
    --- The person's own line, kept while they look back.
    mut draft: string
    --- The bytes of a bracketed paste not yet ended; nil outside one.
    mut paste?: string
    --- What was cut last (Ctrl-K, Ctrl-U, Ctrl-W, Alt-D): Ctrl-Y puts it back.
    mut cut: string
  end
  --- What a feed asks for besides the edits it made: send the line (`text`), Esc, the end of input (Ctrl-D on an
  --- empty line), or Tab.
  enum Kind "send" "esc" "eof" "tab" end
  record Input
    kind: Kind
    text?: string
  end
end

-- The mark a bracketed paste ends with.
local PASTE_END <const> = "\27[201~"

--- A new editor; Up brings back `history`'s lines, newest first.
function LineEdit.new(history: {string}): LineEdit.Editor
  local kept: mut {string} = {}
  for i, h in ipairs(history) do
    kept[i] = h
  end
  return { text = "", at = 0, history = kept, back = 0, draft = "", cut = "" }
end

--- Whether byte `b` continues a UTF-8 character.
local function continues(b: integer): boolean
  return b >= 0x80 and b < 0xC0
end

--- The place one character before byte place `at` of `text`.
local function before(text: string, at: integer): integer
  local i = at
  if i <= 0 then return 0 end
  i = i - 1
  while i > 0 and continues(text:byte(i + 1)!) do i = i - 1 end
  return i
end

--- The place one character after byte place `at` of `text`.
local function after(text: string, at: integer): integer
  if at >= #text then return #text end
  local i = at + 1
  while i < #text and continues(text:byte(i + 1)!) do i = i + 1 end
  return i
end

--- The place the word before `at` starts: spaces, then the word.
local function word_before(text: string, at: integer): integer
  local i = at
  while i > 0 and text:sub(i, i):match("%s") ~= nil do i = i - 1 end
  while i > 0 and text:sub(i, i):match("%s") == nil do i = i - 1 end
  return i
end

--- The place the word after `at` ends.
local function word_after(text: string, at: integer): integer
  local i = at
  while i < #text and text:sub(i + 1, i + 1):match("%s") ~= nil do i = i + 1 end
  while i < #text and text:sub(i + 1, i + 1):match("%s") == nil do i = i + 1 end
  return i
end

--- Where the line the cursor is on starts and ends (a line of several has newlines).
local function line_bounds(text: string, at: integer): integer, integer
  local start = at
  while start > 0 and text:sub(start, start) ~= "\n" do start = start - 1 end
  local stop = text:find("\n", at + 1, true)
  return start, if stop ~= nil then stop - 1 else #text end
end

local function insert(e: LineEdit.Editor, s: string)
  e.text = e.text:sub(1, e.at) .. s .. e.text:sub(e.at + 1)
  e.at = e.at + #s
end

local function remove(e: LineEdit.Editor, from: integer, to: integer)
  e.text = e.text:sub(1, from) .. e.text:sub(to + 1)
  e.at = from
end

--- Removes what is between `from` and `to`, and keeps it for yank (nothing cut keeps what was).
local function kill(e: LineEdit.Editor, from: integer, to: integer)
  if to > from then e.cut = e.text:sub(from + 1, to) end
  remove(e, from, to)
end

--- Sets the line to `text`, the cursor at its end.
function LineEdit.set(e: LineEdit.Editor, text: string)
  e.text, e.at = text, #text
end

--- Brings back the line `step` further back in history (negative: forward).
local function recall(e: LineEdit.Editor, step: integer)
  local to = e.back + step
  if to < 0 or to > #e.history then return end
  if e.back == 0 then e.draft = e.text end
  e.back = to
  LineEdit.set(e, if to == 0 then e.draft else e.history[#e.history - to + 1]! end)
end

--- The line as it is sent, and the editor emptied for the next; kept in history unless empty, the last again or a
--- /login line.
local function send(e: LineEdit.Editor): LineEdit.Input
  local text = e.text
  -- A /login line holds a key, which history must not keep.
  if text:match("^%s*$") == nil and e.history[#e.history] ~= text and text ~= "/login" and text:sub(1, 7) ~= "/login " then
    e.history[#e.history + 1] = text
  end
  e.text, e.at, e.back, e.draft = "", 0, 0, ""
  return { kind = "send", text = text }
end

--- A paste's text as it goes in: line ends made newlines, other control bytes but tab dropped.
local function pasted(text: string): string
  local clean = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[%z\1-\8\11-\31\127]", "")
  return clean
end

--- What the CSI `params` and `final` ask for.
local function csi(e: LineEdit.Editor, params: string, final: string)
  local alt = params:match(";[357]$") ~= nil
  if final == "D" then
    e.at = if alt then word_before(e.text, e.at) else before(e.text, e.at) end
  elseif final == "C" then
    e.at = if alt then word_after(e.text, e.at) else after(e.text, e.at) end
  elseif final == "A" or final == "B" then
    -- In a line of several, Up and Down move between its lines first; at its edge they go through history.
    local start, stop = line_bounds(e.text, e.at)
    if final == "A" and start > 0 then
      local col = e.at - start
      local prev_start, _ = line_bounds(e.text, start - 1)
      e.at = math.min(prev_start + col, start - 1)
    elseif final == "B" and stop < #e.text then
      local col = e.at - start
      local _, next_stop = line_bounds(e.text, stop + 1)
      e.at = math.min(stop + 1 + col, next_stop)
    else
      recall(e, if final == "A" then 1 else -1 end)
    end
  elseif final == "H" then
    local start, _ = line_bounds(e.text, e.at)
    e.at = start
  elseif final == "F" then
    local _, stop = line_bounds(e.text, e.at)
    e.at = stop
  elseif final == "~" then
    local n = params:match("^(%d+)")
    if n == "1" or n == "7" then
      csi(e, "", "H")
    elseif n == "4" or n == "8" then
      csi(e, "", "F")
    elseif n == "3" then
      remove(e, e.at, after(e.text, e.at))
    end
  end
end

--- Makes the edit a key names ([`LineKeys.KEYS`]); Ctrl-D on an empty line is the end of input, put in `out`.
local function apply(e: LineEdit.Editor, edit: LineKeys.Edit, out: mut {LineEdit.Input})
  local text, at = e.text, e.at
  if edit == "forward-char" then
    e.at = after(text, at)
  elseif edit == "backward-char" then
    e.at = before(text, at)
  elseif edit == "beginning-of-line" then
    csi(e, "", "H")
  elseif edit == "end-of-line" then
    csi(e, "", "F")
  elseif edit == "forward-word" then
    e.at = word_after(text, at)
  elseif edit == "backward-word" then
    e.at = word_before(text, at)
  elseif edit == "delete-char" then
    if text == "" then
      out[#out + 1] = { kind = "eof" }
    else
      remove(e, at, after(text, at))
    end
  elseif edit == "backward-delete-char" then
    remove(e, before(text, at), at)
  elseif edit == "kill-line" then
    local _, stop = line_bounds(text, at)
    kill(e, at, if stop == at and stop < #text then stop + 1 else stop end)
  elseif edit == "unix-line-discard" then
    local start, _ = line_bounds(text, at)
    kill(e, start, at)
  elseif edit == "unix-word-rubout" or edit == "backward-kill-word" then
    kill(e, word_before(text, at), at)
  elseif edit == "kill-word" then
    kill(e, at, word_after(text, at))
  elseif edit == "yank" then
    insert(e, e.cut)
  elseif edit == "transpose-chars" then
    -- At the end it swaps the last two, as readline does; else the one before the cursor and the one at it.
    local here = if at >= #text then before(text, at) else at end
    local from = before(text, here)
    local to = after(text, here)
    if here == 0 or from == here or to == here then return end
    e.text = text:sub(1, from) .. text:sub(here + 1, to) .. text:sub(from + 1, here) .. text:sub(to + 1)
    e.at = to
  elseif edit == "previous-history" then
    csi(e, "", "A")
  elseif edit == "next-history" then
    csi(e, "", "B")
  end
end

--- Edits `e` by the bytes `held` holds: what is left of them (a key or paste mark not yet whole), and what they ask
--- for besides edits, in order. A lone Esc at the end may begin a key whose bytes come in the next read: it is Esc
--- only when `quiet` says none came.
function LineEdit.feed(e: LineEdit.Editor, held: string, quiet: boolean): string, {LineEdit.Input}
  local out: mut {LineEdit.Input} = {}
  local s = held
  while s ~= "" do
    local paste = e.paste
    if paste ~= nil then
      local ends = s:find(PASTE_END, 1, true)
      if ends == nil then
        -- Keep what may be the start of the end mark for the next read.
        local keep = 0
        for n = math.min(#PASTE_END - 1, #s), 1, -1 do
          if s:sub(-n) == PASTE_END:sub(1, n) then
            keep = n
            break
          end
        end
        e.paste = paste .. s:sub(1, #s - keep)
        return s:sub(#s - keep + 1), out
      end
      e.paste = nil
      insert(e, pasted(paste .. s:sub(1, ends - 1)))
      s = s:sub(ends + #PASTE_END)
    else
      local b = s:byte(1)!
      if b == 27 then
        if #s == 1 then
          if not quiet then return s, out end
          out[#out + 1] = { kind = "esc" }
          s = ""
        else
          local c = s:sub(2, 2)
          if c == "[" or c == "O" then
            local params, final, rest = s:match("^\27[%[O]([%d;:?]*)([\64-\126])(.*)$")
            if final == nil then
              -- A sequence not yet whole, unless what follows cannot be one.
              if s:match("^\27[%[O][%d;:?]*$") ~= nil then return s, out end
              s = s:sub(3)
            elseif c == "[" and params == "200" and final == "~" then
              e.paste = ""
              s = rest!
            else
              csi(e, if c == "O" then "" else params! end, final)
              s = rest!
            end
          elseif c == "\n" or c == "\r" then
            -- Alt-Enter: a new line in the line.
            insert(e, "\n")
            s = s:sub(3)
          elseif LineKeys.KEYS["alt-" .. (if c == "\127" or c == "\8" then "backspace" else c end)] ~= nil then
            local edit = LineKeys.KEYS["alt-" .. (if c == "\127" or c == "\8" then "backspace" else c end)]!
            apply(e, edit, out)
            s = s:sub(3)
          else
            out[#out + 1] = { kind = "esc" }
            s = s:sub(2)
          end
        end
      else
        s = s:sub(2)
        if b == 10 or b == 13 then
          -- A backslash before Enter at the end makes a new line, as a shell's does.
          if e.at == #e.text and e.text:sub(-1) == "\\" then
            e.text = e.text:sub(1, -2) .. "\n"
            e.at = #e.text
          else
            local sent = send(e)
            out[#out + 1] = sent
          end
        elseif b == 127 then
          remove(e, before(e.text, e.at), e.at)
        elseif b < 27 and LineKeys.KEYS["ctrl-" .. string.char(96 + b)] ~= nil then
          -- A control byte is Ctrl and its letter (8 is Ctrl-H): the shared table says what it does.
          apply(e, LineKeys.KEYS["ctrl-" .. string.char(96 + b)]!, out)
        elseif b == 9 then
          -- Tab stops the feed: what it completes comes before the keys after it.
          out[#out + 1] = { kind = "tab" }
          return s, out
        elseif b >= 32 then
          -- A character and the bytes that continue it go in whole.
          local n = 1
          while n < #s + 1 and continues(s:byte(n) or 0) do n = n + 1 end
          insert(e, string.char(b) .. s:sub(1, n - 1))
          s = s:sub(n)
        end
      end
    end
  end
  return "", out
end

--- How many cells `text` takes on a terminal: SGR sequences none, a wide character (CJK, most emoji) two, a
--- combining mark none.
function LineEdit.width(text: string): integer
  local plain = text:gsub("\27%[[%d;:]*m", "")
  local n = 0
  for ch in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local c = utf8.codepoint(ch, 1, 1, true) or 0
    if c < 32 then
      n = n + 0
    elseif (c >= 0x300 and c <= 0x36F) or (c >= 0x200B and c <= 0x200F) or (c >= 0xFE00 and c <= 0xFE0F) then
      n = n + 0
    elseif (c >= 0x1100 and c <= 0x115F) or (c >= 0x2E80 and c <= 0xA4CF) or (c >= 0xAC00 and c <= 0xD7A3) or
        (c >= 0xF900 and c <= 0xFAFF) or (c >= 0xFE30 and c <= 0xFE4F) or (c >= 0xFF00 and c <= 0xFF60) or
        (c >= 0xFFE0 and c <= 0xFFE6) or (c >= 0x1F300 and c <= 0x1F64F) or (c >= 0x1F900 and c <= 0x1F9FF) or
        (c >= 0x20000 and c <= 0x3FFFD) then
      n = n + 2
    else
      n = n + 1
    end
  end
  return n
end

-- A line of more lines than this shows its first, a count, and its last few.
local MOST_SHOWN <const> = 8

--- The logical lines that draw `e` behind `prompt` (each next line behind as many spaces), tabs as four spaces, and
--- the cursor: the line it is on (from 1) and the cells before it there. A line of many lines (a long paste) shows
--- its first, how many are hidden and its last few; a cursor among the hidden ones shows on the count.
function LineEdit.rows(e: LineEdit.Editor, prompt: string): {string}, integer, integer
  local pad = string.rep(" ", LineEdit.width(prompt))
  local lines: mut {string} = {}
  local cursor_line, cursor_col = 1, 0
  local start = 0
  local n = 0
  for line in (e.text .. "\n"):gmatch("(.-)\n") do
    n = n + 1
    local shown = line:gsub("\t", "    ")
    local lead = if n == 1 then prompt else pad end
    lines[#lines + 1] = lead .. shown
    if e.at >= start and e.at <= start + #line then
      cursor_line = n
      cursor_col = LineEdit.width(lead .. e.text:sub(start + 1, e.at):gsub("\t", "    "))
    end
    start = start + #line + 1
  end
  if #lines <= MOST_SHOWN then return lines, cursor_line, cursor_col end
  local tail = MOST_SHOWN - 2
  local hidden = #lines - 1 - tail
  local folded: mut {string} = { lines[1]!, pad .. "\27[2m… " .. String.counted(hidden, "more line") .. "\27[22m" }
  for i = #lines - tail + 1, #lines do
    folded[#folded + 1] = lines[i]!
  end
  if cursor_line == 1 then return folded, 1, cursor_col end
  if cursor_line <= 1 + hidden then return folded, 2, #pad end
  return folded, cursor_line - hidden + 1, cursor_col
end

return LineEdit
