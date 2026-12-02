--- Content hashes and message authentication codes (HMAC), returned as
--- raw bytes; [`Codec.hex`] spells one for a person.
---
--- - [`Hash.digest`] and [`Hash.hmac`] take the whole message at once, for
---   any [`Hash.Algorithm`].
--- - [`Hash.hasher`] and [`Hash.hmac_hasher`] take it in chunks, for a file
---   or a stream; [`cosmic.stream`]'s `hashing` feeds one as data passes.
--- - [`Hash.file`] and [`Hash.hex_file`] digest a file in chunks, never
---   holding it whole.
--- - [`Hash.sha256`] and [`Hash.hex_sha256`] are the common case in one
---   call.
--- - [`Hash.hkdf`] derives keys from a secret, as RFC 5869 does.
--- - [`Hash.equal`] compares two MACs or tokens without leaking where
---   they differ.
--- - [`Hash.siphash`] is SipHash, a keyed hash for short inputs: a hash
---   table's, or a cache key a format defines by it.
---
---     local hex = Hash.hex_sha256("cosmic")
---     local code = Hash.hmac("sha256", "key", "message")
---
--- MD5 and SHA-1 are here for checksums and formats that name them, not
--- for anything an attacker can choose the input of.

local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")

-- The raw module behind every function here lives under the reserved
-- `cosmic.internal.` namespace -- see cosmic/store.tl for why it is off
-- the public surface.
local type raw_hash = require("cosmic.internal.hash")

local raw = require("cosmic.internal.hash")

local record Hash
  --- The digest algorithms, by exactly these lower-case names: `md5`,
  --- `sha1`, the SHA-2 family (`sha224`, `sha256`, `sha384`, `sha512`)
  --- and the SHA-3 family with a hyphen (`sha3-224` through `sha3-512`).
  --- Another spelling (`SHA256`, `sha-256`) is not a name: the functions
  --- taking an algorithm raise on it.
-- Hash.file, its failure in words.
local function file_text(algorithm: Hash.Algorithm, path: string): string?, string
-- Hash.hex_file, its failure in words.
local function hex_file_text(algorithm: Hash.Algorithm, path: string): string?, string
-- Hash.hasher, its failure in words.
local function hasher_text(algorithm: Hash.Algorithm): Hash.Hasher?, string
-- Hash.hmac_hasher, its failure in words.
local function hmac_hasher_text(algorithm: Hash.Algorithm, key: string): Hash.Hasher?, string
