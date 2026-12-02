--- A git repository read and written in place, with no `git` program
--- and no libgit2: the object store (loose objects and packs, deltas
--- resolved), refs (loose and packed), the index, and enough of the
--- write side to stage files and commit them, as `git add` and
--- `git commit` do.
---
---     local Git = require("cosmic.git")
---     local repo = assert(Git.open("."))
---     assert(repo:add({"README.md"}))
---     local oid = assert(repo:commit({ message = "Say hello" }))
---
--- What it refuses rather than gets wrong: SHA-256 repositories, the
--- reftable ref store, a split or sparse index, and any repository
--- extension it does not know. Every object it reads is hashed and
--- checked against the name it was asked for. `push` sends commits to
--- a remote over smart HTTP, as `git push` does; fetch, merge and
--- checkout are not here.

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Compress = require("cosmic.compress")
local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Merge = require("cosmic.merge")
local sys = require("cosmic.sys")
local sums = require("cosmic.internal.compress")

local record Git
  --- What an object is.
  enum Kind
    "commit"
    "tree"
    "blob"
    "tag"
  end

  --- One object of the store, as its bytes: what `git cat-file -p`
  --- shows for a blob.
