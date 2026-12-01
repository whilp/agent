--- What the tests of `cosmic agent serve`'s page share: a page over a fake session ([`Testing.fixture`]), a library
--- of two kept sessions, and requests as the page's browser sends them.

local Json = require("cosmic.json")
local Serve = require("cmd.cosmic.agent.web.serve")
local type Events = require("cmd.cosmic.agent.web.events")
local type Sessions = require("cosmic.agent.sessions")
local type Stream = require("cosmic.stream")
local Web = require("cosmic.web")
local type Assets = require("cosmic.web.assets")
local type Failure = require("cosmic.failure")
local type Tailscale = require("cosmic.tailscale")

local record Testing
  --- A page over a fake session: the lines sent to it are kept in `sent`.
  record Fixture
    built: Serve.Built
    sent: mut {string}
    --- Makes the session refuse every later line.
    hang_up: function()
  end
  --- The token the page's URL holds, and the page's own origin.
  TOKEN: string
  ORIGIN: string
  --- Two kept sessions: 4 holds a call and its result, and every other id is missing.
  LIBRARY: Serve.Library
  --- The socket a test's tailnet server is reached at.
  SOCKET: string
  --- Whether the libraries here fail every read, as a store that cannot be opened.
  mut down: boolean
  --- This node itself, as whois names it.
  OWN: Tailscale.WhoIs
  --- A page over a fake session, of `library` (else [`Testing.LIBRARY`]) and the options given.
  fixture: function(library?: Serve.Library, origin?: string, changed?: function(), login?: string, sid?: string, assets?: Assets.Source, events?: Events.Store, restart?: function(tool?: string): string?, string): Testing.Fixture
  --- Headers as a browser at the page sends them.
  headers: function(more?: {string: string}): {string: string}
  --- A GET as the page's browser sends it.
  get: function(client: Web.TestClient, path: string, opts?: Web.TestOptions): Web.TestResponse
  --- Where a response sends the page: htmx's HX-Location (a move in place, to a session's page), its HX-Redirect, or
  --- nil. A move in place swaps the page's #view.
  moved_to: function(res: Web.TestResponse): string?
  --- Signs the client in with the token, as the printed URL does.
  signed_in: function(client: Web.TestClient)
  --- Stops the root session's turn as the page's Stop does: 204 where it was sent on.
  stop: function(client: Web.TestClient, given?: {string: string}): Web.TestResponse
  --- A library whose settings are kept in a table, as the file keeps them.
  keeping: function(store: mut {string: string}): Serve.Library
  --- Runs /connect with `arg`, as the line does from the page.
  connecting: function(client: Web.TestClient, what: string, given?: {string: string}): Web.TestResponse
  --- What htmx posts from the page: a form, with the page's header and Origin.
  ui_post: function(client: Web.TestClient, path: string, form: {string: string}, given?: {string: string}): Web.TestResponse
  --- Reads `/ui/events` until `count` events of the page's own have come.
  ui_wrote: function(body: Stream.Reader, count: integer): string
end

Testing.TOKEN = "secret-token"
Testing.ORIGIN = "http://127.0.0.1:8765"
Testing.down = false

--- Why a library that is down fails.
local DOWN <const> = "the store cannot be opened"

--- Two kept sessions: 4 holds a call and its result, and every other id is missing.
Testing.LIBRARY = {
  list = function(): {Sessions.Summary}?, string
    if Testing.down then return nil, DOWN end
    return { { id = 4, started = "2026-11-28 18:00:00", model = "m", messages = 3, first = "hi", cost = 0.5, context = 9 },
      { id = 2, started = "2026-11-27 10:00:00", model = "m", messages = 1, first = "<b>x</b>", cost = 0, context = 1 } }, ""
  end,
  load = function(id: integer): Sessions.Loaded?, string
    if id ~= 4 then return nil, "no session " .. tostring(id) end
    return { model = "m", restarts = 0, ended = false, messages = {
      { role = "user", content = "hi" },
      { role = "assistant", content = { { type = "text", text = "**ok** <b>" },
        { type = "tool_use", id = "t1", name = "run", input = { code = "1" } } } },
      { role = "user", content = { { type = "tool_result", tool_use_id = "t1", content = "1" } } },
    } }, ""
  end,
  settings = function(): {string: boolean}?, string
    if Testing.down then return nil, DOWN end
    return {}, ""
  end,
  set = function(_name: string, _value?: string): boolean, string
    if Testing.down then return false, DOWN end
    return true, ""
  end,
  models = function(): {Json.Value}?, string
    if Testing.down then return nil, DOWN end
    return { { id = "openai/gpt-5", name = "GPT-5" } }, ""
  end,
}

--- The socket a test's tailnet server is reached at.
Testing.SOCKET = "/run/user/1000/cosmic.sock"

--- This node itself, as whois names it: any process here, the serve proxy too, connects from its address.
Testing.OWN = {
  node = { id = 1, stable_id = "nSELF", name = "box.tail1234.ts.net", host_name = "box", os = "linux",
    user_id = 42, addresses = { "100.64.0.1" }, tags = {} },
  user = { id = 42, login_name = "me@example.com", display_name = "Me" },
  tagged = false,
  caps = {},
  own = true,
}

function Testing.fixture(library?: Serve.Library, origin?: string, changed?: function(), login?: string, sid?: string, assets?: Assets.Source,
                         events?: Events.Store, restart?: function(tool?: string): string?, string): Testing.Fixture
  local sent: mut {string} = {}
  local open = true
  local built = Serve.build{
    token = Testing.TOKEN,
    port = 8765,
    library = library or Testing.LIBRARY,
    origin = origin,
    changed = changed,
    logins = if login ~= nil then { login } else nil end,
    sid = sid,
    assets = assets,
    events = events,
    restart = restart,
    socket = if login ~= nil then Testing.SOCKET else nil end,
    whois = function(address: string): (Tailscale.WhoIs | false) | (nil, Failure)
      if address == "100.64.0.1" then return Testing.OWN end
      return false
    end,
    send = function(line: string): boolean, string
      if not open then return false, "gone" end
      sent[#sent + 1] = line
      return true, ""
    end,
  }
  return { built = built, sent = sent, hang_up = function() open = false end }
end

--- Headers as a browser at the page sends them.
function Testing.headers(more?: {string: string}): {string: string}
  local all: mut {string: string} = { host = "127.0.0.1:8765" }
  for name, value in pairs(more or {}) do
    all[name] = value
  end
  return all
end

function Testing.get(client: Web.TestClient, path: string, opts?: Web.TestOptions): Web.TestResponse
  local given = opts or {}
  return client:get(path, { query = given.query, stream = given.stream, headers = Testing.headers(given.headers) })
end

--- Where a response sends the page: htmx's HX-Location (a move in place, to a session's page), its HX-Redirect, or
--- nil. A move in place swaps the page's #view.
function Testing.moved_to(res: Web.TestResponse): string?
  local location = res.headers["hx-location"]
  if location == nil then return res.headers["hx-redirect"] end
  local spec, _ = Json.decode_object(location)
  if spec == nil or spec["target"] ~= "#view" or spec["select"] ~= "#view" or spec["swap"] ~= "outerHTML" then
    return nil
  end
  local path = spec["path"]
  if path is string then return path end
  return nil
end

function Testing.signed_in(client: Web.TestClient)
  local res = Testing.get(client, "/login", { query = { token = Testing.TOKEN } })
  assert(res.status == 303 and res.headers["location"] == "/", tostring(res.status))
end

--- Stops the root session's turn as the page's Stop does: 204 where it was sent on.
function Testing.stop(client: Web.TestClient, given?: {string: string}): Web.TestResponse
  return client:post("/ui/stop", { form = {}, headers = Testing.headers(given or { ["x-agent-ui"] = "1", origin = Testing.ORIGIN }) })
end

--- A library whose settings are kept in a table, as the file keeps them.
function Testing.keeping(store: mut {string: string}): Serve.Library
  return {
    list = Testing.LIBRARY.list,
    load = Testing.LIBRARY.load,
    value = function(name: string): string? return store[name] end,
    settings = function(): {string: boolean}?, string
      if Testing.down then return nil, DOWN end
      local set: mut {string: boolean} = {}
      for name in pairs(store) do
        set[name] = true
      end
      return set, ""
    end,
    set = function(name: string, value?: string): boolean, string
      if value == "" then return false, "a setting is not empty" end
      if value == nil then store[name] = nil else store[name] = value end
      return true, ""
    end,
  }
end

--- Runs /connect with `arg`, as the line does from the page.
function Testing.connecting(client: Web.TestClient, what: string, given?: {string: string}): Web.TestResponse
  return client:post("/ui/do", { form = { cmd = "connect", arg = what }, headers = Testing.headers(given or { ["x-agent-ui"] = "1", origin = Testing.ORIGIN }) })
end

--- What htmx posts from the page: a form, with the page's header and Origin.
function Testing.ui_post(client: Web.TestClient, path: string, form: {string: string}, given?: {string: string}): Web.TestResponse
  return client:post(path, { form = form, headers = Testing.headers(given or { ["x-agent-ui"] = "1", origin = Testing.ORIGIN }) })
end

--- Reads `/ui/events` until `count` events of the page's own have come.
function Testing.ui_wrote(body: Stream.Reader, count: integer): string
  local text = ""
  local function seen(): integer
    local n = 0
    for _ in text:gmatch("\n\n") do
      n = n + 1
    end
    return n
  end
  while seen() < count do
    local chunk, why = body:read()
    assert(chunk is string, tostring(why))
    text = text .. chunk
  end
  return text
end

return Testing
