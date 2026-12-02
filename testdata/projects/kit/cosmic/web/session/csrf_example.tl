--- Worked examples for [`cosmic.web.csrf`] (here, where the session's stores
--- can be required), shown by `cosmic docs` under the
--- symbol each one demonstrates and run by `cosmic test` like any other test.

local Csrf = require("cosmic.web.csrf")
local Html = require("cosmic.html")
local Secret = require("cosmic.web.secret")
local Session = require("cosmic.web.session")
local SessionCookie = require("cosmic.web.session.cookie")
local Web = require("cosmic.web")

local Example = {} -- checked: literal_needs_type

--- An app with a page that carries the token and a form that returns it.
local function page_and_form(): Web.TestClient
  local app = Web.app{
    middleware = { Session.middleware{ store = SessionCookie.store{ keys = { Secret.generate() } } }, Csrf.middleware() },
    routes = {
      Web.get("/form", function(req: Web.Request): Web.Response
        return Web.text(Csrf.token(req))
      end),
      Web.post("/save", function(_req: Web.Request): Web.Response
        return Web.text("saved")
      end),
    },
  }
  local client = Web.test_client(app)
  -- A browser on an https page: the session cookie is Secure.
  client.scheme = "https"
  return client
end

--- A page renders `Csrf.token(req)`; the form or an htmx request sends it
--- back in the `csrf_token` field or the `X-CSRF-Token` header.
function Example.token()
  local client = page_and_form()
  local token = client:get("/form").body
  local with = client:post("/save", { form = { [Csrf.FIELD] = token } })
  local without = client:post("/save", { form = {} })
  print(with.status, without.status)
