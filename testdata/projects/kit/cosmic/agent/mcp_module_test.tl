--- `McpModule.made`: the Teal of an MCP server's module, of its tools' schemas.
local Json = require("cosmic.json")
local Lexer = require("lang.lexer")
local McpModule = require("cosmic.agent.mcp_module")

local function has(text: string, part: string)
  assert(text:find(part, 1, true) ~= nil, "missing " .. part .. " in:\n" .. text)
end

local function test_a_tools_schemas_are_records_of_its_members()
  local made = McpModule.made("notes", { {
    name = "search",
    description = "Finds notes.\n  Many.",
    inputSchema = {
      type = "object",
      required = Json.array({ "query" }),
      properties = {
        query = { type = "string", description = "What to find." },
        limit = { type = Json.array({ "integer", "null" }) },
        tags = { type = "array", items = { type = "string" } },
        filter = { type = "object", properties = { after = { type = "number" }, done = { type = "boolean" } } },
        extra = { type = "object", additionalProperties = { type = "integer" } },
        loose = { type = "object" },
        either = { anyOf = Json.array({ { type = "string" }, { type = "integer" } }) },
      },
    },
  } })
  assert(made.module == "mcp.notes")
  local teal = made.teal
  has(teal, "local record notes\n")
  has(teal, "  record SearchInput\n")
  has(teal, "    --- What to find.\n    query: string\n")
  has(teal, "    limit?: integer\n")
  has(teal, "    tags?: {string}\n")
  has(teal, "  record SearchInputFilter\n    after?: number\n    done?: boolean\n  end\n")
  has(teal, "    filter?: SearchInputFilter\n")
  has(teal, "    extra?: {string: integer}\n")
  has(teal, "    loose?: {string: Json.Value}\n")
  has(teal, "    either?: Json.Value\n")
  has(teal, "  --- Finds notes. Many.\n  search: function(arguments: SearchInput): Host.Result\n")
local function test_a_tool_with_an_output_schema_answers_its_record()
local function test_a_name_teal_cannot_hold_is_renamed_or_read_as_a_map()
local function test_each_function_holds_its_description_and_its_own_teal()
local function test_each_word_teal_reserves_is_no_member_or_function()
local function test_a_deep_schema_ends_in_json_values()
local function test_an_outputs_nullable_member_is_optional_and_a_scalar_output_is_no_record()
local function test_arguments_are_shaped_so_an_empty_list_is_an_array()
  -- A snippet's `{}` typed as a list is a table no mark says is one.
  local function empty(): {Json.Value}
    more = { a = empty() }, name = "x" })))
  local function encoded(v?: Json.Value): string
