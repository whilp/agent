--- Cuts a template into runs of literal text and `{{ ... }}` actions,
--- applying the trim markers as it goes. Private to [`cosmic.template`].
---
--- Outside an action everything is literal text, byte for byte. Inside
--- one, words are separated by whitespace and by `|`, `,`, `:=` and `"`,
--- and each of `|`, `,` and `:=` is a word of its own; a word that starts with
--- `.` is a field path, one that starts with `$` a variable, and any other
--- a bare word. A `"` starts a
--- string, one token through the next unescaped `"`, so a `}}` in it does
--- not end the action: its value is its bytes, where `\"` stands for `"`
--- and `\\` for `\`. Any other backslash, and a newline before the
--- closing quote, are refused, so a string is on one line and the action
--- that holds it keeps the template's lines. The lexer does not know which
--- words are keywords, nor where a string may stand: `parse` decides that.
---
--- `{{-` (followed by whitespace) drops the whitespace before the action
--- and `-}}` (preceded by whitespace) the whitespace after it, newlines
--- included. A text run left empty by that is dropped; the line and
--- column of the one that remains are those of its first byte, so a later
--- stage never counts a dropped newline wrong.

local Failure = require("cosmic.failure")
local types = require("cosmic.template.types")

--- Where the lexer is: the next byte to read, and the line it is on and
--- the offset that line started at. One cursor, advanced in place, so
--- each helper keeps to the two result slots a fallible function has.
local record Cursor
  mut pos: integer
  mut line: integer
  mut start: integer
end

--- Whether byte `b` is the whitespace trim markers and actions skip; nil, a
--- read past either end of the text, is not.
local function blank(b: integer?): boolean
  return b == 32 or b == 9 or b == 10 or b == 13 or b == 12
end

--- Moves `cur` to `upto`, counting the newlines it passes.
--- Moves `cur` to `upto`, counting the newlines it passes.
local function advance(src: string, cur: Cursor, upto: integer)
--- Where the `skip` bytes at `cur` end, as a line and column.
local function after(src: string, cur: Cursor, skip: integer): integer, integer
--- The length of the whitespace `text` starts with.
local function leading(text: string): integer
--- `text` less the whitespace it ends with.
local function trimmed_end(text: string): string
--- `name:line:col: reason`.
local function refuse(name: string, line: integer, col: integer, reason: string): Failure
--- closing one: its value, or nil and the reason it is refused.
local function quoted(src: string, cur: Cursor, name: string): (string) | (nil, Failure)
--- `col`, its `{{`).
local function words(src: string, cur: Cursor, tokens: mut {types.Token}, name: string, open_line: integer,
