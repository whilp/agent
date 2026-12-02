--- Which destination addresses the sandbox's network relay
--- may connect to: the pure half of its address checks.
--- A granted name is resolved once; [`relay_address.permitted`] classifies
--- every address the name resolves to and keeps the allowed ones in
--- order, so a name that resolves to both allowed and forbidden addresses
--- is connected to at an allowed one, never a forbidden one.
---
--- An address is refused unless a literal grant names exactly it: a
--- `connect` target whose host is that numeric address and whose port is
--- the one asked for, or "*". The grant's grammar is [`cosmic.relay.grant`]'s, which
--- [`cosmic.sandbox`] validates `connect` by: an IPv6 host is in brackets
--- (`[::1]:80`) and any spelling of it opens the one address, and a name
--- or a "*" host opens no address. The classes refused:
---
--- - loopback (127/8, ::1) and unspecified (0.0.0.0/8, ::);
--- - link-local (169.254/16, fe80::/10);
--- - multicast (224/4, ff00::/8), broadcast (255.255.255.255) and the
---   rest of the reserved 240/4;
--- - private (10/8, 172.16/12, 192.168/16, fc00::/7, and the deprecated
---   site-local fec0::/10);
--- - carrier-grade NAT (100.64/10);
--- - cloud metadata services: 169.254.169.254, 168.63.129.16 (Azure's
---   wireserver), fd00:ec2::254 and 100.100.100.200, named though a range
---   may hold each, so the refusal says what it is;
--- - documentation and benchmarking ranges (192.0.2/24, 198.51.100/24,
---   203.0.113/24, 198.18/15, 2001:db8::/32, 3fff::/20, 2001:2::/48). Nothing
---   legitimate listens there, and some networks route them to something
---   internal (198.18/15 is a common fake-IP range of local proxies), so a
---   name that resolves to one is refused rather than trusted;
--- - IETF protocol assignments and other special ranges nothing public
---   listens on: 192.0.0.0/24 (Oracle's metadata 192.0.0.192 and the NAT64
---   discovery addresses), the deprecated 6to4 relay anycast 192.88.99/24,
---   100::/64 (discard), 5f00::/16 (SRv6 segment ids) and 2001::/23, which
---   holds the ORCHID ranges 2001:10::/28 and 2001:20::/28;
--- - the host's own addresses, which the caller lists
---   ([`relay_address.own_addresses`]);
--- - every IPv6 address outside 2000::/3, the global unicast range.
---
--- An IPv6 address that carries an IPv4 one is refused outright, each form
--- with a reason of its own, never decoded: IPv4-mapped ::ffff:0:0/96, the
local Grant = require("cosmic.relay.grant")

local function same(a: {integer}, b: {integer}): boolean
      error("relay: the refused prefix " .. entry.cidr .. " is not address/bits")
      error("relay: the refused prefix " .. entry.cidr .. " has no whole number of bits")
--- Whether `b` is in `prefix`.
local function within(b: {integer}, prefix: Prefix): boolean
