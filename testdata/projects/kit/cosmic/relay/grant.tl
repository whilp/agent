--- A policy's `connect` target, read once: the one grammar [`cosmic.sandbox`]
--- validates a `connect` entry by, the sandbox's starter plans the relay
--- from, and the relay matches a request against. A target is `host:port`;
--- the host is one of
---
--- - a DNS name: labels of letters, digits and inner hyphens, 63 bytes at
---   most and 253 in all, with no final label an `inet_aton` would read as a
---   number. It is lower-cased and loses a trailing dot, so `API.Example.com.`
---   and `api.example.com` are one grant;
--- - an IPv4 address of four decimal octets with no leading zero;
--- - an IPv6 address in brackets (`[::1]`), in any spelling the strict
---   grammar reads, canonical in RFC 5952's form;
--- - `*`, which grants every name (never an address, private or numeric:
---   those need a grant that names them).
---
--- A target of the machine's tailnet, `tag:db:5432` or
--- `user:will@example.com:*`, is read by [`Grant.tailnet`] instead: it
--- names nodes, whose addresses the sandbox's start grants.
---
--- and the port is a decimal number from 1 to 65535 with no leading zero,
--- or `*` for any. A pattern such as `*.example.com` is none of these: the
--- relay matches whole names, so a grant of it would open nothing, and it is
--- refused. Every host a target accepts, but `*`, is one the relay's CONNECT
--- and SOCKS readers can carry as a request's.
---
--- The numeric and name grammars are this module's alone: the relay's
--- readers and its address checks read through it, so a host the policy
--- accepts is read the same way wherever it is met. Everything here is a
--- pure function of its argument and never raises.
---
---     local target = assert(Grant.parse("API.Example.com.:443"))
---     print(target.kind, target.text) -- name  api.example.com:443
--- @public

local Failure = require("cosmic.failure")

local record Grant
  --- What a target's host is.
  enum Kind
    "any"
--- zero), or nil.
local function parse4(text: string): {integer}?
--- for an empty part, one of more than four digits or that is no hex.
local function groups(list: string, tail4: boolean): {integer}?
--- The 16 bytes of the IPv6 address `text`, or nil.
local function parse6(text: string): {integer}?
