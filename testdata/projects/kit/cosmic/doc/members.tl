--- The members of a module or record a page lists: in full, by last name, through an alias, and their uses of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Removed = require("cosmic.removed")
local Sqlite = require("cosmic.sqlite")
local alias_members = require("cosmic.internal.alias_members")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local Examples = require("cosmic.doc.examples")
local Search = require("cosmic.doc.search")
local Usage = require("cosmic.doc.usage")
local Pages = require("cosmic.doc.pages")
local type View = Types.View
local type Entry = Types.Entry
local type Taking = Types.Taking
local type Use = Types.Use
local across = Usage.across
local calling_module = Usage.calling_module
local columns = Examples.columns
local database_of = Usage.database_of
local entries_of = Examples.entries_of
local entry_module = Usage.entry_module
local has_links = Search.has_links
local named = Search.named
local text = Examples.text
local type_source = Pages.type_source
local used_as = Usage.used_as
local uses_of = Usage.uses_of
local value_record = Usage.value_record

--- The lookups of a member that call one another and are called before they are defined, as functions of one
--- record declared first: what a dotted query names through a type alias, in full, or from a module's last name,
--- and what a removed name resolves to.
local record Members
  type Entry = Entry
  type Taking = Taking
  type Use = Use
  type View = View
end

--- What a dotted query names through a type alias, else as a module's
--- its row `symbol`, in `db`.
local function member_uses(db: Sqlite.Handle, public: boolean, module: string, symbol: string,
