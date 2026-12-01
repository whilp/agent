--- Who may use the page of `cosmic agent serve`, and how the page is reached.
---
--- Sign-in: whoever holds the token of the URL that serve prints may log in.
--- `/login?token=...` swaps the token for a cookie of this server (HttpOnly,
--- SameSite=Strict, Secure where the public origin is https), and every other
--- path needs that cookie, but the login, the manifest and the icons, which a
--- browser fetches without it. Where the server takes tailnet logins, a request
--- that tailscaled's Serve passes on at a unix socket, naming one of them in its
--- `Tailscale-User-Login` header, is signed in with no token. The header is read
--- at the socket alone: over the port any local process could send it.
---
--- Reach ([`Access.plan`]): how the page is reached, from serve's flags and what
--- the machine's tailscaled says.
---
--- - `local` (the default): the port of 127.0.0.1, plain HTTP, with the token.
---   Where tailscaled runs a node, serve says how `--reach tailnet` would serve
---   it, and does no more.
--- - `proxy`: behind a proxy you run (Caddy, an ssh tunnel, a Serve filed by
---   hand), at `--origin`, which is https unless it is this machine's loopback,
---   so the cookie never crosses a network in clear text.
--- - `tailnet`: serve files tailscaled's Serve itself, at a private socket, for
---   the node's name over HTTPS, and takes it down when it stops. The node
---   owner's login (or `--login`'s) signs in with no token; the token works too,
---   at the loopback port.
--- @public

local Cookies = require("cosmic.web.cookies")
local Hash = require("cosmic.hash")
local Net = require("cosmic.net")
local Url = require("cosmic.url")
local Web = require("cosmic.web")
local type Server = require("cmd.cosmic.agent.web.server")
local type Tailscale = require("cosmic.tailscale")

local record Access
  --- How the page is reached: see the module's description.
  enum Reach
    "local"
    "proxy"
    "tailnet"
  end

  --- What [`Access.plan`] takes: serve's flags, as given.
  record Given
    --- `--reach`; nil for the default.
    reach?: string
    --- `--origin`, as [`Serve.origin`] normalised it.
    origin?: string
    --- `--bind`.
    bind?: string
    --- `--socket`.
    socket?: string
    --- `--login`: one login, or several split by commas.
    login?: string
  end

  --- What the machine's tailscaled says, for [`Access.plan`].
  record Node
    --- The node's first certificate name (`box.tail1234.ts.net`), nil where HTTPS is off.
    domain?: string
    --- The login of the user that owns the node; nil for a tagged node, which no user owns.
    owner?: string
  end

  --- How serve reaches the page and who signs in with no token, as [`Access.plan`] made it.
  record Plan
    --- How the page is reached.
    reach: Reach
    --- The origin the browser opens, where it is not the loopback.
    origin?: string
    --- The address the port is bound at.
    bind: string
    --- A unix socket a Serve filed outside serve passes requests to, served in place of the port.
    socket?: string
    --- The tailnet logins signed in with no token; empty for none.
    logins: {string}
    --- Whether serve files tailscaled's Serve itself (`tailnet`).
    tailnet: boolean
    --- A line to say at the start (a warning, or how to reach the tailnet), "" for none.
    note: string
  end

  --- Asks tailscaled about this node: nil and why where it cannot be asked or the node is not running.
  type Probe = function(): Node?, string
end

--- The paths a request without the cookie may have: the login, and the
--- manifest and icons, which a browser fetches without credentials.
local OPEN <const>: {string: boolean} = { ["/login"] = true, ["/manifest.webmanifest"] = true, ["/icon.svg"] = true,
  ["/icon-192.png"] = true, ["/icon-512.png"] = true, ["/icon-maskable.png"] = true }

--- Whether `address` (a host, a bind address) is this machine's loopback.
local function loopback(address: string): boolean
  if address == "localhost" then return true end
  local host = address:match("^%[(.*)%]$") or address
  return Net.is_loopback(host)
end

--- The logins of `--login`: split by commas, blanks left out.
function Access.logins(text?: string): {string}
  local out: mut {string} = {}
  for one in (text or ""):gmatch("[^,]+") do
    local trimmed = assert(one:match("^%s*(.-)%s*$"))
    if trimmed ~= "" then out[#out + 1] = trimmed end
  end
  return out
end

--- How the page is reached, from serve's flags and, where it is asked, tailscaled: a plan, or nil and why the
--- flags do not go together. `probe` is asked in `tailnet` (where it must answer) and in `local` (for the note).
function Access.plan(given: Access.Given, probe: Access.Probe): Access.Plan?, string
  local logins = Access.logins(given.login)
  local reach = given.reach
  if reach == nil then
    -- Before --reach, a socket with a login was the tailnet behind a Serve filed by hand: it still is, as a proxy.
    reach = if given.socket ~= nil or given.origin ~= nil then "proxy" else "local" end
  end
  if reach ~= "local" and reach ~= "proxy" and reach ~= "tailnet" then
    return nil, "--reach is local, proxy or tailnet, not " .. reach
  end
  if given.bind ~= nil and given.socket ~= nil then
    return nil, "--bind is for the port, and --socket takes its place"
  end
  if #logins > 0 and reach ~= "tailnet" and given.socket == nil then
    -- Over a port, any local process could send the header that names the login.
    return nil, "--login takes --reach tailnet, or --socket: only a socket that tailscaled alone reaches makes its header true"
  end
  local origin = given.origin
  local origin_host: string? = nil
  if origin ~= nil then
    local parts = assert(Url.parse(origin))
    origin_host = parts.host
    if parts.scheme ~= "https" and not loopback(parts.host) then
      return nil, "--origin " .. origin .. " is plain http beyond this machine: the sign-in cookie would cross the network in clear text; put https in front"
    end
  end
  local bind = given.bind or "127.0.0.1"
  if reach == "local" then
    if origin ~= nil and not loopback(assert(origin_host)) then
      return nil, "--origin names another machine: that is --reach proxy"
    end
    if given.socket ~= nil then return nil, "--socket is for --reach proxy" end
    local note = ""
    if not loopback(bind) then
      -- A container whose port the host publishes on its own loopback reaches the page at the host's 127.0.0.1.
      note = "serve: the port is bound at " .. bind .. " over plain http: publish it on the host's loopback alone"
    else
      local node, _ = probe()
      if node ~= nil and node.domain ~= nil then
        note = "serve: tailscale is up: --reach tailnet serves this page at https://" .. node.domain
      end
    end
    return { reach = "local", origin = origin, bind = bind, logins = {}, tailnet = false, note = note }, ""
  end
  if reach == "proxy" then
    if origin == nil then
      return nil, "--reach proxy takes --origin, the https address the proxy serves the page at"
    end
    if #logins > 0 and given.socket == nil then return nil, "--login takes --socket" end
    return { reach = "proxy", origin = origin, bind = bind, socket = given.socket, logins = logins, tailnet = false, note = "" }, ""
  end
  if given.socket ~= nil then
    return nil, "--reach tailnet files its own socket: a Serve filed by hand is --reach proxy --socket"
  end
  local node, why = probe()
  if node == nil then return nil, "--reach tailnet: " .. why end
  local domain = node.domain
  if domain == nil then
    return nil, "--reach tailnet: the node has no HTTPS name: turn on HTTPS in the tailnet's DNS settings"
  end
  if #logins == 0 then
    local owner = node.owner
    if owner == nil then
      return nil, "--reach tailnet: the node is tagged, so no user owns it: name who signs in with --login"
    end
    logins = { owner }
  end
  return { reach = "tailnet", origin = origin or ("https://" .. domain), bind = bind, logins = logins, tailnet = true,
    note = "" }, ""
end

--- A probe of this machine's tailscaled ([`Tailscale.connect`]): its node's HTTPS name and owner.
function Access.probe(): Access.Node?, string
  local Daemon = require("cosmic.tailscale")
  local client, why = Daemon.connect()
  if client == nil then return nil, "tailscaled cannot be reached: " .. tostring(why) end
  local status, status_why = client:status()
  if status == nil then return nil, "tailscaled cannot be asked: " .. tostring(status_why) end
  return Access.node_of(status)
end

--- What [`Access.plan`] needs of a node's status: nil and why where the node is not running.
function Access.node_of(status: Tailscale.Status): Access.Node?, string
  if status.backend_state ~= "Running" then
    return nil, "the node is not running (" .. status.backend_state .. ")"
  end
  local own = status.self
  local owner: string? = nil
  if own ~= nil and #own.tags == 0 then
    local user = status.users[own.user_id]
    if user ~= nil and user.login_name ~= "" then owner = user.login_name end
  end
  return { domain = status.cert_domains[1], owner = owner }, ""
end

--- Whether a request is signed in: by a tailnet login the server takes, else by the sign-in cookie.
function Access.signed_in(s: Server, req: Web.Request): boolean
  local logins = s.options.logins
  if logins ~= nil and #logins > 0 then
    local who = Web.who(req).tailnet
    if who ~= nil then
      for _, one in ipairs(logins) do
        if Hash.equal(who.login_name, one) then return true end
      end
    end
  end
  local given = Cookies.parse(req:header("cookie"))[s.cookie]
  return given ~= nil and Hash.equal(given, s.sid)
end

--- The middleware that signs requests in, last of the app's: the tailnet's, where the server takes logins, then
--- the guard that answers 401 to a request that is not signed in.
function Access.middleware(s: Server): {Web.Middleware}
  local out: mut {Web.Middleware} = {}
  local options = s.options
  local logins = options.logins
  if logins ~= nil and #logins > 0 then
    -- Who asked, from tailscaled's headers at its socket alone (Serve's own, or `socket`); the port asks nobody.
    local tailnet = Web.tailnet{ socket = options.socket, required = false, whois = options.whois }
    out[#out + 1] = function(inner: Web.Handler): Web.Handler
      local through = tailnet(inner)
      return function(req: Web.Request): Web.Response
        local at = req.raw.listener
        if at ~= nil and at.kind == "unix" then return through(req) end
        return inner(req)
      end
    end
  end
  out[#out + 1] = function(inner: Web.Handler): Web.Handler
    return function(req: Web.Request): Web.Response
      if OPEN[req.path] == true or Access.signed_in(s, req) then return inner(req) end
      return Web.text("this page is for the URL that `cosmic agent serve` printed\n", { status = 401 })
    end
  end
  return out
end

--- The login route: the token of the printed URL for the sign-in cookie.
function Access.routes(s: Server): {Web.Route}
  return {
    Web.get("/login", function(req: Web.Request): Web.Response
      local query, why = req:query()
      if query == nil then return Web.text(tostring(why) .. "\n", { status = 400 }) end
      local given = Url.query_first(query, "token")
      if given == nil or not Hash.equal(given, s.options.token) then
        return Web.text("not the token that `cosmic agent serve` printed\n", { status = 403 })
      end
      local res = Web.redirect("/")
      local ok, trouble = Cookies.set(res, s.cookie, s.sid, { http_only = true, secure = s.secure, same_site = "Strict", path = "/" })
      if not ok then return Web.text(tostring(trouble) .. "\n", { status = 500 }) end
      return res
    end),
  }
end

--- The sign-in URL of the token at `origin` (the loopback's at `port` where nil).
function Access.url(origin: string?, port: integer, token: string): string
  return (origin or ("http://127.0.0.1:" .. tostring(port))) .. "/login?token=" .. token
end

return Access
