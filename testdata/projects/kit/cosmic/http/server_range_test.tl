--- Cases for [`Server.range`] and [`Server.none_match`], the reading of a
--- request's Range and If-None-Match; cosmic/http/server_range_fuzz_test.tl
--- holds them to their properties over any bytes.

local Server = require("cosmic.http.server")
local Test = require("cosmic.test")

--- What `Server.range(header, size)` returns, as text: "whole",
--- "unsatisfiable", or the span's "first-last".
local function ranged(header: string?, size: integer): string
  local r = Server.range(header, size)
  if r.kind == "span" then
    local first, last = r.first, r.last
    assert(first and last, "a span has both bounds")
    return ("%d-%d"):format(first, last)
  end
  assert(r.first == nil and r.last == nil, "a bound set for " .. r.kind)
  return r.kind
end

local function test_each_form_of_one_range_is_a_span()
  assert(ranged("bytes=0-499", 1000) == "0-499")
  assert(ranged("bytes=500-", 1000) == "500-999")
  assert(ranged("bytes=-200", 1000) == "800-999")
  assert(ranged("bytes=7-7", 10) == "7-7")
end

local function test_a_range_past_the_end_is_clamped_to_it()
  assert(ranged("bytes=5-99", 10) == "5-9")
  assert(ranged("bytes=-99", 10) == "0-9")
end

local function test_no_header_is_whole()
  assert(ranged(nil, 10) == "whole")
end

local function test_the_unit_is_bytes_in_any_case()
  assert(ranged("Bytes=0-1", 10) == "0-1")
  assert(ranged("BYTES=0-1", 10) == "0-1")
  assert(ranged("items=0-1", 10) == "whole")
local function test_more_than_one_range_is_whole()
local function test_empty_list_elements_and_spaces_beside_commas_are_read()
local function test_a_range_it_cannot_read_is_whole()
local function test_a_last_before_the_first_is_whole_not_unsatisfiable()
local function test_a_range_holding_no_byte_is_unsatisfiable()
local function test_a_suffix_of_an_empty_representation_is_whole()
local function test_counts_past_the_largest_integer_compare_as_they_are()
local function test_a_negative_size_raises()
local function test_none_match_compares_weakly()
local function test_none_match_reads_each_tag_of_a_list()
local function test_a_star_matches_any_tag()
local function test_no_header_matches_nothing()
local function test_a_tag_holding_a_comma_is_one_tag()
local function test_an_element_that_is_no_tag_matches_nothing_and_the_rest_are_read()
local function test_an_etag_that_is_no_entity_tag_raises()
