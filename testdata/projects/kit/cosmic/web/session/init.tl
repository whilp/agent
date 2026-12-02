--- Sessions for [`cosmic.web`]: a small JSON object kept for a browser
--- between requests, behind one interface and two stores, the signed
--- cookie of [`cosmic.web.session.cookie`] and the SQLite table of
--- [`cosmic.web.session.sqlite`].
---
---     local app = Web.app{
---       routes = {
---         Web.post("/login", function(req: Web.Request): Web.Response
---           local session = Session.of(req)
---           session:regenerate()
---           session:set("user", "ada")
---           session:flash("success", "Signed in")
---           return Web.redirect("/")
---         end),
---       },
---       middleware = {
---         Session.middleware{
---           store = SessionCookie.store{ keys = assert(Secret.keys_from_env("SESSION_KEYS")) },
---         },
---       },
---     }
---
--- The middleware is lazy: a request that never touches the session reads
--- no cookie, queries nothing and sends no `Set-Cookie` and no `Vary`. A
--- request that reads it gets `Vary: Cookie` (and `Cache-Control: private`
--- unless the response sets its own); one that changes it gets a
--- `Set-Cookie`, and one that only reads gets none. A tampered, expired or
--- unknown cookie is an anonymous session, never an error, and is expired
--- on the way out. A handler that raises, which the app has turned into a 500
--- by the time the middleware sees it, saves nothing; a 4xx keeps what the
--- handler changed, as a handler may flash and return 422 on purpose.
---
--- Values are [`Json.Value`]s, so the checker refuses any other at the call;
--- `set` still raises for one that nests too deep, is not UTF-8 or holds a NaN
--- or an infinity, so the trace is the handler's. A [`Json.null`] kept in the session
--- reads back as [`Json.null`] from either store. A nested table that `get`
--- returns is the session's own: change it, then `set` it again, or the
--- change is not saved. Two requests that change the session at once (htmx
--- loading three fragments) race: the signed cookie keeps whichever
--- response the browser applied last, the SQLite store merges the keys each
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Cookies = require("cosmic.web.cookies")
local Json = require("cosmic.json")
local Request = require("cosmic.web.request")
local Response = require("cosmic.web.response")
local Types = require("cosmic.web.types")
