--- The search over a database's docs: names, words, guides and their sections of [`cosmic.doc`]. Use [`cosmic.doc`]; apart from it only to keep that module smaller.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local link_text = require("cosmic.internal.link_text")
local symbols = require("cosmic.internal.symbols")
local Types = require("cosmic.doc.types")
local Examples = require("cosmic.doc.examples")
local type Example = Types.Example
local type Entry = Types.Entry
local calls_of = Examples.calls_of
local columns = Examples.columns
local entries_of = Examples.entries_of
local example_body = Examples.example_body
local text = Examples.text

--- What [`ranked_examples`] orders an example by, each field lower first.
local record Rank
  named: integer
  calls: integer
  first: integer
  size: integer
end

--- A guide's `##` sections: each heading's text, its anchor (as
--- GitHub spells one) and the lines under it, up to the next heading.
--- What comes before the first heading is not a section, since the
--- guide's own row says it. A `#` line inside a fence is code, not a heading.
local record Section
  heading: string
  anchor: string
  body: string
end

local record Scored
  entry: Entry
  score: integer
end

local record Search
  -- TODO: a function a record declares as a field and its file defines has two rows of one source symbol (`years` and
