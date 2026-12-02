--- [`Server.serve`] with a process of this program on the other side:
--- [`cosmic.http`]'s client, which holds its thread while it waits and
--- so runs in a child against a server here, and a server in a child
--- stopped by SIGTERM.

local Child = require("cosmic.child")
local Fs = require("cosmic.fs")
local Server = require("cosmic.http.server")
local Net = require("cosmic.net")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")
local _ = require("build.standalone")
local sys = require("cosmic.sys")
local Clock = require("cosmic.clock")
local Url = require("cosmic.url")
--- What the client scripts its tests run standalone require, as in
--- cosmic/http_tool_test.tl.
local type _ = require("cosmic.http")

--- The next chunk of `reader`: raises where it ended or failed.
local function chunk_of(reader: Stream.Reader, max_bytes?: integer): string
  local chunk, why = reader:read(max_bytes)
  if chunk == nil then error(tostring(why), 2) end
  if chunk == false then error("the stream ended", 2) end
  return chunk
end

--- A server on the worker's own loopback, and the program itself,
--- started to run a script `--standalone` ([`build.standalone`]).
Test.policy{ profiles = { "cosmic" }, loopback = { "127.0.0.1" } }

--- cosmic.http's client and server speak the same HTTP/1.1: a GET, a
--- PUT with a body, a HEAD and a DELETE over TCP, each handled as sent.
local function test_the_client_and_the_server_agree(tmp: string)
  local script = tmp .. "/client.tl"
  assert(Fs.write(script, [[
local Fs = require("cosmic.fs")
local Http = require("cosmic.http")
local Clock = require("cosmic.clock")
return function(argv: {string}): integer
local function test_a_name_joined_unescaped_reaches_the_server_escaped(tmp: string)
local Fs = require("cosmic.fs")
local Http = require("cosmic.http")
local Clock = require("cosmic.clock")
local function test_sigterm_stops_a_server_and_it_exits_0(tmp: string)
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Server = require("cosmic.http.server")
local Net = require("cosmic.net")
