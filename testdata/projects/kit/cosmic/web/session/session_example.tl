--- Worked examples for [`cosmic.web.session`], shown by `cosmic docs` under
--- the symbol each one demonstrates and run by `cosmic test` like any other
--- test.

local Clock = require("cosmic.clock")
local Secret = require("cosmic.web.secret")
local Session = require("cosmic.web.session")
local SessionCookie = require("cosmic.web.session.cookie")
local SessionSqlite = require("cosmic.web.session.sqlite")
local Sqlite = require("cosmic.sqlite")
local Web = require("cosmic.web")

local Example = {} -- checked: literal_needs_type

--- A visit counter in a signed cookie. A request that only reads the
--- session sends no cookie; one that changes it sends one.
function Example.middleware()
  local app = Web.app{
    routes = {
      Web.get("/", function(req: Web.Request): Web.Response
        local session = Session.of(req)
        local visits = (session:get_integer("visits") or 0) + 1
        session:set("visits", visits)
        return Web.text("visit " .. tostring(visits))
      end),
    },
    middleware = { Session.middleware{ store = SessionCookie.store{ keys = { Secret.generate() } } } },
  }
  local client = Web.test_client(app)
  -- A browser on an https page: the session cookie is Secure.
  client.scheme = "https"
  client:get("/")
  local second = client:get("/")
  print(second:text(), second.headers["vary"])
  assert(second:text() == "visit 2" and second.headers["vary"] == "Cookie")
end

--- A flash message after a redirect, shown once.
function Example.flash()
  local app = Web.app{
