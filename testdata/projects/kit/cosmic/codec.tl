--- Byte-to-text encodings: hexadecimal and base64 (RFC 4648). The
--- hex codecs are Teal and take any bytes; the base64 codecs run in the
--- core. Decoders are strict and total: for text
--- that no encoder here would write -- a character outside the
--- alphabet, a bad length, misplaced padding, or nonzero trailing bits
--- -- they return nil and a [`Failure`] rather than a guess, so every string
--- a decoder accepts encodes back to exactly itself, but for the case of
--- hex digits and the line breaks [`Codec.unbase64_lines`] skips.
---
--- - [`Codec.hex`] and [`Codec.unhex`]: lower-case hex, the way to show a
---   digest or a key. The decoder reads either case.
--- - [`Codec.base64`] and [`Codec.unbase64`]: the standard alphabet, padded,
---   for data in text formats and headers.
--- - [`Codec.unbase64_lines`]: the same, broken into lines, as an email
---   attachment (MIME, RFC 2045) or a PEM block carries it.
--- - [`Codec.base64url`] and [`Codec.unbase64url`]: the URL- and
---   filename-safe alphabet, unpadded, for tokens and file names.
---
--- Every function takes and returns a whole string. The `cosmic codec`
--- verb streams the same encodings for input too large for one.
---
---     local text = Codec.base64("hello")      -- "aGVsbG8="
---     local bytes = assert(Codec.unbase64(text))

local Failure = require("cosmic.failure")
local raw = require("cosmic.internal.text")

local record Codec
end

--- The byte at `index` of `text`, raising at the caller where there is
--- none, as [`cosmic.string.byte_at`] does, with a message of its own. Written here rather than required:
--- the test harness reaches this module (through [`cosmic.hash`]), and an
--- edit to a module it reaches moves every verdict's key
--- (build/harness_epoch.tl's `library`).
local function byte_at(text: string, index: integer): integer
  local byte = if index >= 1 then text:byte(index) else nil end
  if byte == nil then
    error(("codec: byte %d is outside the text (1 to %d)"):format(index, #text), 2)
  end
--- Failure of `why` under the module's name.
local function refuse(why: string): nil, Failure
--- [`cosmic.hash`]) decode no hex.
local function hex_bytes(): {string:string}
--- a refusal.
local function decode(s: string, url_safe: boolean, padded: boolean, lines: boolean,
