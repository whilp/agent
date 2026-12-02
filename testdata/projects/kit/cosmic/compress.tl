--- Compression and expansion in six formats -- the raw, zlib and gzip
--- framings of deflate, zstd, xz and bzip2 -- through four functions,
--- each taking the format first: [`Compress.encode`] and
--- [`Compress.decode`] for data whole, [`Compress.encoder`] and
--- [`Compress.decoder`] for a stream of it.
---
---     local packed = assert(Compress.encode("zstd", text, { level = 19 }))
---     local back = assert(Compress.decode("zstd", packed, { max_bytes = #text }))

-- The raw module behind the streaming codecs lives under the reserved
-- `cosmic.internal.` namespace -- see cosmic/store.tl for why it is off
-- the public surface.
local type raw_compress = require("cosmic.internal.compress")

local Failure = require("cosmic.failure")
local Stream = require("cosmic.stream")

local raw = require("cosmic.internal.compress")

-- A codec of the core as a Stream.Transform: the core's text failures
-- become Failures here, and the rest passes through.
local class Coder is Stream.Transform
  --- The core's codec this one stands over.
  raw: raw_compress.Stream

  --- Feeds `chunk`; the output that is ready, at most `max_bytes` of
  --- it for a decoder (1 MiB when not given).
  function update(self, chunk: string, max_bytes?: integer): (string) | (nil, Failure)
    local out, why = self.raw:update(chunk, max_bytes)
    if out == nil then return nil, Failure.new(why) end
    return out
  end

  --- No more input: what is left. It raises while `pending` is true.
  function finish(self): (string) | (nil, Failure)
    local out, why = self.raw:finish()
    if out == nil then return nil, Failure.new(why) end
    return out
  end


local function coder(raw_stream: raw_compress.Stream): Coder
--- past the checker can pass.
local function check_format(format: Compress.Format)
    error("compress: unknown format " .. string.format("%q", format), 4)
--- to that caller, so each public function calls these directly.
local function check_encode(format: Compress.Format, opts?: Compress.EncodeOptions)
    error("compress: extreme is not an option of " .. format, 3)
      error(string.format("compress: %s level must be %d to %d, not %d",
--- As [`check_encode`], for decoding.
local function check_decode(format: Compress.Format, opts?: Compress.DecodeOptions)
    error("compress: max_memory is not an option of " .. format, 3)
    error("compress: max_window is not an option of " .. format, 3)
    error("compress: max_memory must be positive", 3)
    error("compress: max_window must be at least 1024", 3)

local function deflate_family(format: Compress.Format): boolean
-- whole input's length, which a zstd frame then declares.
local function encoder_text(format: Compress.Format, opts?: Compress.EncodeOptions, size?: integer): raw_compress.Stream?, string
-- Compress.decoder, its failure in words.
local function decoder_text(format: Compress.Format, opts?: Compress.DecodeOptions): raw_compress.Stream?, string
    error("compress: max_bytes is an option of Compress.decode, not of a decoder", 2)
    error("compress: max_bytes must be at least 0", 2)
