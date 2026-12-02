--- The lookup of what a query names: exact names, near names and the words of a search of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Distance = require("cosmic.internal.distance")
local Types = require("cosmic.doc.types")
local Examples = require("cosmic.doc.examples")
local Search = require("cosmic.doc.search")
local Usage = require("cosmic.doc.usage")
local Members = require("cosmic.doc.members")
local type Command = Types.Command
local type View = Types.View
local type Entry = Types.Entry
local type Lookup = Types.Lookup
local CLOSEST = Search.CLOSEST
local STOP_WORDS = Search.STOP_WORDS
local across = Usage.across
local closest = Search.closest
local coded_words = Usage.coded_words
local command_of = Usage.command_of
local database_of = Usage.database_of
local effective_counts = Usage.effective_counts
local entry_module = Usage.entry_module
local fts_query = Search.fts_query
local has_docs = Search.has_docs
local is_library = Usage.is_library
local module_symbol = Search.module_symbol
local modules_ending = Search.modules_ending
local named = Search.named
local named_all = Search.named_all
local query_words = Search.query_words
local scoped = Search.scoped
local searched = Search.searched
local stand_ins = Search.stand_ins
local text = Examples.text

local record Resolve
  type Entry = Entry
  type Lookup = Lookup
  type View = View
--- as " phrase " and never inside a longer word.
local function tokens_of(written: string): string
--- holds. A command `found` already holds is not repeated.
local function by_help(view: View, query: string,
  end
  local function carries(spoken: string): boolean
  -- holds alike: what a search matches of it is the rest.
  local function typed_rest(lines?: string): string
--- Whether some database of `view` documents `word`, in any form the index stems alike ("reads" for "reading").
local function documented_word(view: View, word: string): boolean?, string
--- for and finds nothing, and none of them is shown.
local function nearest_word(view: View, word: string): string?, string
