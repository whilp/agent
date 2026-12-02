--- The SQLite store of [`cosmic.web.session`]: the data stays on the
--- server under an unguessable id, which makes a session revocable
--- (logout is real, [`destroy_subject`] ends every session of a user) and
--- keeps its size and its contents from the browser.
---
---     local db = assert(Sqlite.open("app.db", { writable = true }))
---     local store = assert(SessionSqlite.store(db))
---
--- The id is 256 random bits from the system's entropy source
--- ([`Rand.entropy`]), and the cookie holds only it: an unguessable id is
--- the credential, so there is nothing to sign. The table keeps the
--- SHA-256 of the id, so a copy of the database (a backup, an injection)
--- holds no live cookie.
---
--- Each session also has a public id, 96 random bits that are not a
--- credential and that a regeneration keeps, so an app can list the
--- sessions it holds ([`SessionSqlite.list`]) and end one by it
--- ([`SessionSqlite.destroy_id`]) without ever showing a cookie: a page of
--- "your devices" with a label each ([`Handle:label`]) and when and from
--- where each was last seen. Last-seen is noted only with
--- `seen_interval`, at most once per interval for a session, after a
--- request that read or saved it.
---
--- **Sqlite blocks the thread.** A session query runs inside the handler's
--- task and no other connection is served meanwhile. A point lookup or
--- insert on a WAL database is microseconds, which a handler can afford; an
--- fsync on a slow disk, a lock held by another process (`busy_timeout`,
--- 250 ms here, is a blocking sleep of the whole server) or a large delete
--- is where it hurts. So the store reads only by primary key, writes only
--- when a request changed the session, bounds its sweep of expired rows,
--- and wants one handle for the app and, if another process writes the
--- file, the sessions in a file of their own. A save is one transaction
--- that never yields, so it is atomic against the other requests of this
--- process and two requests that change different keys both land.
--- @public

-- TODO: once cosmic.poll or cosmic.web offers a blocking-call offload (a
-- worker thread or a task pool), run the session queries there instead of
-- on the serving thread.

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Rand = require("cosmic.rand")
local Session = require("cosmic.web.session")
local Sqlite = require("cosmic.sqlite")

local function backing(store: Session.Store): Backing
    error("session: not a store made by SessionSqlite.store", 3)

local function hash_of(id: string): Sqlite.Value
--- Whether `token` can be an id this store made.
local function is_id(token: string): boolean
--- Deletes up to `limit` rows that expired at or before `now`.
local function delete_expired(store: Backing, now: integer, limit: integer): (integer) | (nil, Failure)
--- locks the caller's own `BEGIN` took.
local function immediate(db: Sqlite.Handle, work: function(): (true) | (nil, Failure)): (true) | (nil, Failure)
--- A new id.
local function new_id(): (string) | (nil, Failure)
--- A new public id.
local function new_public_id(): (string) | (nil, Failure)
--- The row for `token` that has not expired, or false.
local function find(store: Backing, token: string, now: integer): (Sqlite.Row | false) | (nil, Failure)
