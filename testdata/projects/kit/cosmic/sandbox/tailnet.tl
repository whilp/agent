--- A policy's `connect` targets that name nodes of the machine's tailnet
--- (`tag:db:5432`, `user:will@example.com:*`, read by [`Grant.tailnet`]),
--- turned into the addresses the relay grants. [`Child.start`] asks the
--- client it is given (`tailscale`, a [`cosmic.tailscale`] client) for the
--- node's status once, as it starts, and grants each address of every peer
--- the target names: a tag's peers, or the untagged peers a user owns. This node itself is
--- never among them, as the relay never connects to the host's own
--- addresses.
---
---     local status = assert(assert(Tailscale.connect()):status())
---     local connect = tailnet.resolved({ "tag:db:5432" }, status)
---     -- { "100.64.0.3:5432", "[fd7a:115c:a1e0::3]:5432" }
--- @public

local Failure = require("cosmic.failure")
local Grant = require("cosmic.relay.grant")
local rules = require("cosmic.sandbox.policy")
local type TsStatus = require("cosmic.tailscale.node")

local record tailnet
end

--- Whether any of `connect` is a tailnet target.
function tailnet.named(connect: {string}): boolean
  for _, target in ipairs(connect) do
    local read, _ = Grant.tailnet(target)
    if read ~= nil and read ~= false then return true end
  end
  return false
end

--- The canonical text of `address` where it is a tailnet address, with
--- `port` after it, else nil: an IPv4 address of 100.64.0.0/10 or an IPv6
--- one of fd7a:115c:a1e0::/48, the ranges Tailscale gives its nodes. The
--- daemon's word is checked, not trusted: an address of the host's
--- loopback, a metadata service, a name or `*` would be granted
--- literally, past every refusal the relay makes.
local function tailnet_target(address: string, port: string): string?
  local bytes = Grant.address(address)
  if bytes == nil then return nil end
--- Whether `peer` is one of the nodes `target` names.
local function names(target: Grant.Tailnet, peer: TsStatus.Peer, status: TsStatus.Status): boolean
  local seen: mut {string: boolean} = {}
  local function add(text: string)
--- cannot be asked, or this node is not running.
local function status_of(source: TsStatus.Source): (TsStatus.Status) | (nil, Failure)
