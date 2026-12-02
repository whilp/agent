--- What the attributes of a framework (`hx-*` of htmx) mean to a slot in
--- them: a lookup over the data a dialect module holds, in the shape of
--- [`Types.Def`]. A template that says `{{use htmx}}` is judged by the
--- base dialect `html` (the refusals that are always on) and the dialects
--- it names; an attribute no rule names is a plain attribute. A caller
--- reaches it through [`cosmic.template`], which takes dialects of its own
--- in the same shape.
---
--- A name is matched in lower case (the tokenizer lower-cases attribute
--- names), and also with a `data-` prefix in front when the rest begins with
--- a family one of the dialects lists (`data-hx-get` is `hx-get`, as the
--- framework reads it). The exact name is tried first, then the longest
--- matching prefix.
--- @public

local Failure = require("cosmic.failure")
local base = require("cosmic.template.dialect.html")
local htmx = require("cosmic.template.dialect.htmx")
local types = require("cosmic.template.types")

local type Rule = types.Rule

local record Dialect
  --- The merged rules of a template's dialects.
  record Table
    --- The rule for the attribute `attr` (lower case), or nil when the
    --- dialects say nothing of it.
    classify: function(self: Table, attr: string): Rule?
    --- The rule of each attribute that has one, by exact name.
    exact: {string: Rule}
    --- The prefix rules, longest prefix first.
    prefixes: {types.Prefix}
    --- The name families also read with a `data-` prefix.
    families: {string}
    --- What `classify` has returned: the rule of each attribute that has one.
    known: mut {string: Rule}
    --- What `classify` has returned of an attribute that has none.
    plain: mut {string: boolean}
  end


local function classify(self: Dialect.Table, attr: string): Rule?
--- `attr` without the `data-` that htmx reads `data-hx-x` through.
local function bare(attr: string): string
--- (without a `data-` prefix: see `bare`).
local function locked(attr: string): boolean
--- the JSON attributes may be given the class `json`.
local function unlockable(def: types.Def): string
local function unlockable(def: types.Def): string
  local function bad(what: string): string
--- Whether two rules are the same one.
local function same(a: Rule, b: Rule): boolean
