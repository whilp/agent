--- How `cosmic agent serve` is reached ([`cmd.cosmic.agent.web.access`]): the plan its flags and tailscaled make, and
--- who the tailnet signs in.

local Access = require("cmd.cosmic.agent.web.access")
local Net = require("cosmic.net")
local Test = require("cosmic.test")
local Web = require("cosmic.web")
local type Tailscale = require("cosmic.tailscale")

Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }
local Testing = require("cmd.cosmic.agent.web.testing")

local NODE: Access.Node = { domain = "box.tail1234.ts.net", owner = "me@example.com" }

local function up(): Access.Node?, string return NODE, "" end
local function down(): Access.Node?, string
  return nil, "tailscaled cannot be reached: no socket"
end
local function tagged(): Access.Node?, string return { domain = "box.tail1234.ts.net" }, "" end

local function test_the_default_is_the_loopback_with_no_logins()
  local plan = assert(Access.plan({}, down))
  assert(plan.reach == "local" and plan.bind == "127.0.0.1" and #plan.logins == 0 and not plan.tailnet)
  assert(plan.note == "")
end

local function test_a_running_node_is_named_and_not_used()
  local plan = assert(Access.plan({}, up))
  assert(plan.reach == "local" and not plan.tailnet)
  assert(plan.note:find("--reach tailnet serves this page at https://box.tail1234.ts.net", 1, true) ~= nil, plan.note)
end

local function test_a_bind_beyond_the_loopback_warns()
  local plan = assert(Access.plan({ bind = "0.0.0.0" }, up))
  assert(plan.bind == "0.0.0.0" and plan.note:find("plain http", 1, true) ~= nil, plan.note)
end

local function test_tailnet_takes_the_nodes_name_and_owner()
  local plan = assert(Access.plan({ reach = "tailnet" }, up))
  assert(plan.tailnet and plan.origin == "https://box.tail1234.ts.net")
  assert(#plan.logins == 1 and plan.logins[1] == "me@example.com")
  local named = assert(Access.plan({ reach = "tailnet", login = "a@example.com, b@example.com" }, up))
  assert(#named.logins == 2 and named.logins[2] == "b@example.com")
end

local function test_tailnet_refuses_what_it_cannot_do()
  local _, why = Access.plan({ reach = "tailnet" }, down)
  assert(why:find("cannot be reached", 1, true) ~= nil, why)
  _, why = Access.plan({ reach = "tailnet" }, tagged)
  assert(why:find("--login", 1, true) ~= nil, why)
  assert(Access.plan({ reach = "tailnet", login = "me@example.com" }, tagged) ~= nil)
  _, why = Access.plan({ reach = "tailnet" }, function(): Access.Node?, string return {}, "" end)
  assert(why:find("HTTPS", 1, true) ~= nil, why)
  _, why = Access.plan({ reach = "tailnet", socket = "/run/x.sock" }, up)
  assert(why:find("--reach proxy --socket", 1, true) ~= nil, why)
end

local function test_a_login_needs_a_socket_tailscaled_alone_reaches()
  local _, why = Access.plan({ login = "me@example.com" }, up)
  assert(why:find("--login", 1, true) ~= nil, why)
  _, why = Access.plan({ reach = "proxy", origin = "https://pi.example.com", login = "me@example.com" }, up)
  assert(why:find("--socket", 1, true) ~= nil, why)
  -- A Serve filed by hand, as before --reach: a socket, a login and an origin.
  local plan = assert(Access.plan({ socket = "/run/c.sock", origin = "https://pi.example.ts.net", login = "me@example.com" }, up))
  assert(plan.reach == "proxy" and plan.socket == "/run/c.sock" and plan.logins[1] == "me@example.com")
end

local function test_plain_http_beyond_the_machine_is_refused()
  local _, why = Access.plan({ reach = "proxy", origin = "http://pi.lan:8765" }, up)
  assert(why:find("clear text", 1, true) ~= nil, why)
  assert(Access.plan({ reach = "proxy", origin = "http://localhost:9000" }, up) ~= nil)
  _, why = Access.plan({ reach = "proxy" }, up)
  assert(why:find("--origin", 1, true) ~= nil, why)
  _, why = Access.plan({ origin = "https://pi.example.com", reach = "local" }, up)
  assert(why:find("--reach proxy", 1, true) ~= nil, why)
  _, why = Access.plan({ reach = "everywhere" }, up)
  assert(why:find("local, proxy or tailnet", 1, true) ~= nil, why)
end

--- A node's status, as tailscaled lists it, in `state`, with `tags`.
local function status_of(state: string, tags: {string}): Tailscale.Status
  local own: Tailscale.Peer = { id = "nSELF", host_name = "box", dns_name = "box.tail1234.ts.net.", os = "linux",
    user_id = 42, addresses = { "100.64.0.1" }, tags = tags, online = true, active = false, exit_node = false,
    exit_node_option = false, relay = "", direct = "" }
  return { version = "1.90.0", backend_state = state, self = own, addresses = { "100.64.0.1" },
    health = {}, tailnet = "example.com", magic_dns_suffix = "tail1234.ts.net", magic_dns = true,
    cert_domains = { "box.tail1234.ts.net" }, peers = {},
    users = { [42] = { id = 42, login_name = "me@example.com", display_name = "Me" } } }
end

local function test_the_node_is_read_from_its_status()
  local node = assert(Access.node_of(status_of("Running", {})))
  assert(node.domain == "box.tail1234.ts.net" and node.owner == "me@example.com")
  assert(assert(Access.node_of(status_of("Running", { "tag:server" }))).owner == nil)
  local none, why = Access.node_of(status_of("NeedsLogin", {}))
  assert(none == nil and why:find("NeedsLogin", 1, true) ~= nil)
end

local function test_any_of_the_logins_at_serves_own_socket_signs_in()
  local fx = Testing.fixture(nil, "https://box.tail1234.ts.net", nil, "me@example.com")
  -- The socket Web.serve filed with tailscaled (`--reach tailnet`), not the one `socket` names.
  local own = "/tmp/cosmic-serve-x/s"
  fx.built.app.serve_socket = own
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    client.scheme = "https"
    local function status(who: string, at: string): integer
      return client:get("/version", { peer = Net.unix(""), listener = Net.unix(at),
        headers = { host = "box.tail1234.ts.net", ["tailscale-user-login"] = who } }).status
    end
    assert(status("me@example.com", own) == 200)
    assert(status("someone@example.com", own) == 401)
    assert(status("me@example.com", Testing.SOCKET) == 200)
    assert(status("me@example.com", "/run/other.sock") == 401)
  end)
end

local function test_the_url_is_at_the_origin_or_the_loopback()
  assert(Access.url(nil, 8765, "t") == "http://127.0.0.1:8765/login?token=t")
  assert(Access.url("https://box.tail1234.ts.net", 8765, "t") == "https://box.tail1234.ts.net/login?token=t")
end
