--- A shell command laid out to be read: Claude Code's Bash calls come as long one-line commands (chains of `&&`,
--- `;` lists, settings and many flags, heredocs, inline programs). [`ShellLayout.layout`] reads the command with a
--- small shell reader and writes it again with line breaks where it does not fit [`ShellLayout.WIDTH`] columns:
--- `;` lists one step a line, then `&&`/`||` chains (each later step indented 2 and led by its operator, each line
--- before ending in a backslash; at the line's end where a heredoc's body follows it), then pipes (the same, inside
--- the step), then settings, flags and plain words of one long command (backslash at the end, indented 4). Loops,
--- `if` and groups with more than one step open up, as shfmt writes them. Only spaces and line breaks change: a
--- check reads the layout again and compares its shell words with the command's, and where anything is unclear
--- (an open quote, a form the reader does not know, a check that fails) the command shows as written.
---
--- Heredoc bodies and long quoted programs (`python3 -c '...'`, `bash -c`, `jq`, `awk`) move to parts of their own,
--- named by what they are (a file's name, "python3 input", "commit message"), and `…` stands in their place. A
--- leading `cd DIR &&` moves to the command part's label ("in DIR").

local record ShellLayout
  --- One box the mod draws: its label, its language for the code view, and its text.
  record Part
    label: string
    lang: string
    text: string
  end
  record Layout
    --- The command first (label "command", or "in DIR" where a leading `cd DIR &&` was lifted), then each heredoc
    --- body and quoted program in the order they come.
    parts: {Part}
    --- The command part's first line: what a run line shows after the run's words.
    first: string
    --- The folder a leading `cd` went to; nil where there was none.
    dir?: string
    --- Whether the reader understood the command (else the one part is the command as written).
    read: boolean
  end
  --- The columns a layout fits into: the mod's 600 px code box at 14 px Plex Mono (8.4 px a column).
  WIDTH: integer
  --- `command` laid out for reading, to `width` columns (default [`ShellLayout.WIDTH`]).
  ---
  ---     local l = ShellLayout.layout("cd /src && make && make test")
  ---     assert(l.dir == "/src" and l.parts[1].label == "in /src" and l.parts[1].text == "make && make test")
  layout: function(command: string, width?: integer): Layout
  --- The shell words of `command` (each word, operator and redirection as written; `;` and line ends as one
  --- separator), or nil where the reader does not understand it. Two commands with the same words do the same.
  ---
  ---     local a, b = ShellLayout.words("a;b"), ShellLayout.words("a\nb")
  ---     assert(a ~= nil and b ~= nil and table.concat(a, " ") == table.concat(b, " "))
  words: function(command: string): {string}?
end

ShellLayout.WIDTH = 70

-- Reading ----------------------------------------------------------------------------------------------------------

-- A heredoc: its body lines as written (with the end line), and the body as the mod shows it (no end line, tabs
-- stripped for <<-).
local record Here
  body: string
  shown: string
end

-- A token: a word, an operator (&& || | |& ; ;; & ( )), "nl" (a line end; `blank` where it ends an empty line), a
-- redirection (its operator, fd included, and its target word), or a comment. A word may hold heredocs inside a
-- `$( )` (`inner`); `elided` is the word with each such body cut to `…`.
local record Tok
  kind: string
  text: string
  mut target: string
  mut here?: Here
  inner: {Here}
  elided: string
  mut blank: boolean
end

local function tok(kind: string, text: string): Tok
  return { kind = kind, text = text, target = "", inner = {}, elided = text, blank = false }
end

local record Reader
  s: string
  mut i: integer
  toks: mut {Tok}
  pending: mut {Tok}
  heres: mut {Here}
  -- Whether this reader reads the inside of `$( )`: a `)` at depth 0 ends it.
  sub: boolean
  mut failed: boolean
end

local function reader(s: string, i: integer, sub: boolean): Reader
  return { s = s, i = i, toks = {}, pending = {}, heres = {}, sub = sub, failed = false }
end

local METACHAR <const> = "[ \t\n;&|<>()]"
local OPS <const> = { "&&", "||", "|&", ";;", "|", ";", "&", "(", ")" }
local REDIRS <const> = { "&>>", "<<<", "<<-", "<<", "<>", "<&", ">>", ">&", ">|", "&>", "<", ">" }

local record Read end

-- From `i` just after an opening quote `q` (' or `), the position just after its close; nil when it stays open.
function Read.close(s: string, i: integer, q: string): integer?
  local j = i
  while j <= #s do
    local c = s:sub(j, j)
    if c == "\\" and q ~= "'" then
      j = j + 2
    elseif c == q then
      return j + 1
    else
      j = j + 1
    end
  end
  return nil
end

-- From `i` just after `$'`, the position just after its close (backslash escapes); nil when it stays open.
function Read.close_ansi(s: string, i: integer): integer?
  local j = i
  while j <= #s do
    local c = s:sub(j, j)
    if c == "\\" then
      j = j + 2
    elseif c == "'" then
      return j + 1
    else
      j = j + 1
    end
  end
  return nil
end

-- From `i` just inside an `open` bracket (depth 1), the position just after its `close`; nil when it stays open.
function Read.close_nested(s: string, i: integer, open: string, close: string): integer?
  local depth, j = 1, i
  while j <= #s do
    local c = s:sub(j, j)
    if c == "\\" then
      j = j + 2
    elseif c == "'" then
      local k = Read.close(s, j + 1, "'")
      if k == nil then return nil end
      j = k
    elseif c == open then
      depth, j = depth + 1, j + 1
    elseif c == close then
      depth, j = depth - 1, j + 1
      if depth == 0 then return j end
    else
      j = j + 1
    end
  end
  return nil
end

-- The inside of a `$( )` from `i`: the position just after its `)`, and the heredocs inside; nil when unclear.
function Read.sub(s: string, i: integer): integer?, {Here}
  local r = reader(s, i, true)
  Read.all(r)
  if r.i > #s or s:sub(r.i, r.i) ~= ")" or #r.pending > 0 then return nil, {} end
  return r.i + 1, r.heres
end

-- A word from `i`: the position just after it, the heredocs inside it, and the word with their bodies cut; nil
-- when unclear.
function Read.word(s: string, i: integer): integer?, {Here}, string
  local heres: mut {Here} = {}
  local parts: mut {string} = {}
  local j, mark = i, i
  local dq = false
  while j <= #s do
    local c = s:sub(j, j)
    local step: integer? = nil
    if not dq and c:match(METACHAR) ~= nil then
      -- `name=(…)` arrays are words; any other metachar ends the word.
      if c == "(" and j > i and s:sub(j - 1, j - 1) == "=" then
        step = Read.close_nested(s, j + 1, "(", ")")
      else
        break
      end
    elseif c == "\\" then
      step = j + 2
    elseif c == "'" and not dq then
      step = Read.close(s, j + 1, "'")
    elseif c == "`" then
      step = Read.close(s, j + 1, "`")
    elseif c == '"' then
      dq = not dq
      step = j + 1
    elseif c == "$" and s:sub(j + 1, j + 1) == "'" and not dq then
      step = Read.close_ansi(s, j + 2)
    elseif c == "$" and s:sub(j + 1, j + 2) == "((" then
      local k = Read.close_nested(s, j + 3, "(", ")")
      if k ~= nil and s:sub(k, k) == ")" then step = k + 1 end
    elseif c == "$" and s:sub(j + 1, j + 1) == "(" then
      local k, inner = Read.sub(s, j + 2)
      if k ~= nil and #inner > 0 then
        -- The `$( )` up to its first line end, then `…` for the heredoc bodies and the rest.
        local line = s:sub(j, k - 2):match("^([^\n]*)") or ""
        local before = s:sub(mark, j - 1)
        parts[#parts + 1] = before .. line .. " …)"
        mark = k
        for _, h in ipairs(inner) do
          heres[#heres + 1] = h
        end
      end
      step = k
    elseif c == "$" and s:sub(j + 1, j + 1) == "{" then
      step = Read.close_nested(s, j + 2, "{", "}")
    else
      step = j + 1
    end
    if step == nil then return nil, {}, "" end
    j = step
  end
  if dq then return nil, {}, "" end
  local last = s:sub(mark, j - 1)
  parts[#parts + 1] = last
  return j, heres, table.concat(parts)
end

-- At a line end: the bodies of the heredocs waiting for it.
function Read.bodies(r: Reader)
  for _, t in ipairs(r.pending) do
    local delim = t.target:gsub("[\"'\\]", "")
    local strip = t.text:match("<<%-$") ~= nil
    local lines: mut {string} = {}
    local start = r.i
    local found = false
    while r.i <= #r.s do
      local e = r.s:find("\n", r.i, true) or (#r.s + 1)
      local line = r.s:sub(r.i, e - 1)
      r.i = e + 1
      local bare = if strip then (line:gsub("^\t+", "")) else line end
      if bare == delim then
        found = true
        break
      end
      lines[#lines + 1] = bare
    end
    if not found then
      r.failed = true
      return
    end
    local h: Here = { body = r.s:sub(start, math.min(r.i - 2, #r.s)), shown = table.concat(lines, "\n") }
    t.here = h
    r.heres[#r.heres + 1] = h
  end
  for k = #r.pending, 1, -1 do
    table.remove(r.pending, k)
  end
end

-- The depth of `(` this reader has open.
local function open_parens(r: Reader): integer
  local depth = 0
  for _, t in ipairs(r.toks) do
    if t.kind == "op" and t.text == "(" then depth = depth + 1 end
    if t.kind == "op" and t.text == ")" then depth = depth - 1 end
  end
  return depth
end

function Read.all(r: Reader)
  local s = r.s
  while r.i <= #s and not r.failed do
    local c = s:sub(r.i, r.i)
    if c == " " or c == "\t" then
      r.i = r.i + 1
    elseif c == "\\" and s:sub(r.i + 1, r.i + 1) == "\n" then
      r.i = r.i + 2
    elseif c == "\n" then
      r.i = r.i + 1
      local last = r.toks[#r.toks]
      local t = tok("nl", "\n")
      t.blank = last ~= nil and last.kind == "nl"
      r.toks[#r.toks + 1] = t
      if #r.pending > 0 then Read.bodies(r) end
    elseif c == "#" and (r.i == 1 or s:sub(r.i - 1, r.i - 1):match("[ \t\n;&|()]") ~= nil) then
      local e = s:find("\n", r.i, true) or (#s + 1)
      local t = tok("comment", s:sub(r.i, e - 1))
      r.toks[#r.toks + 1] = t
      r.i = e
    elseif c == ")" and r.sub and open_parens(r) == 0 then
      return
    else
      Read.token(r)
    end
  end
  if r.sub or #r.pending > 0 then r.failed = true end
end

-- One redirection, operator or word at `r.i`.
function Read.token(r: Reader)
  local s = r.s
  local fd = s:match("^%d+", r.i)
  local after = r.i + (if fd ~= nil then #fd else 0 end)
  local redir: string? = nil
  for _, op in ipairs(REDIRS) do
    if s:sub(after, after + #op - 1) == op and (fd == nil or op:sub(1, 1) ~= "&") then
      redir = op
      break
    end
  end
  if redir ~= nil then
    local at = after + #redir
    while s:sub(at, at):match("[ \t]") ~= nil do at = at + 1 end
    local e, inner = Read.word(s, at)
    if e == nil or e == at or #inner > 0 then
      r.failed = true
      return
    end
    local t = tok("redir", (fd or "") .. redir)
    t.target = s:sub(at, e - 1)
    r.i = e
    r.toks[#r.toks + 1] = t
    if redir == "<<" or redir == "<<-" then r.pending[#r.pending + 1] = t end
    return
  end
  for _, op in ipairs(OPS) do
    if s:sub(r.i, r.i + #op - 1) == op then
      if op == "(" and s:sub(r.i + 1, r.i + 1) == "(" then
        -- (( … )): an arithmetic command, one word.
        local k = Read.close_nested(s, r.i + 2, "(", ")")
        if k == nil or s:sub(k, k) ~= ")" then
          r.failed = true
          return
        end
        local t = tok("word", s:sub(r.i, k))
        r.toks[#r.toks + 1] = t
        r.i = k + 1
      else
        local t = tok("op", op)
        r.toks[#r.toks + 1] = t
        r.i = r.i + #op
      end
      return
    end
  end
  local e, inner, elided = Read.word(s, r.i)
  if e == nil or e == r.i then
    r.failed = true
    return
  end
  local t: Tok = { kind = "word", text = s:sub(r.i, e - 1), target = "", inner = inner, elided = elided, blank = false }
  for _, h in ipairs(inner) do
    r.heres[#r.heres + 1] = h
  end
  r.toks[#r.toks + 1] = t
  r.i = e
end

local function tokens(command: string): {Tok}?
  local r = reader(command, 1, false)
  Read.all(r)
  if r.failed then return nil end
  return r.toks
end

local SEPARATES_NOTHING <const>: {string: boolean} = { ["&&"] = true, ["||"] = true, ["|"] = true, ["|&"] = true,
  ["&"] = true, ["("] = true, ["{"] = true, ["do"] = true, ["then"] = true, ["else"] = true, [";;"] = true }

function ShellLayout.words(command: string): {string}?
  local toks = tokens(command)
  if toks == nil then return nil end
  local out: mut {string} = {}
  for _, t in ipairs(toks) do
    local last = out[#out]
    if t.kind == "nl" or (t.kind == "op" and t.text == ";") then
      -- A line end after && || | (and the like) does not separate; nor one at the start.
      if last ~= nil and last ~= ";" and SEPARATES_NOTHING[last] ~= true then
        out[#out + 1] = ";"
      end
    elseif t.kind == "redir" then
      out[#out + 1] = t.text .. t.target
      local h = t.here
      if h ~= nil then out[#out + 1] = "<<" .. h.shown end
    else
      -- `(a)` and `(` a line `)` are the same: no separator before a `)`.
      if t.kind == "op" and t.text == ")" and last == ";" then table.remove(out) end
      out[#out + 1] = t.text
    end
  end
  while out[#out] == ";" do table.remove(out) end
  return out
end

-- Parsing ----------------------------------------------------------------------------------------------------------

-- A node: "list" (items), "andor" (pipes, ops), "pipe" (cmds, ops, prefix: "! " or "time "), "simple" (elems), "for" (head, lists[1]),
-- "while"/"until" (conds[1], lists[1]), "if" (conds[k] then lists[k], and lists[#conds + 1] as else), "group" and
-- "subshell" (lists[1]); compounds carry redirs.
local record Node
  kind: string
  items: mut {Item}
  pipes: mut {Node}
  ops: mut {string}
  cmds: mut {Node}
  mut prefix: string
  elems: mut {Tok}
  head: mut {Tok}
  conds: mut {Node}
  lists: mut {Node}
  redirs: mut {Tok}
end

-- A list item: an and-or (none for a comment line), how it ends (";", "&", "nl" or ""), a comment after it (or
-- the comment it is), and whether a blank line came before it.
local record Item
  node?: Node
  mut sep: string
  mut comment: string
  blank: boolean
end

local function node(kind: string): Node
  return { kind = kind, items = {}, pipes = {}, ops = {}, cmds = {}, prefix = "", elems = {}, head = {}, conds = {},
    lists = {}, redirs = {} }
end

local record Parser
  toks: {Tok}
  mut i: integer
end

local RESERVED <const>: {string: boolean} = { ["then"] = true, ["elif"] = true, ["else"] = true, ["fi"] = true,
  ["do"] = true, ["done"] = true, ["}"] = true, ["esac"] = true }

local function peek(p: Parser): Tok?
  return p.toks[p.i]
end

local function is_word(t: Tok?, text: string): boolean
  return t ~= nil and t.kind == "word" and t.text == text
end

local function is_op(t: Tok?, text: string): boolean
  return t ~= nil and t.kind == "op" and t.text == text
end

local function kind_of(t: Tok?): string
  if t == nil then return "" end
  return t.kind
end

local function text_of(t: Tok?): string
  if t == nil then return "" end
  return t.text
end

local record Parse end

function Parse.skip_nl(p: Parser)
  while kind_of(peek(p)) == "nl" do p.i = p.i + 1 end
end

function Parse.expect(p: Parser, text: string)
  if not is_word(peek(p), text) then error("expected " .. text) end
  p.i = p.i + 1
end

function Parse.redirs(p: Parser, into: Node): Node
  while true do
    local t = peek(p)
    if t == nil or t.kind ~= "redir" then break end
    into.redirs[#into.redirs + 1] = t
    p.i = p.i + 1
  end
  return into
end

function Parse.command(p: Parser): Node
  local t = peek(p)
  if t == nil then error("missing command") end
  if is_word(t, "for") then
    p.i = p.i + 1
    local n = node("for")
    while true do
      local u = peek(p)
      if u == nil or is_op(u, ";") or u.kind == "nl" or is_word(u, "do") then break end
      if u.kind ~= "word" then error("for head") end
      n.head[#n.head + 1] = u
      p.i = p.i + 1
    end
    if is_op(peek(p), ";") then p.i = p.i + 1 end
    Parse.skip_nl(p)
    Parse.expect(p, "do")
    local body = Parse.list(p)
    n.lists[1] = body
    Parse.expect(p, "done")
    return Parse.redirs(p, n)
  elseif is_word(t, "while") or is_word(t, "until") then
    p.i = p.i + 1
    local n = node(t.text)
    local cond = Parse.list(p)
    n.conds[1] = cond
    Parse.expect(p, "do")
    local body = Parse.list(p)
    n.lists[1] = body
    Parse.expect(p, "done")
    return Parse.redirs(p, n)
  elseif is_word(t, "if") then
    p.i = p.i + 1
    local n = node("if")
    while true do
      local cond = Parse.list(p)
      n.conds[#n.conds + 1] = cond
      Parse.expect(p, "then")
      local body = Parse.list(p)
      n.lists[#n.lists + 1] = body
      if is_word(peek(p), "elif") then
        p.i = p.i + 1
      else
        break
      end
    end
    if is_word(peek(p), "else") then
      p.i = p.i + 1
      local otherwise = Parse.list(p)
      n.lists[#n.lists + 1] = otherwise
    end
    Parse.expect(p, "fi")
    return Parse.redirs(p, n)
  elseif is_word(t, "{") or is_op(t, "(") then
    p.i = p.i + 1
    local n = node(if t.text == "{" then "group" else "subshell" end)
    local body = Parse.list(p)
    n.lists[1] = body
    if t.text == "{" then
      Parse.expect(p, "}")
    elseif is_op(peek(p), ")") then
      p.i = p.i + 1
    else
      error("expected )")
    end
    return Parse.redirs(p, n)
  elseif is_word(t, "case") or is_word(t, "function") or is_word(t, "select") then
    error("not read: " .. t.text)
  end
  local n = node("simple")
  while true do
    local u = peek(p)
    if u == nil or u.kind == "nl" or u.kind == "comment" or u.kind == "op" then break end
    if #n.elems == 0 and u.kind == "word" and RESERVED[u.text] == true then break end
    n.elems[#n.elems + 1] = u
    p.i = p.i + 1
  end
  if #n.elems == 0 then error("empty command") end
  -- name() { … }: a function, not read.
  if is_op(peek(p), "(") then error("function") end
  return n
end

function Parse.pipe(p: Parser): Node
  local n = node("pipe")
  -- `!` and `time` (with -p) before a pipe.
  while is_word(peek(p), "!") or is_word(peek(p), "time") or (n.prefix:match("^time") ~= nil and is_word(peek(p), "-p")) do
    n.prefix = n.prefix .. text_of(peek(p)) .. " "
    p.i = p.i + 1
  end
  local first = Parse.command(p)
  n.cmds[1] = first
  while is_op(peek(p), "|") or is_op(peek(p), "|&") do
    local op = text_of(peek(p))
    n.ops[#n.ops + 1] = op
    p.i = p.i + 1
    Parse.skip_nl(p)
    local c = Parse.command(p)
    n.cmds[#n.cmds + 1] = c
  end
  return n
end

function Parse.andor(p: Parser): Node
  local n = node("andor")
  local first = Parse.pipe(p)
  n.pipes[1] = first
  while is_op(peek(p), "&&") or is_op(peek(p), "||") do
    local op = text_of(peek(p))
    n.ops[#n.ops + 1] = op
    p.i = p.i + 1
    Parse.skip_nl(p)
    local more = Parse.pipe(p)
    n.pipes[#n.pipes + 1] = more
  end
  return n
end

function Parse.list(p: Parser): Node
  local n = node("list")
  local blank = false
  while true do
    local t = peek(p)
    if t == nil then break end
    if t.kind == "nl" then
      if t.blank and #n.items > 0 then blank = true end
      p.i = p.i + 1
    elseif t.kind == "comment" then
      n.items[#n.items + 1] = { sep = "", comment = t.text, blank = blank }
      blank = false
      p.i = p.i + 1
    elseif (t.kind == "word" and RESERVED[t.text] == true) or is_op(t, ")") then
      break
    elseif is_op(t, ";;") then
      error("case")
    else
      local a = Parse.andor(p)
      local item: Item = { node = a, sep = "", comment = "", blank = blank }
      blank = false
      local u = peek(p)
      if is_op(u, ";") or is_op(u, "&") then
        item.sep = text_of(u)
        p.i = p.i + 1
      elseif kind_of(u) == "nl" then
        item.sep = "nl"
      end
      local c = peek(p)
      if c ~= nil and c.kind == "comment" then
        item.comment = c.text
        p.i = p.i + 1
      end
      n.items[#n.items + 1] = item
    end
  end
  return n
end

local function parse(toks: {Tok}): Node?
  local p: Parser = { toks = toks, i = 1 }
  local tree: Node? = nil
  local ok, _ = pcall(function() tree = Parse.list(p) end)
  if not ok or p.i <= #toks then return nil end
  return tree
end

-- Writing ----------------------------------------------------------------------------------------------------------

local record Writer
  width: integer
  -- Whether to write heredoc bodies and programs in place (the check's whole text) or cut (what shows).
  whole: boolean
  parts: mut {ShellLayout.Part}
  -- The heredocs and programs given parts already: a command is written more than once (on one line, then broken).
  given: mut {Here: boolean}
  programs: mut {Tok: boolean}
end

local function len(s: string): integer
  return utf8.len(s) or #s
end

local function base(word: string): string
  local bare = word:gsub("^['\"]", ""):gsub("['\"]$", "")
  return bare:match("([^/]+)$") or bare
end

local function is_setting(t: Tok): boolean
  return t.kind == "word" and t.text:match("^[%a_][%w_]*=") ~= nil
end

local LANG_BY_EXT <const>: {string: string} = { sh = "sh", bash = "sh", py = "python", js = "javascript",
  mjs = "javascript", ts = "typescript", json = "json", md = "markdown", lua = "lua", tl = "lua", go = "go",
  rs = "rust", c = "c", h = "c", toml = "toml", yaml = "yaml", yml = "yaml", html = "html", css = "css", sql = "sql",
  rb = "ruby", zig = "zig" }

local LANG_BY_PROGRAM <const>: {string: string} = { python = "python", python3 = "python", node = "javascript",
  bash = "sh", sh = "sh", zsh = "sh", ruby = "ruby", perl = "perl", psql = "sql", sqlite3 = "sql", lua = "lua",
  deno = "javascript", bun = "javascript", jq = "text", awk = "text" }

-- The flags before a program each program takes (`python3 -c`); "" for jq and awk (their first plain word).
local PROGRAM_FLAG <const>: {string: {string: boolean}} = { python = { ["-c"] = true }, python3 = { ["-c"] = true },
  node = { ["-e"] = true, ["-p"] = true }, ruby = { ["-e"] = true }, perl = { ["-e"] = true, ["-E"] = true },
  bash = { ["-c"] = true }, sh = { ["-c"] = true }, zsh = { ["-c"] = true }, jq = { [""] = true },
  awk = { [""] = true } }

-- The most columns of a program left in place.
local PROGRAM_INLINE <const> = 40

-- Commands whose words are an expression, not flags: they are not broken at their dashes.
local NO_FLAG_BREAK <const>: {string: boolean} = { find = true, test = true, ["["] = true, ["[["] = true,
  expr = true }

local function command_name(elems: {Tok}): string
  for _, t in ipairs(elems) do
    if t.kind == "word" and not is_setting(t) then return base(t.text) end
  end
  return ""
end

-- A heredoc's part: named by the file it writes (cat/tee > f), the program it feeds ("python3 input") or the
-- option whose value it is ($(cat <<EOF) after -m: "commit message", after --body: "body").
local function here_part(w: Writer, elems: {Tok}, h: Here, option: string)
  if w.given[h] == true then return end
  w.given[h] = true
  local name = command_name(elems)
  local label, lang = name .. " input", "text"
  if option ~= "" then
    local opt = option:gsub("^%-+", "")
    if opt == "m" or opt == "message" then
      local git = false
      for _, t in ipairs(elems) do
        if t.text == "commit" then git = true end
      end
      label = if git then "commit message" else "message" end
    else
      label = opt
    end
  elseif name == "cat" or name == "tee" then
    for _, t in ipairs(elems) do
      local target: string? = nil
      if t.kind == "redir" and (t.text == ">" or t.text == ">>") then
        target = t.target
      elseif name == "tee" and t.kind == "word" and t.text ~= "tee" and t.text:sub(1, 1) ~= "-" then
        target = t.text
      end
      if target ~= nil then
        label = base(target)
        lang = LANG_BY_EXT[(label:match("%.(%w+)$") or ""):lower()] or "text"
        break
      end
    end
  else
    lang = LANG_BY_PROGRAM[name] or "text"
  end
  w.parts[#w.parts + 1] = { label = label, lang = lang, text = h.shown }
end

-- A quoted program's text and its quote, where `word` is one quoted string ('…', or "…" with no $ or `); two
-- empty strings where it is not.
local function program_text(word: string): string, string
  local single = word:match("^'(.*)'$")
  if single ~= nil and single:find("'", 1, true) == nil then return single, "'" end
  local double = word:match('^"(.*)"$')
  if double ~= nil and double:find("[$`]") == nil and (double:gsub('\\"', "")):find('"', 1, true) == nil then
    return (double:gsub('\\(["\\$`])', "%1")), '"'
  end
  return "", ""
end

local record Write end

-- The words of a simple command as they show: heredoc bodies and long programs cut, their parts made.
function Write.words(w: Writer, elems: {Tok}): {string}
  local name = command_name(elems)
  local flags = PROGRAM_FLAG[name] or {}
  local out: mut {string} = {}
  local program_next = flags[""] == true
  local seen_name = false
  for k, t in ipairs(elems) do
    local text = t.text
    if t.kind == "redir" then
      local glue = if t.text:match("[<>]&$") ~= nil or t.text:match("<<%-?$") ~= nil then "" else " " end
      text = t.text .. glue .. t.target
      local h = t.here
      if h ~= nil and not w.whole then
        text = text .. " …"
        here_part(w, elems, h, "")
      end
    elseif #t.inner > 0 then
      if not w.whole then
        -- The option it is the value of: `name=` in the word itself (gh api -f body=…), else a flag before it.
        local before = elems[k - 1]
        local option = t.text:match("^([%w_-]+)=") or
          (if before ~= nil and before.kind == "word" and before.text:sub(1, 1) == "-" then before.text else "" end)
        for _, h in ipairs(t.inner) do
          here_part(w, elems, h, option)
        end
        text = t.elided
      end
    elseif seen_name and program_next and t.text:sub(1, 1) ~= "-" then
      program_next = false
      local program, quote = program_text(t.text)
      if not w.whole and quote ~= "" and (len(program) > PROGRAM_INLINE or program:find("\n", 1, true) ~= nil) then
        local lang = LANG_BY_PROGRAM[name] or "text"
        local shown = if lang == "sh" then Write.text(program, w.width) else program end
        local flag = elems[k - 1]
        local label = if flag ~= nil and flags[flag.text] == true then name .. " " .. flag.text else name end
        if w.programs[t] ~= true then
          w.programs[t] = true
          w.parts[#w.parts + 1] = { label = label, lang = lang, text = shown }
        end
        text = quote .. "…" .. quote
      end
    elseif seen_name and flags[t.text] == true then
      program_next = true
    end
    if t.kind == "word" and not is_setting(t) then seen_name = true end
    out[#out + 1] = text
  end
  return out
end

local function fits(w: Writer, indent: string, text: string): boolean
  return text:find("\n", 1, true) == nil and len(indent) + len(text) <= w.width
end

-- A list of one item, on one line; nil where it cannot be.
function Write.one(w: Writer, list?: Node): string?
  if list == nil or #list.items ~= 1 then return nil end
  return Write.flat(w, list)
end

-- A node on one line, or nil where it cannot be (a compound with more than one step, a comment, a word of
-- several lines, a heredoc on a compound).
function Write.flat(w: Writer, n: Node): string?
  if n.kind == "simple" then
    local s = table.concat(Write.words(w, n.elems), " ")
    if s:find("\n", 1, true) ~= nil then return nil end
    return s
  elseif n.kind == "pipe" or n.kind == "andor" then
    local out: mut {string} = {}
    local children = if n.kind == "pipe" then n.cmds else n.pipes end
    for k, c in ipairs(children) do
      local s = Write.flat(w, c)
      if s == nil then return nil end
      out[#out + 1] = s
      local op = n.ops[k]
      if op ~= nil then out[#out + 1] = op end
    end
    return n.prefix .. table.concat(out, " ")
  elseif n.kind == "list" then
    local out: mut {string} = {}
    for k, item in ipairs(n.items) do
      local child = item.node
      if child == nil or item.comment ~= "" or item.blank then return nil end
      local s = Write.flat(w, child)
      if s == nil then return nil end
      local sep = if item.sep == "&" then " &" elseif k < #n.items then ";" else "" end
      out[#out + 1] = s .. sep
    end
    return table.concat(out, " ")
  end
  for _, r in ipairs(n.redirs) do
    if r.here ~= nil then return nil end
  end
  local tail = Write.redirs(n)
  if n.kind == "for" then
    local b = Write.one(w, n.lists[1])
    if b == nil then return nil end
    return "for " .. Write.head(n) .. "; do " .. b .. "; done" .. tail
  elseif n.kind == "while" or n.kind == "until" then
    local c, b = Write.one(w, n.conds[1]), Write.one(w, n.lists[1])
    if c == nil or b == nil then return nil end
    return n.kind .. " " .. c .. "; do " .. b .. "; done" .. tail
  elseif n.kind == "if" then
    local out: mut {string} = {}
    for k, cond in ipairs(n.conds) do
      local c, b = Write.one(w, cond), Write.one(w, n.lists[k])
      if c == nil or b == nil then return nil end
      out[#out + 1] = (if k == 1 then "if " else "elif " end) .. c .. "; then " .. b .. ";"
    end
    if #n.lists > #n.conds then
      local e = Write.one(w, n.lists[#n.lists])
      if e == nil then return nil end
      out[#out + 1] = "else " .. e .. ";"
    end
    return table.concat(out, " ") .. " fi" .. tail
  elseif n.kind == "group" or n.kind == "subshell" then
    local b = Write.one(w, n.lists[1])
    if b == nil then return nil end
    if n.kind == "group" then return "{ " .. b .. "; }" .. tail end
    return "(" .. b .. ")" .. tail
  end
  return nil
end

function Write.head(n: Node): string
  local head: mut {string} = {}
  for _, t in ipairs(n.head) do
    head[#head + 1] = t.text
  end
  return table.concat(head, " ")
end

function Write.redirs(n: Node): string
  local out: mut {string} = {}
  for _, r in ipairs(n.redirs) do
    local glue = if r.text:match("[<>]&$") ~= nil then "" else " " end
    out[#out + 1] = " " .. r.text .. glue .. r.target
  end
  return table.concat(out)
end

-- The heredocs of a node's simple commands, in order: their bodies follow the node in the whole text.
local function heres_of(n: Node, into: mut {Here}): mut {Here}
  for _, t in ipairs(n.elems) do
    local h = t.here
    if h ~= nil then into[#into + 1] = h end
  end
  for _, c in ipairs(n.cmds) do
    heres_of(c, into)
  end
  for _, c in ipairs(n.pipes) do
    heres_of(c, into)
  end
  for _, item in ipairs(n.items) do
    local child = item.node
    if child ~= nil then heres_of(child, into) end
  end
  return into
end

-- `lines` (what shows of `n`) with, in the whole text, the heredoc bodies of `n` after its last line. The whole
-- text is only read again by the check, so a body may come later than the line its redirection is on.
local function with_bodies(w: Writer, n: Node, lines: mut {string}): mut {string}
  if not w.whole then return lines end
  for _, h in ipairs(heres_of(n, {})) do
    lines[#lines + 1] = h.body
  end
  return lines
end

-- `op` after the last line that shows of `n` (the bodies of the whole text come after it).
local function after_last(w: Writer, n: Node, lines: mut {string}, op: string)
  local last = #lines
  if w.whole then last = last - #heres_of(n, {}) end
  if last >= 1 and last <= #lines then lines[last] = lines[last]! .. " " .. op end
end

-- A simple command too wide for one line: each setting on its own line, then the command and its first plain
-- words, then each flag with its values, then each redirection, each line but the last ending in " \".
function Write.simple(w: Writer, n: Node, indent: string): mut {string}
  local words = Write.words(w, n.elems)
  local one = table.concat(words, " ")
  if fits(w, indent, one) or one:find("\n", 1, true) ~= nil then
    return with_bodies(w, n, { indent .. one })
  end
  if NO_FLAG_BREAK[command_name(n.elems)] == true then
    return with_bodies(w, n, { indent .. one })
  end
  -- Segments: the settings, the command name with its first plain words, each flag with at most one value,
  -- each run of plain words after that, each redirection.
  local segs: mut {string} = {}
  local kinds: mut {string} = {}
  -- Each segment's words, so a run of plain words too wide for a line can break between them.
  local seg_words: mut {{string}} = {}
  local cur: mut {string} = {}
  local kind = ""
  local settings = 0
  local function flush()
    if #cur == 0 then return end
    local seg = table.concat(cur, " ")
    segs[#segs + 1] = seg
    kinds[#kinds + 1] = kind
    seg_words[#seg_words + 1] = cur
    cur = {}
  end
  for k, t in ipairs(n.elems) do
    local word = words[k]!
    if kind == "" and is_setting(t) then
      segs[#segs + 1] = word
      kinds[#kinds + 1] = "setting"
      seg_words[#seg_words + 1] = { word }
      settings = settings + 1
    elseif kind == "" then
      cur, kind = { word }, "head"
    elseif t.kind == "redir" then
      flush()
      cur, kind = { word }, "redir"
    elseif t.text:match("^%-.") ~= nil then
      -- A flag that holds its value (--exclude=x) counts as one with a value.
      flush()
      cur, kind = { word }, if t.text:find("=", 1, true) ~= nil then "valued" else "flag" end
    elseif kind == "flag" then
      cur[#cur + 1] = word
      kind = "valued"
    elseif kind == "head" or kind == "plain" then
      cur[#cur + 1] = word
    else
      flush()
      cur, kind = { word }, "plain"
    end
  end
  flush()
  -- The first flag (with its value) stays on the command's line, and so does a flag with no value (--rm, -it)
  -- after the command or after another such flag, where that fits.
  local merged: mut {string} = {}
  local merged_words: mut {{string}} = {}
  -- What the line before may still take: "head" (the command alone: a flag with or without a value), "flag" (a
  -- flag with no value), "" (nothing).
  local open: mut {string} = {}
  for k, seg in ipairs(segs) do
    local before = merged[#merged]
    local pad = if #merged <= settings then indent else indent .. "    " end
    local takes = open[#open] or ""
    local joins = before ~= nil and #merged > settings and
      ((kinds[k] == "flag" and takes ~= "") or (kinds[k] == "valued" and takes == "head")) and
      len(pad) + len(before) + 1 + len(seg) + 2 <= w.width
    if joins and before ~= nil then
      table.remove(merged)
      table.remove(open)
      local joined: mut {string} = {}
      for _, word in ipairs(table.remove(merged_words) or {}) do
        joined[#joined + 1] = word
      end
      for _, word in ipairs(seg_words[k] or {}) do
        joined[#joined + 1] = word
      end
      merged_words[#merged_words + 1] = joined
      merged[#merged + 1] = before .. " " .. seg
      open[#open + 1] = if kinds[k] == "flag" then "flag" else "" end
    else
      merged[#merged + 1] = seg
      merged_words[#merged_words + 1] = seg_words[k] or {}
      open[#open + 1] = if kinds[k] == "head" then "head" elseif kinds[k] == "flag" then "flag" else "" end
    end
  end
  -- A segment still too wide (a command and its many plain words: paths) breaks between its words, packed onto
  -- lines that fit; the mod would otherwise wrap it inside a word.
  local lined: mut {string} = {}
  for k, seg in ipairs(merged) do
    local pad = if #lined <= settings then indent else indent .. "    " end
    local ws = merged_words[k] or {}
    if len(pad) + len(seg) + 2 <= w.width or #ws < 2 then
      lined[#lined + 1] = seg
    else
      local line = ""
      for _, word in ipairs(ws) do
        local at = if #lined <= settings then indent else indent .. "    " end
        if line ~= "" and len(at) + len(line) + 1 + len(word) + 2 > w.width then
          lined[#lined + 1] = line
          line = word
        else
          line = if line == "" then word else line .. " " .. word end
        end
      end
      if line ~= "" then lined[#lined + 1] = line end
    end
  end
  segs = lined
  if #segs < 2 then return with_bodies(w, n, { indent .. one }) end
  local lines: mut {string} = {}
  for k, seg in ipairs(segs) do
    local pad = if k <= settings + 1 then indent else indent .. "    " end
    lines[#lines + 1] = pad .. seg .. (if k < #segs then " \\" else "" end)
  end
  return with_bodies(w, n, lines)
end

-- A pipe or and-or chain: one line where it fits, else each step on its own line, indented 2, starting with the
-- operator before it, each line before ending in " \" (t4z: the operator leads, as a reader scans down it). A
-- heredoc's body comes after the line it starts on, so a chain with one keeps the operator at the end of the line,
-- where a line goes on without a backslash.
function Write.chain(w: Writer, n: Node, indent: string): mut {string}
  local one = Write.flat(w, n)
  if one ~= nil and fits(w, indent, one) then return with_bodies(w, n, { indent .. one }) end
  local children = if n.kind == "pipe" then n.cmds else n.pipes end
  local leads = #heres_of(n, {}) == 0
  local lines: mut {string} = {}
  for k, c in ipairs(children) do
    local pad = if k == 1 then indent else indent .. "  " end
    local before = if leads and k > 1 then n.ops[k - 1] or "" else "" end
    -- The operator and its space stand before the step, so its lines start that much further in.
    local part = Write.node(w, c, if before ~= "" then pad .. string.rep(" ", #before + 1) else pad end)
    if before ~= "" then part[1] = pad .. before .. " " .. part[1]!:sub(#pad + #before + 2) end
    if k == 1 and n.prefix ~= "" then part[1] = pad .. n.prefix .. part[1]!:sub(#pad + 1) end
    local op = n.ops[k]
    if op ~= nil then after_last(w, c, part, if leads then "\\" else op end) end
    for _, l in ipairs(part) do
      lines[#lines + 1] = l
    end
  end
  return lines
end

function Write.node(w: Writer, n: Node, indent: string): mut {string}
  if n.kind == "simple" then return Write.simple(w, n, indent) end
  if n.kind == "andor" and #n.pipes == 1 then return Write.node(w, n.pipes[1], indent) end
  if n.kind == "pipe" and #n.cmds == 1 and n.prefix == "" then
    return Write.node(w, n.cmds[1], indent)
  end
  if n.kind == "pipe" or n.kind == "andor" then return Write.chain(w, n, indent) end
  for _, r in ipairs(n.redirs) do
    if r.here ~= nil then error("heredoc on a compound") end
  end
  local one = Write.flat(w, n)
  if one ~= nil and fits(w, indent, one) then return { indent .. one } end
  local inner = indent .. "  "
  local lines: mut {string} = {}
  local function add(list: Node)
    for _, l in ipairs(Write.list(w, list, inner)) do
      lines[#lines + 1] = l
    end
  end
  local function head_line(word: string, cond: Node, after: string)
    local c = Write.one(w, cond)
    if c == nil then error("long condition") end
    lines[#lines + 1] = indent .. word .. " " .. c .. "; " .. after
  end
  local tail = Write.redirs(n)
  if n.kind == "for" then
    local head = indent .. "for " .. Write.head(n) .. "; do"
    lines[#lines + 1] = head
    add(n.lists[1]!)
    lines[#lines + 1] = indent .. "done" .. tail
  elseif n.kind == "while" or n.kind == "until" then
    head_line(n.kind, n.conds[1]!, "do")
    add(n.lists[1]!)
    lines[#lines + 1] = indent .. "done" .. tail
  elseif n.kind == "if" then
    for k, cond in ipairs(n.conds) do
      head_line(if k == 1 then "if" else "elif" end, cond, "then")
      add(n.lists[k]!)
    end
    if #n.lists > #n.conds then
      lines[#lines + 1] = indent .. "else"
      add(n.lists[#n.lists]!)
    end
    lines[#lines + 1] = indent .. "fi" .. tail
  else
    lines[#lines + 1] = indent .. (if n.kind == "group" then "{" else "(" end)
    add(n.lists[1]!)
    lines[#lines + 1] = indent .. (if n.kind == "group" then "}" else ")" end) .. tail
  end
  return lines
end

function Write.list(w: Writer, list: Node, indent: string, top?: boolean): mut {string}
  -- Steps Claude wrote on one line with ";" stay on one line where they fit; in a loop or `if` that opened up, each
  -- step has its own line.
  local same_line = #list.items > 1 and top == true
  for k, item in ipairs(list.items) do
    if item.sep == "nl" and k < #list.items then same_line = false end
  end
  if same_line then
    local one = Write.flat(w, list)
    if one ~= nil and fits(w, indent, one) then return with_bodies(w, list, { indent .. one }) end
  end
  local lines: mut {string} = {}
  for _, item in ipairs(list.items) do
    if item.blank then lines[#lines + 1] = "" end
    local child = item.node
    if child == nil then
      lines[#lines + 1] = indent .. item.comment
    else
      local part = Write.node(w, child, indent)
      if item.sep == "&" then after_last(w, child, part, "&") end
      if item.comment ~= "" then after_last(w, child, part, item.comment) end
      for _, l in ipairs(part) do
        lines[#lines + 1] = l
      end
    end
  end
  return lines
end

-- `command` written: what shows (or the whole text, with heredoc bodies and programs in place) and its parts; nil
-- where the reader does not understand it.
local function write(command: string, width: integer, whole: boolean): string?, {ShellLayout.Part}
  local toks = tokens(command)
  if toks == nil then return nil, {} end
  local tree = parse(toks)
  if tree == nil then return nil, {} end
  local w: Writer = { width = width, whole = whole, parts = {}, given = {}, programs = {} }
  local lines: {string} = {}
  local ok, _ = pcall(function() lines = Write.list(w, tree, "", true) end)
  if not ok then return nil, {} end
  return table.concat(lines, "\n"), w.parts
end

local function same(a: {string}?, b: {string}?): boolean
  if a == nil or b == nil or #a ~= #b then return false end
  for k = 1, #a do
    if a[k] ~= b[k] then return false end
  end
  return true
end

-- What shows of `command`, and its parts, where the whole text has the same shell words; nil where not.
local function checked(command: string, width: integer): string?, {ShellLayout.Part}
  local shown, parts = write(command, width, false)
  local whole, _ = write(command, width, true)
  if shown == nil or whole == nil or not same(ShellLayout.words(whole), ShellLayout.words(command)) then
    return nil, {}
  end
  return shown, parts
end

function Write.text(command: string, width: integer): string
  local shown, _ = checked(command, width)
  return shown or command
end

local function layout(command: string, width?: integer): ShellLayout.Layout
  local wide = width or ShellLayout.WIDTH
  local text = command:gsub("^%s+", ""):gsub("%s+$", "")
  -- A leading `cd DIR &&` (one word, nothing else) goes to the label; the rest is laid out on its own.
  local dir: string? = nil
  local rest = text
  local toks = tokens(text)
  if toks ~= nil and #toks >= 4 and is_word(toks[1], "cd") and toks[2]!.kind == "word" and is_op(toks[3], "&&") then
    local after = text:match("^cd%s+[^\n]-%s*&&%s*(.*)$")
    if after ~= nil and after ~= "" and same(ShellLayout.words("cd " .. toks[2]!.text .. " && " .. after), ShellLayout.words(text)) then
      dir, rest = toks[2]!.text, after
    end
  end
  -- A command of one line that fits shows as written.
  if text:find("\n", 1, true) == nil and len(text) <= wide then
    return { parts = { { label = "command", lang = "sh", text = text } }, first = text,
      read = (checked(text, wide)) ~= nil }
  end
  local shown, parts = checked(rest, wide)
  if shown == nil then
    return { parts = { { label = "command", lang = "sh", text = text } }, first = text:match("^([^\n]*)") or text,
      read = false }
  end
  local label = if dir ~= nil then "in " .. dir else "command" end
  local all: mut {ShellLayout.Part} = { { label = label, lang = "sh", text = shown } }
  for _, part in ipairs(parts) do
    all[#all + 1] = part
  end
  -- The first line without what continues it (a backslash, an operator).
  local first = (shown:match("^([^\n]*)") or shown):gsub("%s+\\$", ""):gsub("%s+[&|]+$", "")
  return { parts = all, first = first, dir = dir, read = true }
end

function ShellLayout.layout(command: string, width?: integer): ShellLayout.Layout
  -- The reader is new and commands come from a model: a fault in it shows the command as written.
  local result: ShellLayout.Layout? = nil
  local ok, _ = pcall(function() result = layout(command, width) end)
  if ok and result ~= nil then return result! end
  return { parts = { { label = "command", lang = "sh", text = command } }, first = command:match("^([^\n]*)") or command,
    read = false }
end

return ShellLayout
