--- A rewrite of a Teal source's quoted strings that hold `\n` escapes into long strings (`[[ ]]`) with the line breaks
--- written out, so that a string of several lines reads as those lines. Cosmic agent's run lays out each snippet with
--- it before [`build.fix.format`] ([`build/agent.tl`]).
---
--- A string is rewritten only where its value is the same as a long string and reads better as one:
--- - its only escapes are `\n`, `\\`, `\"` and `\'`, and its value holds no other control byte;
--- - a line break comes before more text: `"a\n"` and `"\n"` stay as they are;
--- - no line of it ends in a space or a tab, which a long string would leave at the end of a source line;
--- - the byte before it is not `[` or `-`, where `[[` or `-[[` would read as another token.
---
--- A long string drops a line break right after its opening bracket, so a value that starts with one gets a second.
--- The brackets take the fewest `=` that close the string at its end and nowhere before. The rewritten source is
--- lexed again, and is given back only where its tokens are those of the source, each string the same value;
--- otherwise the source is given back as it was.
local Lexer = require("lang.lexer")

local record LongStrings
  --- What a rewrite gave: the source with the strings rewritten, and how many it rewrote.
  record Result
    text: string
    rewritten: integer
  end

  --- The source `source`, named `name`, with each string that qualifies rewritten as a long string.
  rewrite: function(source: string, name: string): Result

  --- The long string of `value`, with as few `=` in its brackets as close it at its end alone.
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
      local lead = if value:sub(1, 1) == "\n" then "\n" else "" end
      return "[" .. eq .. "[" .. lead .. value .. closer
    end
    eq = eq .. "="
  end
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
  local trimmed = (value:gsub("\n+$", ""))
  return trimmed:find("\n", 1, true) ~= nil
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

function LongStrings.rewrite(source: string, name: string): LongStrings.Result
  local lexed = Lexer.lex(source, name)
  if #lexed.errors > 0 then return { text = source, rewritten = 0 } end
  local tokens = lexed.tokens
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
  if rewritten == 0 then return { text = source, rewritten = 0 } end
  parts[#parts + 1] = source:sub(from)
  local text = table.concat(parts)
  local again = Lexer.lex(text, name)
  if #again.errors > 0 or not same(tokens, again.tokens) then
    return { text = source, rewritten = 0 }
  end
  return { text = text, rewritten = rewritten }
end

return LongStrings
