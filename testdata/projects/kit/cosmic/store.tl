--- The databases `require` reads its modules from, for test and build
--- tooling: attach a project's database, and read a module's compiled
--- bytes, its source, its imports, or the binary's own tables. An
--- ordinary program has no use for it.

-- The raw module behind this one lives under `cosmic.internal.`, a
-- reserved namespace that never satisfies an ordinary `require` for
-- any caller: `require` caches a result under the name it was asked
-- for, and a value that must be checked on every access can never be
-- that cached value, or the first caller's access would decide for
-- every caller after it. The searcher hands it here directly instead,
-- as the second argument `require` always passes a loader -- present
-- only because this module was itself loaded, trusted, from the
-- binary's own tree. Boot mode, before any such check exists, falls
-- back to requiring it by name, which only boot's own preload resolves.

local type raw_store = require("cosmic.internal.store")
local Array = require("cosmic.array")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Sqlite = require("cosmic.sqlite")
local layout = require("cosmic.internal.artifact_layout")

local extra: any = select(2, ...) -- checked: any_use
local store: raw_store
if type(extra) == "table" then
  store = extra as raw_store -- checked: cast_refused
else
  store = require("cosmic.internal.store")
end

local record Store
  --- How [`Store.closure`] follows requires.
  record ClosureOptions
    --- Follows the requires a module makes only to name types
    --- (`local type t = require("x")`, which Teal erases) as well. Off by
    --- default: a program that runs never loads such a module.
    types?: boolean
  end
    error("store: attach: the database's bytecode is loaded unchecked; " ..
        error("meta " .. key .. " is withheld from this test's store: a module that reads it " ..
--- it through, in search order.
local function borrowed(): {Sqlite.Handle}
