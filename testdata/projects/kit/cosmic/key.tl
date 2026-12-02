--- Keys: keys that sign and keys that check signatures, and keys that
--- agree on a shared secret, one model for every module that takes one.
--- [`cosmic.acme`] signs its requests with a [`Key.Secret`], and
--- [`cosmic.jose`] signs tokens with one. Four algorithms are here,
--- each named as an argument:
---
--- - "ed25519": Ed25519 (RFC 8032), which JOSE calls EdDSA. It is pure
---   Ed25519, over the message itself; the prehashed and context
---   variants (Ed25519ph, Ed25519ctx) are not here.
--- - "p256": ECDSA over the NIST curve P-256 with SHA-256, which JOSE
---   calls ES256 and X.509 ecdsa-with-SHA256, for a certificate
---   authority or an ACME server that takes no Ed25519.
--- - "rsa": RSA PKCS #1 v1.5 with SHA-256 (RFC 8017), which JOSE calls
---   RS256 and X.509 sha256WithRSAEncryption, for a peer that takes RSA
---   alone. It is much slower than the others: prefer P-256 where the
---   peer takes it.
--- - "x25519": X25519 (RFC 7748), which signs nothing: two parties
---   [`Secret.agree`] on a secret from each one's key and the other's
---   public key.
---
---     local key = Key.generate("ed25519")
---     local signature = key:sign("message")
---     assert(key.public:verify("message", signature))
---
--- - [`Key.generate`] draws a new secret key.
--- - [`Key.read`] reads one from PEM, as [`Secret.pem`] writes it or
---   as OpenSSL does.
--- - [`Key.secret`] makes one of its secret's bytes.
--- - [`Key.public`] makes a public key of bytes from anyone.
---
--- A secret key is the whole secret: draw it here, never from a
--- password or a seeded generator; keep its PEM in a file only its owner
--- reads, and never log or print it whole. `tostring` of a key shows its
--- algorithm alone.
---
--- Signing is deterministic under each algorithm: a key and a message
--- always give the same signature (RFC 6979 for P-256).

local Codec = require("cosmic.codec")
local Der = require("cosmic.internal.der")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Rand = require("cosmic.rand")
local raw_cipher = require("cosmic.internal.cipher")
local raw_sign = require("cosmic.internal.sign")
--- nil.
local function rsa_numbers(public: string): RsaNumbers?
