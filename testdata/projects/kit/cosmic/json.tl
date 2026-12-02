--- JSON text to Lua values and back. `decode` returns a [`Json.Value`], the
--- closed union of what JSON can hold. Narrow it with `is`. To read it as a
--- record of your own, check it with [`cosmic.shape`]:
--- `Shape.record_of("Job"):into(value)` returns a `Job`, or the path of the
--- first field that does not fit. Do not cast fields with `as`, which
--- checks nothing (`cosmic docs cosmic.shape`).
---
--- Reading is RFC 8259 and nothing else: no comments, no trailing
--- commas, no NaN, and a string must be UTF-8 with no lone surrogate.
--- A failure names the line and column where the text stopped being
--- JSON. The reader is yyjson.
---
--- `decode(text, { json5 = true })` reads JSON5 instead, for text people
--- write, like configuration: comments, trailing commas, single-quoted
--- strings, unquoted keys, hexadecimal and `+`/`.5`/`5.` numbers, NaN and
--- Infinity. yyjson's JSON5 is a little wider than
--- the specification: it also takes escapes such as `\a` and `\e`,
--- unquoted keys with any character past U+007F, and `nan`, `inf` and
--- `infinity` in any case. Output is always RFC 8259, which every JSON5
--- reader reads.
---
--- `decode(text, { hash_comments = true })` also reads `#` line
--- comments, which neither JSON nor JSON5 has, in either. With `json5`,
--- it reads a text that YAML reads too, written in YAML's flow style, such
--- as a GitHub workflow. That text has:
---
--- - double-quoted strings
--- - keys quoted unless they are identifiers that YAML reads as their text
---   (YAML does not read `on`, `no` and `null` as their text)
--- - a space after each `:`, and a space before each `#`
---
---     local text = '{\n  # what GitHub shows\n  name: "ci",\n}'
---     local workflow = assert(Json.decode_object(text, { json5 = true, hash_comments = true }))
---     assert(workflow.name == "ci")
---
---     local value, why = Json.decode('{"name": "cosmic", "tags": ["lua"]}')
---     if value == nil then error(tostring(why)) end
---
--- Every fallible function returns its value alone on success, and `nil`
--- and a [`Failure`] on failure. The failure's text opens `json: `, and
local type raw_json = require("cosmic.internal.json")
local raw = require("cosmic.internal.json")
local type Stream = require("cosmic.stream")
local Array = require("cosmic.array")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local String = require("cosmic.string")
