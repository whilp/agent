--- Server-sent events (`text/event-stream`), as a reader of a stream's chunks: each event's data, its `data:` lines
--- joined with a newline, goes to a function as the event ends at its blank line. CR, LF and CRLF all end a line,
--- and a CR at the end of one chunk may begin a CRLF the next chunk ends. A line that starts with a colon is a
--- comment (a keep-alive) and is skipped; `event:`, `id:` and `retry:` lines are skipped too, for the streams it
--- serves (the Messages API's, OpenRouter's) carry what an event is in its data.
---
---     local Sse = require("cosmic.sse")
---     local chunks = { "data: one\n", "\ndata: two\r", "\n\n" }
---     local seen: {string} = {}
---     local ok = Sse.read(function(): string?, string return table.remove(chunks, 1), "" end,
---       function(data: string): boolean, string seen[#seen + 1] = data; return true, "" end)
---     print(ok, table.concat(seen, ",")) -- true one,two

local record Sse
  read: function(read: function(): (string?, string), act: function(data: string): (boolean, string),
    done?: function(): boolean): boolean?, string
end

--- Reads the stream `read` gives (a chunk, or nil at its end, and why where it failed) and hands each event's data
--- to `act`, until `done` says the stream has said all it will (nil: until its end). `act` returns false and why
--- to stop the read as failed. An event the stream ended without its blank line after is handed on too, its
--- failure ignored, since one cut short says nothing more than that the stream was. True, or nil and why.
function Sse.read(read: function(): (string?, string), act: function(data: string): (boolean, string),
                  done?: function(): boolean): boolean?, string
  local pending = ""
  local function events(): boolean, string
    while true do
      local cut, after = pending:find("\n\n", 1, true)
      if cut == nil then return true, "" end
      local block = pending:sub(1, cut - 1)
      pending = pending:sub(assert(after) + 1)
      local data: mut {string} = {}
      for line in (block .. "\n"):gmatch("([^\n]*)\n") do
        local value = line:match("^data: ?(.*)$")
        if value ~= nil then data[#data + 1] = value end
      end
      if #data > 0 then
        local ok, why = act(table.concat(data, "\n"))
        if not ok then return false, why end
      end
    end
  end
  local function finished(): boolean return done ~= nil and done() end
  while not finished() do
    local chunk, why = read()
    if chunk == nil then
      if why ~= "" then return nil, why end
      break
    end
    pending = pending .. chunk
    local held = pending:sub(-1) == "\r"
    if held then pending = pending:sub(1, -2) end
    pending = pending:gsub("\r\n", "\n"):gsub("\r", "\n")
    if held then pending = pending .. "\r" end
    local ok, events_why = events()
    if not ok then return nil, events_why end
  end
  if not finished() and pending:match("^%s*$") == nil then
    pending = pending:gsub("\r$", "") .. "\n\n"
    local _, _ = events()
  end
  return true, ""
end

return Sse
