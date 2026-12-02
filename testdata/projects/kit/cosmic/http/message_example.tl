--- Worked examples for [`cosmic.http.message`], shown by `cosmic docs`
--- under the symbol each one demonstrates and run by `cosmic test` like
--- any other test -- see doc/design.md's `examples` table.

local Message = require("cosmic.http.message")

local record Example
end

--- A server's side of a channel the program owns: bytes arrive in
--- pieces that end anywhere, and each request is read by a reader of its
--- own, the next one fed the piece from where the last stopped.
function Example.request_reader()
  local arriving = {
    "POST /notes HTTP/1.1\r\nHost: h.test\r\nContent-Le",
    "ngth: 5\r\n\r\nhelloGET /notes HTTP/1.1\r\nHo",
    "st: h.test\r\n\r\n",
  }
  local seen: mut {string} = {}
  local reader = Message.request_reader({ body_bytes = 64 * 1024 })
  for _, piece in ipairs(arriving) do
    local at = 1
    while at <= #piece do
      local read = reader:feed(piece, at)
      if read.status == "more" then break end
      -- A refusal's reason is fit to log; the connection is then closed.
      local request = assert(read.request, read.reason)
      seen[#seen + 1] = request.method .. " " .. request.target .. " " .. tostring(#request.body)
      reader = Message.request_reader({ body_bytes = 64 * 1024 })
      at = read.next
    end
  end
  -- The stream ended between requests, not within one.
  assert(reader:finish().status == "empty")
  print(table.concat(seen, ", "))
  assert(table.concat(seen, ", ") == "POST /notes 5, GET /notes 0")
end

--- A client's side: a response whose head names no length runs to the
--- end of the stream, which `finish` says, unless the reader is told
