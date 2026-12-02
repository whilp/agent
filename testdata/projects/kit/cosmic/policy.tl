--- A policy as JSON text, read and written: [`PolicyJson.decode`] reads a
--- [`Sandbox.Policy`] strictly -- a key it does not know, a value of the
--- wrong type or a letter outside "rwxcu" is refused, naming the field by
--- its path -- and [`PolicyJson.encode`] writes a merged policy
--- as canonical JSON, the same text for the same policy, with `set_env`'s
--- values as digests. It is apart from [`cosmic.sandbox`], the policy's
--- data and merge, so that a program that only runs a child under a
--- policy does not carry a JSON reader and a schema checker.
---
---     local PolicyJson = require("cosmic.policy")
---
---     local policy = assert(PolicyJson.decode('{"grants":[{"path":"data","letters":"r"}],"setup":{"tmp":true}}'))
---     print(policy.grants[1].path, assert(policy.setup).tmp) -- data  true

local FieldPath = require("cosmic.internal.field_path")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Sandbox = require("cosmic.sandbox")
local Shape = require("cosmic.shape")

local record PolicyJson
end

--- A policy as the text writes it, decoded strictly: the shape fails on
--- the first field in byte order. The text must give a database's digest,
--- which [`Sandbox.Policy`] may leave out: that is checked once the whole
--- shape holds, so a fault of any field is named before a missing digest.
local POLICY <const>: Shape.Typed<Sandbox.Policy> = Shape.record_of("cosmic.sandbox.Policy"):strict()

local DATABASE <const> = FieldPath.field(FieldPath.field(FieldPath.root, "setup"), "database")

--- The policy `json` holds. Strict: a key this module does not know, a
--- value of the wrong type, an `isolate` or a promise it does not name,
--- a profile it has not, and a grant whose `letters` are not in the order
--- of "rwxcu", each once, are refused. The field is named by its path
--- in both cases, a shape that is wrong (`$.limits.open_files: want integer,
--- got string`) or a content that is (`$.grants[0].letters: ...`), arrays
--- counted from 0.
--- A hand-built [`Sandbox.Policy`] is judged by [`Sandbox.union`]
    error("sandbox: encode takes a merged policy: resolve profiles with Sandbox.union first", 2)
  if made == nil then error(tostring(why), 2) end
  local fields: mut {string: Json.Value} = {}
  local function put(name: string, list: {string})
      error("sandbox: encode: database " .. database.path .. " names no digest: give it one " ..
    if bytes == nil then error("sandbox: encode: database " .. tostring(trouble), 2) end
      error("sandbox: encode: database " .. database.path .. " is not the one the policy " ..
