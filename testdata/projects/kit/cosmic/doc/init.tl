--- What a database says about a symbol: the lookup, the search and the pages behind `cosmic docs` and `cosmic
--- uses`, read off the `docs`, `uses`, `links` and `examples` tables a build writes. The tool asks it of its own
--- databases and a project's; a program built with `cosmic build` carries its project's public rows and may ask
--- it of those.
---
--- A caller lists its databases in a [`Doc.view`], in the order they are read, and asks the view: [`Doc.lookup`]
--- for what a query names, [`Doc.render`] for an entry's page, [`Doc.answer`] for the page of some words whole,
--- [`Doc.uses`] for where a symbol is referred to.
---
--- A query is a symbol first -- [`Fs.read`], `read`, [`cosmic.fs`] -- and
--- words to search the documentation for when no symbol is called that.
--- A qualified name that names nothing (Proc.which) resolves to what
--- its qualifier offers, and a search ranks first the functions whose
--- documentation names its first word as what they stand in for.

local Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local link_text = require("cosmic.internal.link_text")
local source_run = require("cosmic.internal.source_run")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local type Command = Types.Command
local type View = Types.View
local type Entry = Types.Entry
local type Lookup = Types.Lookup
local type Answer = Types.Answer
local type Summary = Types.Summary
local type Taking = Types.Taking

local Examples = require("cosmic.doc.examples")
local Search = require("cosmic.doc.search")
local Usage = require("cosmic.doc.usage")
local Pages = require("cosmic.doc.pages")
local Members = require("cosmic.doc.members")
local Resolve = require("cosmic.doc.resolve")
local NOTE_LIMIT = Search.NOTE_LIMIT
local across = Usage.across
local clipped = Search.clipped
-- Doc.view, its failure in words.
local function view_text(databases: {Sqlite.Handle}, public?: {boolean}): View?, string
--- (the tool's own). Nil and why where the build cannot be read so.
local function scope_to_program(db: Sqlite.Handle, pages?: string): Sqlite.Handle?, string
  if opened == nil then return nil, projection .. ": " .. tostring(open_trouble) end
  local function failed(trouble: string): Sqlite.Handle?, string
