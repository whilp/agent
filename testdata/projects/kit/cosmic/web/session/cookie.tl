--- The signed-cookie store of [`cosmic.web.session`]: the whole session
--- travels in the cookie, signed with HMAC-SHA-256, so the server keeps
--- nothing and reads no database.
---
---     local store = SessionCookie.store{ keys = assert(Secret.keys_from_env("SESSION_KEYS")) }
---
--- **The cookie is signed, not encrypted.** Anyone holding it can read
--- what is in it (it is base64url of JSON), so never keep a secret, another
--- user's data or anything the user must not see. A signed cookie cannot be
--- revoked either: logout clears it in the browser, but a copy stays valid
--- until it expires. For sessions that gate authority, use
--- [`cosmic.web.session.sqlite`], or keep a per-user version in the session
--- and compare it with the database. The token's `v` field is the version
--- hook for an encrypted store, which doc/roadmap.md lists.
---
--- The token is `base64url(payload) "." base64url(mac)`, the payload JSON
--- `{v, c = created, e = expires, d = values}`, the MAC over the store's
--- context, the cookie's name and the encoded payload, so a token minted for
--- one cookie is no good as another. The expiry is in the payload and
--- checked here; the cookie's `Max-Age` is advisory. `keys` rotates:
--- `{ new, old }` signs with `new` and verifies with both, and a session
--- read under `old` is signed again under `new` at once.
--- @public

local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Secret = require("cosmic.web.secret")
local String = require("cosmic.string")
local Session = require("cosmic.web.session")

local record SessionCookie
  --- What [`SessionCookie.store`] takes.
  record Options
    --- Newest first: the first signs, all verify. One to five, each
    --- passing [`Secret.check`].
    keys: {string}
    --- The largest token in bytes (3800), so the cookie line stays under a
    --- browser's 4096.
    error("session: the cookie store needs one to five keys", 2)
    if not ok then error(("session: key %d: %s"):format(i, tostring(why)), 2) end

  local function mac(key: string, cookie: string, payload: string): string
