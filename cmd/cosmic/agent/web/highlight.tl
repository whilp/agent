--- Syntax highlighting for the page of `cosmic agent serve`, made on the server as HTML: text is
--- escaped, and each token of note is a `<span>` of a class the page colors (`k` a keyword, `s` a
--- string, `n` a number or constant, `c` a comment, `f` a called name, `t` a capitalized name such
--- as a module, `p` a JSON key; `add`, `del` and `hunk` for the lines of a diff).
---
--- Teal and Lua are read by the checker's own lexer ([`lang.lexer`]), so the colors follow the
--- language exactly; a diff by its line marks; JSON and shell by a few patterns. Any other text is
--- only escaped.
---
--- Its functions return [`cosmic.html`] `SafeHtml`: the markup is made here, every piece of text escaped as it is cut
--- into tokens, so this module is where it is trusted ([`Html.trust`]), once at each function's end.

local Html = require("cosmic.html")
local Lexer = require("lang.lexer")

local record Highlight
  code: function(lang: string, text: string): Html.SafeHtml
  markdown: function(html: Html.SafeHtml): Html.SafeHtml
  diff_line: function(line: string, lang?: string): Html.SafeHtml
  diff_rows: function(lines: {string}, lang?: string): Html.SafeHtml
  lang_of: function(path: string): string?
end

local function esc(text: string): string
  return Html.raw(Html.escape(text))
end

local function span(class: string, text: string): string
  return '<span class="' .. class .. '">' .. esc(text) .. "</span>"
end

local function teal(text: string): string
  local tokens = Lexer.lex(text, "code").tokens
  local out: mut {string} = {}
  local at = 1
  local function upto(stop: integer)
    if stop > at then
      local piece = esc(text:sub(at, stop - 1))
      out[#out + 1] = piece
      at = stop
    end
  end
  local function mark(class: string, from: integer, length: integer)
    upto(from)
    local piece = span(class, text:sub(from, from + length - 1))
    out[#out + 1] = piece
    at = from + length
  end
  local count = Lexer.count(tokens)
  for i = 1, count do
    for _, c in ipairs(tokens.comments[i] or {}) do
      mark("c", c.offset, c.length)
    end
    local kind = Lexer.kind(tokens, i)
    if kind == "$EOF$" then break end
    local from, length = Lexer.offset(tokens, i), Lexer.length(tokens, i)
    local word = Lexer.text(tokens, i)
    local class = ""
    if kind == "keyword" then
      class = if word == "true" or word == "false" or word == "nil" then "n" else "k" end
    elseif kind == "string" then
      class = "s"
    elseif kind == "integer" or kind == "number" then
      class = "n"
    elseif kind == "identifier" then
      local after = if i < count then Lexer.kind(tokens, i + 1) else "$EOF$" end
      if after == "(" or after == "string" or after == "{" then
        class = "f"
      elseif word:match("^%u") ~= nil then
        class = "t"
      end
    end
    if class ~= "" then mark(class, from, length) else upto(from + length) end
  end
  upto(#text + 1)
  return table.concat(out)
end

local LANG_OF_LINE: mut {string: function(string): string} = { teal = teal }

--- A line of a diff, `+`, `-`, ` ` or `@@`, as one row: `<span class="row add|del|hunk">`, its mark in a
--- `<span class="mk">` gutter, then its text and a newline (so the rows copy as the lines). Given a language, the text
--- after the mark is colored as that language, line by line (so a string or comment that spans lines is colored only
--- on its first). A line with no mark (a header such as `diff --git`) is a row with no gutter.
local function diff_line(line: string, lang?: string): string
  local first = line:sub(1, 1)
  if line:sub(1, 2) == "@@" then return '<span class="row hunk">' .. esc(line) .. "\n</span>" end
  local class = if first == "+" then "row add" elseif first == "-" then "row del" else "row" end
  if first ~= "+" and first ~= "-" and first ~= " " then
    return '<span class="row">' .. esc(line) .. "\n</span>"
  end
  local by = if lang ~= nil then LANG_OF_LINE[lang] else nil end
  local text = line:sub(2)
  return '<span class="' .. class .. '"><span class="mk">' .. esc(first) .. "</span>" ..
    (if by ~= nil then by(text) else esc(text) end) .. "\n</span>"
end

--- Rows of a diff (see [`Highlight.diff_line`]) in one block as wide as its widest row, so every row's color
--- spans the whole block and a long line scrolls rather than wraps.
local function diff_rows(lines: {string}, lang?: string): string
  local out: mut {string} = {}
  for _, line in ipairs(lines) do
    out[#out + 1] = diff_line(line, lang)
  end
  return '<span class="rows">' .. table.concat(out) .. "</span>"
end

function Highlight.diff_line(line: string, lang?: string): Html.SafeHtml
  return Html.trust(diff_line(line, lang))
end

function Highlight.diff_rows(lines: {string}, lang?: string): Html.SafeHtml
  return Html.trust(diff_rows(lines, lang))
end

local function diff(text: string): string
  local lines: mut {string} = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  if lines[#lines] == "" then lines[#lines] = nil end
  return diff_rows(lines)
end

--- JSON: keys, strings, numbers and the three words, by patterns, with all else escaped.
local function json(text: string): string
  local out: mut {string} = {}
  local at = 1
  local n = #text
  while at <= n do
    local c = text:sub(at, at)
    if c == '"' then
      local stop = at + 1
      while stop <= n do
        local d = text:sub(stop, stop)
        if d == "\\" then
          stop = stop + 2
        elseif d == '"' then
          break
        else
          stop = stop + 1
        end
      end
      local str = text:sub(at, stop)
      local key = text:find("^%s*:", stop + 1) ~= nil
      out[#out + 1] = span(if key then "p" else "s" end, str)
      at = stop + 1
    else
      local num = text:match("^%-?%d[%d%.eE+%-]*", at)
      local word = text:match("^%a+", at)
      if num ~= nil then
        out[#out + 1] = span("n", num)
        at = at + #num
      elseif word ~= nil then
        out[#out + 1] = if word == "true" or word == "false" or word == "null" then span("n", word) else esc(word) end
        at = at + #word
      else
        local plain = text:match('^[^"%-%d%a]+', at) or c
        out[#out + 1] = esc(plain)
        at = at + #plain
      end
    end
  end
  return table.concat(out)
end

--- Shell: a `#` comment, a quoted string, a `$ ` prompt; the rest escaped.
local function shell(text: string): string
  local out: mut {string} = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local shown: mut {string} = {}
    local rest = line
    local prompt = rest:match("^%$ ")
    if prompt ~= nil then
      shown[#shown + 1] = span("c", prompt)
      rest = rest:sub(3)
    end
    while rest ~= "" do
      local before, quoted, after = rest:match("^(.-)(%b'')(.*)$")
      local hash = rest:find("%f[#]#")
      if hash ~= nil and (before == nil or hash <= #before) and (hash == 1 or rest:sub(hash - 1, hash - 1):match("%s") ~= nil) then
        shown[#shown + 1] = esc(rest:sub(1, hash - 1)) .. span("c", rest:sub(hash))
        rest = ""
      elseif before ~= nil and quoted ~= nil and after ~= nil then
        shown[#shown + 1] = esc(before) .. span("s", quoted)
        rest = after
      else
        local b2, q2, a2 = rest:match('^(.-)(%b"")(.*)$')
        if b2 ~= nil and q2 ~= nil and a2 ~= nil then
          shown[#shown + 1] = esc(b2) .. span("s", q2)
          rest = a2
        else
          shown[#shown + 1] = esc(rest)
          rest = ""
        end
      end
    end
    out[#out + 1] = table.concat(shown)
  end
  if out[#out] == "" then out[#out] = nil end
  return table.concat(out, "\n")
end

--- Markdown's inline marks in a line: `code`, strong, emphasis and links; the rest escaped.
local record Mark
  pat: string
  class: string
end

local INLINE <const>: {Mark} = {
  { pat = "`[^`]+`", class = "s" }, { pat = "%*%*[^*]+%*%*", class = "b" }, { pat = "__[^_]+__", class = "b" },
  { pat = "%f[%w*]%*[^*%s][^*]-%*", class = "i" }, { pat = "%[[^%]]+%]%([^)%s]+%)", class = "a" },
  { pat = "<https?://[^>%s]+>", class = "u" },
}

local function md_inline(text: string): string
  local out: mut {string} = {}
  local at = 1
  while at <= #text do
    local best, best_stop, class = 0, 0, ""
    for _, one in ipairs(INLINE) do
      local from, stop = text:find(one.pat, at)
      if from ~= nil and stop ~= nil and (best == 0 or from < best) then
        best, best_stop, class = from, stop, one.class
      end
    end
    if best == 0 then break end
    out[#out + 1] = esc(text:sub(at, best - 1))
    local piece = text:sub(best, best_stop)
    if class == "a" then
      local label, url = piece:match("^(%b[])(%(.*%))$")
      out[#out + 1] = span("p", label or piece) .. (if url ~= nil then span("u", url) else "" end)
    else
      out[#out + 1] = span(class, piece)
    end
    at = best_stop + 1
  end
  out[#out + 1] = esc(text:sub(at))
  return table.concat(out)
end

--- One line of Markdown, alone: a heading, quote, rule, fence or list item, and the inline marks in it.
local function md_line(line: string): string
  if line:match("^%s*```") ~= nil or line:match("^%s*~~~") ~= nil then return span("c", line) end
  if line:match("^#+%s") ~= nil or line:match("^#+$") ~= nil then return span("h", line) end
  if line:match("^%s*>") ~= nil then return span("c", line) end
  if line:match("^%s*[-*_]%s*[-*_]%s*[-*_][-*_%s]*$") ~= nil then return span("c", line) end
  local marker, rest = line:match("^(%s*[-*+]%s+)(.*)$")
  if marker == nil then marker, rest = line:match("^(%s*%d+[.)]%s+)(.*)$") end
  if marker ~= nil and rest ~= nil then return span("k", marker) .. md_inline(rest) end
  return md_inline(line)
end

--- The languages a fenced block may name, filled once they are all defined (Markdown itself is not one).
local FENCED: mut {string: function(string): string} = {}

--- Markdown text: line by line, with each fenced block's lines colored as the block's language.
local function markdown(text: string): string
  local out: mut {string} = {}
  local fence: string? = nil
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local opens = line:match("^%s*```%s*([%w_%+%-]*)") or line:match("^%s*~~~%s*([%w_%+%-]*)")
    if fence == nil and opens ~= nil then
      fence = opens
      out[#out + 1] = span("c", line)
    elseif fence ~= nil and (line:match("^%s*```%s*$") ~= nil or line:match("^%s*~~~%s*$") ~= nil) then
      fence = nil
      out[#out + 1] = span("c", line)
    elseif fence ~= nil then
      local by = if fence ~= "" then FENCED[fence:lower()] else nil end
      out[#out + 1] = if by ~= nil then by(line) else esc(line) end
    else
      out[#out + 1] = md_line(line)
    end
  end
  if out[#out] == "" then out[#out] = nil end
  return table.concat(out, "\n")
end

local LANGS <const>: {string: function(string): string} = {
  teal = teal, tl = teal, lua = teal, luau = teal,
  diff = diff, patch = diff,
  json = json, jsonl = json,
  sh = shell, bash = shell, shell = shell, console = shell, zsh = shell,
  md = markdown, markdown = markdown,
}

for name, by in pairs(LANGS) do
  if by ~= markdown then FENCED[name] = by end
end

--- `text` in language `lang` as highlighted HTML; a language not known is only escaped.
local function code(lang: string, text: string): string
  local by = LANGS[lang:lower()]
  if by == nil then return esc(text) end
  return by(text)
end

function Highlight.code(lang: string, text: string): Html.SafeHtml
  return Html.trust(code(lang, text))
end

LANG_OF_LINE["json"] = json
LANG_OF_LINE["shell"] = shell
LANG_OF_LINE["markdown"] = md_line

local EXTENSIONS <const>: {string: string} = {
  tl = "teal", lua = "teal", luau = "teal", json = "json", jsonl = "json", sh = "shell", bash = "shell", zsh = "shell",
  md = "markdown", markdown = "markdown",
}

--- The language a file's name says, by its extension, as [`Highlight.diff_line`] takes it; nil where it is not known.
function Highlight.lang_of(path: string): string?
  local ext = path:match("%.([%w]+)$")
  if ext == nil then return nil end
  return EXTENSIONS[ext:lower()]
end

local ENTITIES <const>: {string: string} = { ["&lt;"] = "<", ["&gt;"] = ">", ["&quot;"] = '"', ["&#39;"] = "'", ["&#x27;"] = "'" }

local function unescape(html: string): string
  local text = html:gsub("&[#%w]+;", function(e: string): string return ENTITIES[e] or e end)
  return (text:gsub("&amp;", "&"))
end

--- The HTML of a message (as [`cosmic.markdown`] makes it) with each fenced block of a known
--- language highlighted. A block's text is taken back from its escaped form, so it is the same text.
function Highlight.markdown(html: Html.SafeHtml): Html.SafeHtml
  return Html.trust((Html.raw(html):gsub('<code class="language%-([%w_%+%-]+)">(.-)</code>', function(lang: string, inner: string): string
    if LANGS[lang:lower()] == nil then
      return '<code class="language-' .. lang .. '">' .. inner .. "</code>"
    end
    return '<code class="language-' .. lang .. ' hl">' .. code(lang, unescape(inner)) .. "</code>"
  end)))
end

return Highlight
