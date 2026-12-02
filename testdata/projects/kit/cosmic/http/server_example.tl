--- Worked examples for [`cosmic.http.server`], shown by `cosmic docs` under
--- the symbol each one demonstrates and run by `cosmic test` like any
--- other test -- see doc/design.md's `examples` table.

local Clock = require("cosmic.clock")
local Net = require("cosmic.net")
local Server = require("cosmic.http.server")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")

--- The server example listens on the worker's own loopback.
Test.policy{ loopback = { "127.0.0.1" } }

local Example = {} -- checked: literal_needs_type

--- A key-value store over HTTP: PUT stores a body under its path, GET
--- (and HEAD) fetches it, 404 when there is none. A HEAD is handled as
--- the GET is: the server sends its head, Content-Length included, and
--- drops the body. The server writes each reply's Content-Length, Date
--- and Connection itself. A real one
--- listens at `Net.tcp("127.0.0.1", 8080)` for any client; here it
--- listens on the loopback at a port the kernel chooses, and the client writes raw HTTP over
--- [`Net.connect`], two requests pipelined, since [`Http.get`] holds the
--- thread the server runs on until it returns.
function Example.serve()
  local store: mut {string:string} = {}
  assert(Server.serve{
    listeners = { Net.tcp("127.0.0.1", 0) },
    limits = { body_bytes = 64 * 1024 },
    handle = function(req: Server.Request): Server.Reply
      if req.method == "PUT" then
        -- Past limits.body_bytes the read fails, and the server sends 413.
        store[req.path] = assert(Stream.read_all(req.body))
        return { status = 204 }
      elseif req.method == "GET" or req.method == "HEAD" then
        local value = store[req.path]
        if value == nil then return { status = 404, body = "no such key\n" } end
        return { status = 200, headers = { ["Content-Type"] = "text/plain" }, body = value }
      end
      return { status = 405, headers = { Allow = "GET, HEAD, PUT" } }
  local data = "0123456789"
  local function answer(range: string?): Server.Reply
  local etag = '"v7"'
  local function answer(if_none_match: string?): Server.Reply
function Example.encoding()
  local function pick(header: string?): string
