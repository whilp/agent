--- `cosmic agent live` for other agents: an MCP server (Streamable HTTP, at /mcp on the live page's port) through
--- which another agent joins the loop. It reads what was heard and what the view holds, waits for what comes next,
--- says lines of its own into the stream (the live session reads them as `[from <name>] ...`), and changes the view.
--- From a shell, `cosmic mcp --url http://127.0.0.1:8790/mcp call live_say '{"text": "..."}'` is the same.

local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Json = require("cosmic.json")
local Mcp = require("cosmic.mcp")
local McpServer = require("cosmic.mcp.server")

local record LiveMcp
  --- What the live page gives the server: its room, as functions over its state.
  record Room
    --- What was heard from line `since` on (1 is the first), the view, its components, the viewport and the state.
    read: function(since: integer): {string: Json.Value}
    --- A counter that moves each time a line is heard, the view changes or a turn starts or ends.
    moved: function(): integer
    --- Adds a line said by agent `from`.
    say: function(text: string, from: string)
    --- Writes the view's source whole, or replaces `old` in it (once, exactly) by `new`; false and why where not.
    write: function(html: string): (boolean, string)
    edit: function(old: string, new: string): (boolean, string)
    --- The newest picture of the view (PNG), or nil.
    picture: function(): string?
  end
end

-- The longest a live_wait waits.
local WAIT_MOST <const> = 50

local function text_of(value: Json.Value): Mcp.ToolResult
  local encoded, _ = Json.encode(value)
  return Mcp.result({ encoded or "{}" })
end

local function int(v: Json.Value?, default: integer): integer
  return if v is number then (math.tointeger(v) or default) else default end
end

--- The server over `room`.
function LiveMcp.server(room: LiveMcp.Room): McpServer.Instance
  local since_schema: Json.Value = { type = "integer", description = "the first line wanted (1 for all); a reply's `next` is the one to ask for next" }
  return McpServer.new{
    info = { name = "cosmic-live", version = "1.0.0" },
    instructions = "A live view: a person talks and types while a fast agent draws a web page from what they say. " ..
      "live_read shows what was heard and the view; live_wait waits for what comes next; live_say adds a line to " ..
      "the stream (the live agent reads it and may change the view); live_write_view and live_edit_view change the " ..
      "view yourself (HTML; keep to a <section id> of your own, as the live agent edits the rest); live_picture shows it.",
    tools = {
      {
        tool = { name = "live_read", description = "What was heard from line `since` on, the view's source " ..
            "(with <c-name> component tags), the component index, the viewport, and whether a turn runs.",
          inputSchema = Mcp.object_schema({ since = since_schema }) },
        call = function(args: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          return text_of(room.read(int(args["since"], 1)))
        end,
      },
      {
        tool = { name = "live_wait", description = "Waits until something moves (a line heard, the view changed, a turn " ..
            "started or ended), at most `seconds` (default 30, at most 50), then answers as live_read.",
          inputSchema = Mcp.object_schema({ since = since_schema, seconds = { type = "integer" } }) },
        call = function(args: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          local seconds = math.min(math.max(int(args["seconds"], 30), 1), WAIT_MOST)
          local start, moved = Clock.monotonic_ns(), room.moved()
          while room.moved() == moved and Clock.monotonic_ns() - start < Clock.seconds(seconds) do
            local _, _ = Clock.sleep(Clock.ms(100))
          end
          return text_of(room.read(int(args["since"], 1)))
        end,
      },
      {
        tool = { name = "live_say", description = "Adds a line to the stream, as the person's are: the live agent " ..
            "reads it as `[from <from>] text` at once.",
          inputSchema = Mcp.object_schema({ text = { type = "string" }, from = { type = "string" } }, { "text" }) },
        call = function(args: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          local text, from = args["text"], args["from"]
          if not text is string or text:match("^%s*$") ~= nil then
            return nil, Failure.new("live_say: no text")
          end
          room.say(text, if from is string and from ~= "" then from else "agent" end)
          return Mcp.result({ "said" })
        end,
      },
      {
        tool = { name = "live_write_view", description = "Writes the view's source whole (an HTML fragment; " ..
            "<c-name> tags for components).", inputSchema = Mcp.object_schema({ html = { type = "string" } }, { "html" }) },
        call = function(args: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          local html = args["html"]
          if not html is string then return nil, Failure.new("live_write_view: no html") end
          local ok, why = room.write(html)
          if not ok then return nil, Failure.new(why) end
          return Mcp.result({ "written" })
        end,
      },
      {
        tool = { name = "live_edit_view", description = "Replaces `old` (found exactly once) by `new` in the view's source.",
          inputSchema = Mcp.object_schema({ old = { type = "string" }, new = { type = "string" } }, { "old", "new" }) },
        call = function(args: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          local old, new = args["old"], args["new"]
          if not old is string or not new is string then
            return nil, Failure.new("live_edit_view: old and new")
          end
          local ok, why = room.edit(old, new)
          if not ok then return nil, Failure.new(why) end
          return Mcp.result({ "edited" })
        end,
      },
      {
        tool = { name = "live_picture", description = "The newest picture of the view as the person's screen shows it.",
          inputSchema = Mcp.object_schema({}) },
        call = function(_: {string: Json.Value}, _: McpServer.Call): (Mcp.ToolResult) | (nil, Failure)
          local png = room.picture()
          if png == nil then return nil, Failure.new("live_picture: no picture yet") end
          return Mcp.result({ Mcp.image(png, "image/png") })
        end,
      },
    },
  }
end

return LiveMcp
