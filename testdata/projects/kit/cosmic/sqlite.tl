--- SQLite, typed: cosmic's embedded SQL database, a `db` in one file or in
--- memory, with no server and nothing to install.
---
--- Values keep their type: text and bytes are different, and a parameter
--- is bound by naming what it is. A handle's methods give the shapes a
--- caller wants: a query that yields rows, all at once (`db:rows`) or
--- one at a time (`db:query`), a statement run once (`db:run`), and a
--- transaction that rolls back when the work inside it fails
--- (`db:transact`); each returns nil and a [`Failure`] when
--- SQLite refuses.
---
--- Parameters are a list of values, one per `?N`, in order; a result
--- row is read a column at a time by the type the caller expects, from
--- 1:
---
---     local db = assert(Sqlite.open("notes.db", { writable = true }))
---     assert(db:exec("CREATE TABLE IF NOT EXISTS t (id INTEGER PRIMARY KEY, body TEXT)"))
---     assert(db:run("INSERT INTO t (body) VALUES (?1)", { "hi" }))
---     local rows = assert(db:rows("SELECT id, body FROM t WHERE id = ?1",
---       { db:last_insert_rowid() }))
---     print(rows[1]:integer(1), rows[1]:text(2)) -- 1  hi
---
--- An integer, a float, a string (as text) and a boolean (as 1 or 0) bind
--- as themselves; `Sqlite.blob(b)` binds bytes as a blob and [`Sqlite.NULL`]
--- binds NULL ([`Sqlite.Param`]). A [`Sqlite.Row`] is not a list:
--- `row:text(2)`, `row:integer(2)`, `row:number(2)` and `row:blob(2)` return
--- column 2 when it holds that type, and raise when it does not;
--- [`Handle.map`] turns each row into a record of such reads.
---
--- To query a database file from the shell, `cosmic sql --db notes.db
--- '<statement>'` runs one read-only statement; no `sqlite3` binary or
--- other language is needed.
---
--- To copy tables between database files, open the target writable and
--- `ATTACH` the other file; [the SQL guide](doc/guides/sql.md) has the
--- sections "copying tables between files" and "prepared statements".
--- `cosmic sql` cannot attach.
---
--- SQLite's JSON functions read JSON5 always, and in cosmic's copy `#`
--- line comments too, as `cosmic.json` does given `hash_comments`: a
local type raw_sqlite = require("cosmic.internal.sqlite")
local sqlite = require("cosmic.internal.sqlite")
local Failure = require("cosmic.failure")
local sys = require("cosmic.sys")
local Waits = require("cosmic.internal.waits")
-- TODO: once the grammar lets a record carry an array part and an interface, or a stored row is a class, delete
--- What a cell of kind `kind` is called in a failure.
local function described(kind: Kind): string
--- The kind a row stored for a cell.
local function kind_of(stored: any): Kind
--- `index` is a position the row has a column at.
local function cell_at(row: Stored, index: integer, name: string): Kind, any
    error("sqlite: row:" .. name .. "(" .. tostring(index) .. "): the row has " .. tostring(count) ..
--- it.
local function mismatch(name: string, index: integer, kind: Kind, wants: string): string
