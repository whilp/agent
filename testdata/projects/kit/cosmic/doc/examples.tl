--- The examples a page shows: those a database holds for a symbol, ranked, and their shown source of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local type Example = Types.Example
local type Entry = Types.Entry

--- A top-level piece of an example's head as [`pieces_of`] reads it: the
--- lines so far, and its first line that is not a comment.
local record Piece
  mut lines: mut {string}
  mut code: string
end

--- A top-level piece of an example's head: its `text`, and its first line
--- of code.
local record HeadPiece
  text: string
  code: string
end

local record Examples
  type Entry = Entry
  type Example = Example
  type Piece = Piece
  type HeadPiece = HeadPiece
  columns: string
  EXAMPLES_SHOWN: integer
end

--- `value` as a statement's text parameter.
function Examples.text(value: string): Sqlite.Value
  return { text = value }
end
local text = Examples.text

--- A symbol as an `examples_fts` phrase: [`Fs.read`] and `Fs:read` alike
--- become `"Fs read"`, which matches those adjacent tokens in that order
--- on those few rows says whether the symbol is really there, whole.
local function example_phrase(symbol: string): string
--- still has a boundary to land on.
local function example_boundary(symbol: string): string
--- identifier, so `MyFs.read` is no [`Fs.read`].
local function starts_name(code: string, at: integer): boolean
--- Whether `line` closes the statement above it rather than begins one.
local function closes(line: string): boolean
--- piece's first line that is not a comment.
local function pieces_of(head: string): {HeadPiece}
  local current: Piece = { lines = {}, code = "" }
  local function finish()
