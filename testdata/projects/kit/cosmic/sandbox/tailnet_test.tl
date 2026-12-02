--- Tailnet `connect` targets: their grammar ([`Grant.tailnet`]), the
--- check of a policy that holds them, and their resolution against a
--- node's status into the addresses the relay grants.

local Child = require("cosmic.child")
local Grant = require("cosmic.relay.grant")
local Sandbox = require("cosmic.sandbox")
local Tailscale = require("cosmic.tailscale")
local tailnet = require("cosmic.sandbox.tailnet")
local Test = require("cosmic.test")

Test.policy{ profiles = { "cosmic" }, loopback = { "127.0.0.1" }, requires = { "unix_socket" } }

local function peer(id: string, user: integer, addresses: {string}, tags: {string}): Tailscale.Peer
  return {
    id = id, host_name = id, dns_name = id .. ".tail1234.ts.net", os = "linux", user_id = user,
    addresses = addresses, tags = tags, online = true, active = false, exit_node = false,
    exit_node_option = false, relay = "", direct = "",
  }
end

local function status(peers?: {Tailscale.Peer}): Tailscale.Status
  local default: {Tailscale.Peer} = {
    peer("db1", 9, { "100.64.0.3", "fd7a:115c:a1e0:0:0:0:0:3" }, { "tag:db", "tag:prod" }),
    peer("db2", 9, { "100.64.0.4" }, { "tag:db" }),
    peer("laptop", 42, { "100.64.0.2" }, {}),
    peer("web", 42, { "100.64.0.5" }, { "tag:web" }),
    peer("guest", 7, { "100.64.0.6" }, {}),
  }
  return {
    version = "1.90.0", backend_state = "Running", addresses = { "100.64.0.1" }, health = {},
    tailnet = "example.com", magic_dns_suffix = "tail1234.ts.net", magic_dns = true, cert_domains = {},
    self = peer("box", 42, { "100.64.0.1" }, { "tag:db" }),
    peers = peers or default,
    users = {
      [42] = { id = 42, login_name = "Will@Example.com", display_name = "Will" },
      [9] = { id = 9, login_name = "tagged-devices", display_name = "Tagged Devices" },
      [7] = { id = 7, login_name = "guest@example.org", display_name = "Guest" },
    },
  }
--- The tailnet target `text` reads to; fails the test where it is none.
local function tailnet_of(text: string): Grant.Tailnet
local function test_a_tailnet_target_reads_its_kind_name_and_port()
local function test_a_policy_holds_tailnet_targets()
local function test_targets_resolve_to_the_addresses_of_the_peers_they_name()
local function test_a_daemon_that_is_not_there_fails_the_start(tmp: string)
local function test_an_address_outside_the_tailnet_is_never_granted()
local function test_a_host_named_tag_is_still_a_name()
--- `run` asks it, at the socket path it is given.
local function with_daemon(tmp: string, body: string, run: function(socket: string))
  local Array = require("cosmic.array")
  local Net = require("cosmic.net")
  local Server = require("cosmic.http.server")
local function test_a_policy_resolves_through_the_daemon_and_refuses_a_target_of_no_peer(tmp: string)
local function test_a_daemon_that_cannot_be_asked_keeps_the_cause(tmp: string)
local function test_a_node_that_is_not_running_fails_the_start(tmp: string)
local function test_a_tailnet_target_with_no_client_fails_the_start()
