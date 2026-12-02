--- The uses and links of a view's databases, counted and read of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local alias_members = require("cosmic.internal.alias_members")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local Examples = require("cosmic.doc.examples")
local Search = require("cosmic.doc.search")
local type Command = Types.Command
local type View = Types.View
local type Entry = Types.Entry
local type Use = Types.Use
local type Unused = Types.Unused
local entries_of = Examples.entries_of
local fts_query = Search.fts_query
local has_docs = Search.has_docs
local has_links = Search.has_links
local text = Examples.text

local record Usage
  type Command = Command
  type Entry = Entry
  type Use = Use
  type Unused = Unused
  type View = View
end

--- Whether `db` holds the `catalog` and the index over it: a database built before the codes of the checker were written to
--- it lacks them.
local function has_catalog(db: Sqlite.Handle): boolean?, string
  local rows, trouble = db:rows(
    "SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name IN ('catalog', 'catalog_fts')")
  if rows == nil then return nil, tostring(trouble) end
  local held = false
  for _, row in ipairs(rows) do
    held = row:integer(1) == 2
  end
  return held, ""
end
--- so it finds no code, built or run from its source.
local function coded_entries(view: View, join: string, where: string, binds: {Sqlite.Value},
--- build indexes its files.
local function answers_for(view: View, index: integer, module: string): boolean
