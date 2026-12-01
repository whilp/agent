--- A rewrite of a Teal source that makes a string of several lines read as its lines. Cosmic agent's run lays out each
--- snippet with it before [`build.fix.format`] ([`cmd.cosmic.agent`]). It makes three changes:
--- 1. A quoted string that holds `\n` escapes becomes a long string (`[[ ]]`) with the line breaks written out, where
---    its value is the same as a long string and reads better as one:
---    - its only escapes are `\n`, `\\`, `\"` and `\'`, and its value holds no other control byte;
---    - a line break comes before more text: `"a\n"` and `"\n"` stay as they are;
---    - no line of it ends in a space or a tab, which a long string would leave at the end of a source line;
---    - the byte before it is not `[` or `-`, where `[[` or `-[[` would read as another token.
---    The brackets take the fewest `=` that close the string at its end and nowhere before.
--- 2. A long string of several lines begins with a line break after its opening bracket, which Lua drops, so that
---    each of its lines begins at column 0 and its indentation is the one its value holds.
--- 3. A table that holds a string of several lines, in an entry or in a table inside it, has each entry on a line of
---    its own and its `}` on a line of its own; the layout then indents them and adds the closing comma.
---
--- The rewritten source is lexed again, and is given back only where its tokens are those of the source, each string
--- the same value; otherwise the source is given back as it was.
local Lexer = require("lang.lexer")

local record LongStrings
  --- What a rewrite gave: the source rewritten, and how many changes it made (strings rewritten, line breaks added).
  record Result
    text: string
    rewritten: integer
  end

  --- The source `source`, named `name`, with its strings of several lines rewritten as above.
  rewrite: function(source: string, name: string): Result

  --- The long string of `value`, with as few `=` in its brackets as close it at its end alone, and a line break after
  --- its opening bracket where `value` holds one.
  long_string: function(value: string): string
end

--- The escapes a string may hold to be rewritten: each one's value is its second byte, as a long string writes it.
local PLAIN_ESCAPES <const>: {string: boolean} = { n = true, ["\\"] = true, ['"'] = true, ["'"] = true }

function LongStrings.long_string(value: string): string
  local eq = ""
  while true do
    local closer = "]" .. eq .. "]"
    local body = value .. closer
    if body:find(closer, 1, true) == #value + 1 then
      local lead = if value:find("\n", 1, true) ~= nil then "\n" else "" end
      return "[" .. eq .. "[" .. lead .. value .. closer
    end
    eq = eq .. "="
  end
end

-- Whether `value` has a line break before more text.
local function several(value: string): boolean
  local trimmed = (value:gsub("\n+$", ""))
  return trimmed:find("\n", 1, true) ~= nil
end

-- Whether the short string token `text`, of value `value`, reads better and the same as a long string.
local function qualifies(text: string, value: string): boolean
  local inner = text:sub(2, -2)
  local at = 1
  while true do
    local slash = inner:find("\\", at, true)
    if slash == nil then break end
    if PLAIN_ESCAPES[inner:sub(slash + 1, slash + 1)] == nil then return false end
    at = slash + 2
  end
  local lines = (value:gsub("\n", ""))
  if lines:find("%c", 1) ~= nil then return false end
  if value:find("[ \t]\n", 1) ~= nil then return false end
  return several(value)
end

-- Whether `after` lexes to the tokens of `before`: the same kinds and the same value of each string.
local function same(before: Lexer.Tokens, after: Lexer.Tokens): boolean
  local n = Lexer.count(before)
  if Lexer.count(after) ~= n then return false end
  for i = 1, n do
    local kind = Lexer.kind(before, i)
    if Lexer.kind(after, i) ~= kind then return false end
    if kind == "string" then
      if Lexer.token(before, i).value ~= Lexer.token(after, i).value then return false end
    elseif Lexer.text(before, i) ~= Lexer.text(after, i) then
      return false
    end
  end
  return true
end

-- `source` with each quoted string that qualifies written as a long string, and how many it wrote.
local function quoted(source: string, tokens: Lexer.Tokens): string, integer
  local parts: mut {string} = {}
  local from = 1
  local rewritten = 0
  for i = 1, Lexer.count(tokens) do
    if Lexer.kind(tokens, i) == "string" and not Lexer.long(tokens, i) then
      local offset = Lexer.offset(tokens, i)
      local before = source:sub(offset - 1, offset - 1)
      local token = Lexer.token(tokens, i)
      local value = token.value
      if value ~= nil and before ~= "[" and before ~= "-" and qualifies(token.text, value) then
        parts[#parts + 1] = source:sub(from, offset - 1)
        parts[#parts + 1] = LongStrings.long_string(value)
        from = offset + Lexer.length(tokens, i)
        rewritten = rewritten + 1
      end
    end
  end
  parts[#parts + 1] = source:sub(from)
  return table.concat(parts), rewritten
end

-- An open bracket while the tokens are walked: where it is, whether a string of several lines is in it, and, for a
-- table, the tokens that would begin a line of their own.
local record Open
  kind: Lexer.Kind
  mut several: boolean
  starts: mut {integer}
end

-- The byte offsets of `source` before which a line break goes: after the opening bracket of each long string of
-- several lines that has none, and before each entry and the `}` of a table that holds one, where the token is on
-- the line of the token before it.
local function breaks(source: string, tokens: Lexer.Tokens): {integer}
  local at: mut {integer} = {}
  local stack: mut {Open} = {}
  local n = Lexer.count(tokens)
  -- Token `i` begins a line, unless it does already.
  local function begin(i: integer)
    if i > 1 and i <= n and Lexer.y(tokens, i) == Lexer.yend(tokens, i - 1) then
      local offset = Lexer.offset(tokens, i)
      at[#at + 1] = offset
    end
  end
  for i = 1, n do
    local kind = Lexer.kind(tokens, i)
    local top = stack[#stack]
    if kind == "{" or kind == "(" or kind == "[" then
      stack[#stack + 1] = { kind = kind, several = false, starts = if kind == "{" then { i + 1 } else {} end }
    elseif kind == "}" or kind == ")" or kind == "]" then
      if top ~= nil then
        stack[#stack] = nil
        if top.kind == "{" and top.several then
          for _, start in ipairs(top.starts) do
            if start < i then begin(start) end
          end
          begin(i)
          local outer = stack[#stack]
          if outer ~= nil then outer.several = true end
        elseif top.several then
          local outer = stack[#stack]
          if outer ~= nil then outer.several = true end
        end
      end
    elseif (kind == "," or kind == ";") and top ~= nil and top.kind == "{" then
      top.starts[#top.starts + 1] = i + 1
    elseif kind == "string" and Lexer.long(tokens, i) then
      local value = Lexer.token(tokens, i).value
      if value ~= nil and several(value) then
        if top ~= nil then top.several = true end
        local offset = Lexer.offset(tokens, i)
        local open = source:match("^%[=*%[", offset)
        if open ~= nil then
          local after = source:sub(offset + #open, offset + #open)
          if after ~= "\n" and after ~= "\r" then at[#at + 1] = offset + #open end
        end
      end
    end
  end
  table.sort(at)
  return at
end

function LongStrings.rewrite(source: string, name: string): LongStrings.Result
  local lexed = Lexer.lex(source, name)
  if #lexed.errors > 0 then return { text = source, rewritten = 0 } end
  local tokens = lexed.tokens
  local text, rewritten = quoted(source, tokens)
  local relexed = if rewritten > 0 then Lexer.lex(text, name) else lexed end
  if #relexed.errors > 0 then return { text = source, rewritten = 0 } end
  local at = breaks(text, relexed.tokens)
  if #at > 0 then
    local parts: mut {string} = {}
    local from = 1
    for _, offset in ipairs(at) do
      parts[#parts + 1] = text:sub(from, offset - 1)
      parts[#parts + 1] = "\n"
      from = offset
    end
    parts[#parts + 1] = text:sub(from)
    text = table.concat(parts)
    rewritten = rewritten + #at
  end
  if rewritten == 0 then return { text = source, rewritten = 0 } end
  local again = Lexer.lex(text, name)
  if #again.errors > 0 or not same(tokens, again.tokens) then
    return { text = source, rewritten = 0 }
  end
  return { text = text, rewritten = rewritten }
end

return LongStrings
