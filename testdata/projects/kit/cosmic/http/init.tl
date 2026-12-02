--- HTTP and HTTPS requests, typed: HTTP and HTTPS only, with no cookies,
--- no HTTP/2 and no compressed transfer-encoding. A compressed body
--- (`Content-Encoding`: zstd, gzip or deflate) is asked for and decoded
--- only when `opts.decompress` says so.
---
---     local got = assert(Http.get("https://example.com/", { timeout_ns = Clock.seconds(30) }))
---     if got.status // 100 ~= 2 then error("HTTP " .. got.status .. ": " .. got.body) end
---     local put = assert(Http.request("PUT", "https://example.com/item",
---       { timeout_ns = Clock.seconds(30), headers = { ["Content-Type"] = "text/plain" }, body = "new" }))
---     local ok, trouble = Http.download(
---       "https://example.com/big.zip", "big.zip", { timeout_ns = Clock.minutes(10), digests = { ["sha256"] = "..." } })
---
--- Every request states `timeout_ns`, how long the whole of it may take
--- ([`Http.FOREVER`] for a stream meant to run until it is closed): a
--- request left to wait for good is a fault no one sees.
---
--- [`Http.open`] blocks until the final response's headers have arrived
--- (following every redirect `opts.follow` allows) and hands back a
--- [`Response`] whose body is read a chunk at a time -- a
--- [`cosmic.stream`] Reader, so [`Stream.copy`], [`Stream.transform`] and the
--- rest take it as they take a file; [`Http.request`] reads the whole
--- body for the common case, with any method ([`Http.get`] for a GET),
--- and [`Http.download`] streams it straight to a file, verifying a
--- checksum while it goes.
---
--- A proxy that the environment names (`http_proxy`, `https_proxy`,
--- `all_proxy`, `no_proxy`) is used as curl uses it, with one exception.
--- A request to this machine (127/8, ::1, localhost and the names under
--- it) skips a proxy that is not on this machine, so the request and a
--- token in its headers do not leave the machine. With `follow`, the
--- redirects after it go direct too. A proxy on loopback, such as a
--- sandbox's relay, is kept.
---
--- To call a rate-limited API in a loop, with [`Http.Options.retry`] and
--- [`Http.Options.pace`], see [the rate-limit guide](../../doc/guides/http-pacing.md).
---
--- In a task of [`Poll.run`] -- a server's handler, say -- a request waits
--- through the run, as [`cosmic.net`] waits: the other tasks go on
--- while it waits for the server, so a handler that calls another
--- service stalls no other connection, and a request to this program's
local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Compress = require("cosmic.compress")
local Failure = require("cosmic.failure")
local Hash = require("cosmic.hash")
local Innermost = require("cosmic.internal.innermost_guard")
local Poll = require("cosmic.poll")
local type raw_http = require("cosmic.internal.http")
local http = require("cosmic.internal.http")
local Trust = require("cosmic.internal.trust")
local Stream = require("cosmic.stream")
local String = require("cosmic.string")
local type Net = require("cosmic.net")
--- multi handle.
local function pump(): boolean, string
--- out; `open` and `read` give it), else "other".
local function failure_of(why: string, code?: string): Failure
--- The Response over a handle whose final headers are known.
local function respond(handle: raw_http.Handle): Response
