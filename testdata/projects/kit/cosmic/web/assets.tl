--- Where a web program's static files come from: embedded in the
--- executable (the files under the project's `static/`), read from a
--- directory (development), or held in memory (tests, generated files).
--- [`cosmic.web.static`] serves any of them; a handler may read a bundled file
--- through one too (a favicon, a font to embed in a PDF).
---
---     local Assets = require("cosmic.web.assets")
---
---     local source = Assets.memory({ ["css/app.css"] = "body{margin:0}" })
---     local asset = assert(source:get("css/app.css"))
---     assert(asset.type == "text/css; charset=utf-8")
---     assert(asset.etag == '"' .. asset.sha256:sub(1, 32) .. '"')
--- @public

local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Mime = require("cosmic.mime")
local Sqlite = require("cosmic.sqlite")
local Store = require("cosmic.store")
local source_run = require("cosmic.internal.source_run")

local record Assets
  --- An algorithm an [`Assets.Asset`]'s `integrity` can name.
  enum Algorithm
    "sha256"
    "sha384"
    "sha512"
  end

  --- One file of a source, immutable once returned: `data` is the bytes
  --- whatever mode the source reads in.
  record Asset
    --- The path under the source's root, "css/app.css": no leading
    --- slash, and no empty, "." or ".." component.
    path: string
    --- The bytes.
    data: string
    --- The size of `data`.
    size: integer
local MAX_BYTES <const> = 16 * 1024 * 1024
--- with no empty, "." or ".." component, and no backslash or NUL.
local function path_refusal(path: any): string?
--- The digest of `data` as an SRI value: "<algorithm>-<base64>".
local function integrity_of(data: string, algorithm: Assets.Algorithm): string
--- them (the type by `path` otherwise).
local function make(path: string, data: string, known: Known): Assets.Asset
--- A miss: nil and a reason naming `path`.
local function miss(path: any, why: string): nil, string
    if why ~= nil then error(("web: assets: memory: %q: %s"):format(tostring(path), why), 2) end
        error(("web: assets: memory: %q: %s"):format(path, tostring(trouble)), 2)
        error(("web: assets: memory: %q: %s"):format(path, tostring(trouble)), 2)
