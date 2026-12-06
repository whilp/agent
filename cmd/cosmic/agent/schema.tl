--- A JSON Schema written in Teal: small builders for the shapes the chat protocol and the herdr contract use, each
--- returning the JSON Schema (draft 2020-12) value that [`cosmic.jsonschema`] compiles. A part is a closed object
--- ([`Schema.object`]) of fields a reader must find ([`Schema.must`]) or may ([`Schema.may`]); its values are texts,
--- counts, lists, words of a set, a fixed value, or another part by name ([`Schema.ref`]). The parts of one schema
--- are listed in order ([`Schema.schema`]). [`cmd.cosmic.agent.chat_schema`] and
--- [`cmd.cosmic.agent.herdr_schema`] are written with it.
---
---     local JsonSchema = require("cosmic.jsonschema")
---     local s = Schema.schema("x/1", "A test", "One part.", {
---       Schema.part("point", Schema.object({ Schema.must("x", Schema.count()), Schema.may("tag", Schema.text("^t")) },
---         "A place.")),
---     })
---     local point = JsonSchema.compile({ ["$ref"] = "#/$defs/point", ["$defs"] = s["$defs"] })!
---     assert(point:check({ x = 1, tag = "t1" }) and not point:check({ x = 1, y = 2 }))
--- @public

local Json = require("cosmic.json")

local record Schema
  --- A JSON Schema value, as [`cosmic.jsonschema`] reads one.
  type Node = {string: Json.Value}

  --- A field of an object: its name, its value's schema, and whether a reader must find it.
  record Field
    --- The field's name.
    name: string
    --- Its value's schema.
    node: Node
    --- Whether the object must have it.
    required: boolean
  end

  --- One part of a schema, by its name in `$defs`.
  record Part
    --- Its name: what [`Schema.ref`] names.
    name: string
    --- Its schema.
    node: Node
  end
end

--- `node` with `doc` as its description, where `doc` is given: a copy, so a shared node keeps its own.
local function described(node: Schema.Node, doc?: string): Schema.Node
  if doc == nil then return node end
  local out: mut {string: Json.Value} = {}
  for k, v in pairs(node) do
    out[k] = v
  end
  out["description"] = doc
  return out
end

--- `node` with `doc` as its description: a part's words for a reader, before its shape.
function Schema.doc(doc: string, node: Schema.Node): Schema.Node
  return described(node, doc)
end

--- A text, matching `pattern` (ECMAScript) where given.
function Schema.text(pattern?: string, doc?: string): Schema.Node
  local node: mut {string: Json.Value} = { type = "string" }
  if pattern ~= nil then node["pattern"] = pattern end
  return described(node, doc)
end

--- A whole number, at least `least` where given.
function Schema.count(least?: integer, doc?: string): Schema.Node
  local node: mut {string: Json.Value} = { type = "integer" }
  if least ~= nil then node["minimum"] = least end
  return described(node, doc)
end

--- Any number.
function Schema.number(doc?: string): Schema.Node
  return described({ type = "number" }, doc)
end

--- True or false.
function Schema.flag(doc?: string): Schema.Node
  return described({ type = "boolean" }, doc)
end

--- A value of one of `types` (JSON Schema's type names: "string", "null"...).
function Schema.types(types: {string}, doc?: string): Schema.Node
  return described({ type = Json.array(types) }, doc)
end

--- Exactly `value`: a field that, where present, says one thing (`true`, a kind's name).
function Schema.is(value: Json.Value, doc?: string): Schema.Node
  return described({ const = value }, doc)
end

--- One of `words`.
function Schema.word(words: {string}, doc?: string): Schema.Node
  return described({ enum = Json.array(words) }, doc)
end

--- The part named `name` of the same schema.
function Schema.ref(name: string, doc?: string): Schema.Node
  return described({ ["$ref"] = "#/$defs/" .. name }, doc)
end

--- A list of `item`, at least `least` long where given.
function Schema.list(item: Schema.Node, least?: integer, doc?: string): Schema.Node
  local node: mut {string: Json.Value} = { type = "array", items = item }
  if least ~= nil then node["minItems"] = least end
  return described(node, doc)
end

--- A map of any names to values of `value`.
function Schema.map(value: Schema.Node, doc?: string): Schema.Node
  return described({ type = "object", additionalProperties = value }, doc)
end

--- One of `nodes`, and only one (`oneOf`).
function Schema.either(nodes: {Schema.Node}, doc?: string): Schema.Node
  local list: mut {Json.Value} = {}
  for _, n in ipairs(nodes) do
    list[#list + 1] = n
  end
  return described({ oneOf = Json.array(list) }, doc)
end

--- Any of `nodes` (`anyOf`).
function Schema.any(nodes: {Schema.Node}, doc?: string): Schema.Node
  local list: mut {Json.Value} = {}
  for _, n in ipairs(nodes) do
    list[#list + 1] = n
  end
  return described({ anyOf = Json.array(list) }, doc)
end

--- A field the object must have.
function Schema.must(name: string, node: Schema.Node, doc?: string): Schema.Field
  return { name = name, node = described(node, doc), required = true }
end

--- A field the object may have.
function Schema.may(name: string, node: Schema.Node, doc?: string): Schema.Field
  return { name = name, node = described(node, doc), required = false }
end

--- An object of `fields` and no other (`open`: others allowed too).
function Schema.object(fields: {Schema.Field}, doc?: string, open?: boolean): Schema.Node
  local properties: mut {string: Json.Value} = {}
  local required: mut {Json.Value} = {}
  for _, f in ipairs(fields) do
    properties[f.name] = f.node
    if f.required then required[#required + 1] = f.name end
  end
  local node: mut {string: Json.Value} = { type = "object", properties = properties }
  if open ~= true then node["additionalProperties"] = false end
  if #required > 0 then node["required"] = Json.array(required) end
  return described(node, doc)
end

--- The part `name` of a schema.
function Schema.part(name: string, node: Schema.Node): Schema.Part
  return { name = name, node = node }
end

--- A whole schema: its `$id`, title, description and parts.
function Schema.schema(id: string, title: string, doc: string, parts: {Schema.Part}): Schema.Node
  local defs: mut {string: Json.Value} = {}
  for _, p in ipairs(parts) do
    defs[p.name] = p.node
  end
  return { ["$schema"] = "https://json-schema.org/draft/2020-12/schema", ["$id"] = id, title = title,
    description = doc, ["$defs"] = defs }
end

return Schema
