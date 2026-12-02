--- The page of an entry: its heading, its type's source, the members it lists and those it inherits of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local alias_members = require("cosmic.internal.alias_members")
local link_text = require("cosmic.internal.link_text")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local Examples = require("cosmic.doc.examples")
local Search = require("cosmic.doc.search")
local Usage = require("cosmic.doc.usage")
local type View = Types.View
local type Example = Types.Example
local type Entry = Types.Entry
local EXAMPLES_SHOWN = Examples.EXAMPLES_SHOWN
local NOTE_LIMIT = Search.NOTE_LIMIT
local across = Usage.across
local clipped = Search.clipped
local columns = Examples.columns
local command_of = Usage.command_of
local declared_in = Search.declared_in
local docs_command = Usage.docs_command
local effective_counts = Usage.effective_counts
local entries_of = Examples.entries_of
local entry_module = Usage.entry_module
local example_of = Search.example_of
local examples_for = Examples.examples_for
local first_sentence = Search.first_sentence
local has_docs = Search.has_docs
local heading = Search.heading
local is_call = Search.is_call
local listed = Search.listed
local members_of = Search.members_of
local ranked_examples = Search.ranked_examples
local shown_source = Examples.shown_source
local text = Examples.text
local used_as = Usage.used_as

local record Pages
  type Entry = Entry
--- [`Child.Options.fds`] is under [`Child.Options`].
local function parent_of(symbol: string): string
--- The last name of a dotted `symbol`: all of it when it has no dot.
local function last_name(symbol: string): string
--- the first sentence of what it says.
local function member_line(member: Entry, limit?: integer): string
--- the more used.
local function points_better(a: Entry, b: Entry): boolean
--- even when that record is not itself a public symbol.
local function first_declared(view: View, sql: string,
--- alias or a base record hands to its users.
local function members_under(view: View, target: Entry): {Entry}?, string
--- stands for nothing.
local function inherited_lines(view: View, entry: Entry): {string}?, string
