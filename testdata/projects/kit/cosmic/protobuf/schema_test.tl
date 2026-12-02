--- [`cosmic.protobuf.schema`]: a message declared once, read and written as its record.
local Protobuf = require("cosmic.protobuf")
local Schema = require("cosmic.protobuf.schema")
local Test = require("cosmic.test")

Test.policy{}

local enum Genre
  "Jazz"
  "Rock"
  "Folk"
end

local record Artist
  name: string
  born?: integer
end

local record Track
  title?: string
  seconds?: number
  rating?: number
  plays?: integer
  offset?: integer
  live?: boolean
  genre?: Genre
  artist?: Artist
  art?: string
end

local GENRE <const> = Schema.enum_of("Genre", { Jazz = 1, Rock = 2, Folk = 7 })
local ARTIST <const> = Schema.message_of("Artist", { name = Schema.string(1), born = 2 })
local TRACK <const> = Schema.message_of("Track", {
  title = Schema.string(1), seconds = 2, rating = Schema.float(3), plays = Schema.fixed64(4), offset = Schema.sint(5),
  live = 6, genre = Schema.enum(7, GENRE), artist = Schema.message(8, ARTIST), art = 9,
})

local function test_a_record_round_trips_through_its_bytes()
  local track: Track = {
    title = "Blue in Green", seconds = 337.5, rating = 4.5, plays = 12, offset = -3, live = false, genre = "Jazz",
local function test_the_bytes_are_the_fields_in_number_order()
local function test_an_absent_optional_field_is_nil_and_a_missing_required_one_fails()
local function test_a_failure_names_the_path_from_the_root()
local function test_a_record_that_drops_fails_a_field_of_another_wire_type()
local function test_a_record_that_keeps_writes_back_what_it_does_not_understand()
local function test_a_field_that_is_set_replaces_what_was_held_for_it()
local function test_a_message_with_nothing_to_keep_has_no_unknown()

local function shelf(name: string, shelves: {Shelf}): Shelf
local function test_repeated_fields_and_a_message_that_holds_itself_round_trip()
local function test_a_repeated_field_is_written_one_field_each_unless_packed()
local function test_a_repeated_field_reads_packed_or_not()
local function test_a_failure_in_a_repeated_message_names_its_place()
local function test_messages_nest_no_deeper_than_the_bound()
