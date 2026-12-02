local dialect = require("cosmic.template.dialect")
local types = require("cosmic.template.types")

local type Def = types.Def

--- The class of every attribute the htmx dialect has looked at, against
--- htmx 2.0.11 (dist/htmx.js, and the SSE, WebSocket and response-targets
--- extensions): "plain" for one that needs no rule. It is a second statement
--- of the table in dialect/htmx.tl, so that a change to the table is a change
--- here too.
local HTMX <const>: {string: string} = {
  ["hx-get"] = "url_local", ["hx-post"] = "url_local", ["hx-put"] = "url_local", ["hx-patch"] = "url_local",
  ["hx-delete"] = "url_local", ["hx-push-url"] = "url_local", ["hx-replace-url"] = "url_local",
  ["sse-connect"] = "url_local", ["ws-connect"] = "url_local",
  ["hx-vals"] = "json", ["hx-headers"] = "json", ["hx-request"] = "json",
  ["hx-target"] = "selector", ["hx-select"] = "selector", ["hx-select-oob"] = "selector",
  ["hx-include"] = "selector", ["hx-indicator"] = "selector", ["hx-disabled-elt"] = "selector",
  ["hx-sync"] = "selector", ["hx-swap-oob"] = "selector",
  ["hx-swap"] = "refused", ["hx-ext"] = "refused", ["hx-disable"] = "refused", ["hx-boost"] = "refused",
  ["hx-params"] = "refused",
  ["hx-target-422"] = "selector", ["hx-target-error"] = "selector", ["hx-target-*"] = "selector",
  ["hx-trigger"] = "refused", ["hx-vars"] = "refused", ["hx-ws"] = "refused",
  ["hx-on"] = "refused", ["hx-on:click"] = "refused", ["hx-on::after-request"] = "refused",
  ["hx-on--after-request"] = "refused", ["hx-on-click"] = "refused",
  ["hx-confirm"] = "plain", ["hx-prompt"] = "plain",
  ["hx-encoding"] = "plain", ["hx-disinherit"] = "plain", ["hx-inherit"] = "plain",
  ["hx-history"] = "plain", ["hx-history-elt"] = "plain", ["hx-preserve"] = "plain",
  ["hx-validate"] = "plain", ["hx-revealed"] = "plain", ["sse-swap"] = "plain", ["sse-close"] = "plain", ["ws-send"] = "plain",
}

local function htmx_table(): dialect.Table
  return (assert(dialect.resolve({ "htmx" }, dialect.registry)))
end

local function class_of(table_: dialect.Table, attr: string): string
  local rule = table_:classify(attr)
  return if rule ~= nil then rule.class else "plain" end
end

local function test_the_htmx_table_is_what_is_pinned_here()
local function test_an_attribute_no_dialect_names_is_plain()
local function test_without_use_only_the_always_on_refusals_are_there()
local function test_the_longest_prefix_wins_and_an_exact_name_beats_a_prefix()
local function test_a_name_is_checked_and_two_dialects_must_agree_on_an_attribute()
  assert(table_ == nil and tostring(why) == "unknown dialect 'nope'", tostring(why))
  local function def(name: string, class: types.Class): Def

local function lock_def(exact: {string: types.Rule}, prefixes: {types.Prefix}): Def
local function test_no_dialect_takes_off_a_refusal_that_is_always_on()
local function test_a_dialect_may_give_the_json_attributes_the_json_class_and_no_other()
