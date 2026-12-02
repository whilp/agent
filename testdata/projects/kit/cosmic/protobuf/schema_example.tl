--- Worked examples for [`cosmic.protobuf.schema`], shown by `cosmic docs` under the
--- symbol each one demonstrates and run by `cosmic test` like any
--- other test -- see doc/design.md's `examples` table.

local Codec = require("cosmic.codec")
local Protobuf = require("cosmic.protobuf")
local Schema = require("cosmic.protobuf.schema")

local record Example end

--- A message is a record, and the call gives each field its number. The `.proto` file this one follows would say
--- `string name = 1; int32 id = 2; repeated string emails = 3; Address home = 5; repeated double scores = 6;`. The
--- record's literal is what `encode` takes, and the record is what `decode` returns.
function Example.message_of()
  local record Address
    street?: string
    city: string
  end
  local record Person
    name: string
    id?: integer
    emails: {string}
    home?: Address
    scores: {number}
  end
  local ADDRESS <const> = Schema.message_of("Address", { street = Schema.string(1), city = Schema.string(2) })
  local PERSON <const> = Schema.message_of("Person", {
    name = Schema.string(1), id = 2, emails = Schema.string(3), home = Schema.message(5, ADDRESS),
    scores = Schema.field(6, { packed = true }),
  })
  local bytes = assert(PERSON:encode({
    name = "Ada", id = 150, emails = { "ada@example.com" }, home = { city = "London" }, scores = { 0.5, 1.5 },
  }))
  print(Codec.hex(bytes:sub(1, 8)))
  assert(Codec.hex(bytes:sub(1, 8)) == "0a03416461109601")
  local person = assert(PERSON:decode(bytes))
  print(person.name, person.id, person.emails[1], assert(person.home).city, #person.scores)
  assert(person.name == "Ada" and person.id == 150 and person.scores[2] == 1.5)
end

