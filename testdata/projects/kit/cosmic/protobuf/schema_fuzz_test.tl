--- Fuzz properties for [`cosmic.protobuf.schema`], whose readers take the bytes anyone sends: `decode` never
--- raises and returns a record or a reason and never both, a record it returns is written, and what was written
--- reads back and is written again as the same bytes. They hold for a record that drops what it does not
--- understand and for one that keeps it, and for a decode that is lenient. `FUZZ_SEED` and `FUZZ_ITERS` pick
--- the inputs (cosmic/fuzz.tl).

local Fuzz = require("cosmic.fuzz")
local Protobuf = require("cosmic.protobuf")
local Schema = require("cosmic.protobuf.schema")

local enum Color
  "Red"
  "Green"
  "Blue"
end

local record Leaf
  id: integer
  label?: string
end

--- A field of every encoding, singular and repeated, and a message that holds itself.
local record Every
  int?: integer
  sint?: integer
  fixed32?: integer
  sfixed32?: integer
  fixed64?: integer
  sfixed64?: integer
  float?: number
  double?: number
  bool?: boolean
  bytes?: string
  text?: string
  color?: Color
  leaf?: Leaf
  ints: {integer}
  sints: {integer}
  floats: {number}
  doubles: {number}

local function gen_integer(src: Fuzz.Source): integer
--- encoding's, messages `depth` deep.
local function gen_writer(src: Fuzz.Source, depth: integer): Protobuf.Writer

local function gen_bytes(src: Fuzz.Source): string
--- the same bytes.
local function settles<T>(codec: Schema.Codec<T>, input: string, opts?: Schema.DecodeOptions): boolean, string

local function fuzz_a_record_that_drops_reads_any_bytes_and_round_trips_what_it_accepts(): Fuzz.Target

local function fuzz_a_record_that_keeps_reads_any_bytes_and_round_trips_what_it_accepts(): Fuzz.Target

local function fuzz_a_record_that_keeps_loses_no_field_it_does_not_name(): Fuzz.Target

local function fuzz_a_lenient_decode_reads_any_bytes_and_round_trips_what_it_accepts(): Fuzz.Target
