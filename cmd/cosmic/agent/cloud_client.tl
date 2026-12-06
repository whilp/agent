--- A client of the invented cloud sessions API (doc/guides/cloud-sessions.proto): gRPC-Web calls over HTTP/1.1
--- with [`cosmic.http`], as cosmic has no HTTP/2 for gRPC itself. A unary call reads its reply whole; Watch reads
--- its stream a frame at a time. Both end with gRPC's status, from the trailers frame or, for a reply of trailers
--- alone, from the headers.

local Clock = require("cosmic.clock")
local CloudWire = require("cmd.cosmic.agent.cloud_wire")
local Http = require("cosmic.http")
local Stream = require("cosmic.stream")

local record CloudClient
  record Client
    --- Where the service is: "https://agents.example.com" (the method's path goes after it).
    base: string
    --- The bearer token every call carries; nil sends none. A chat reads it again for each link (/login).
    mut token?: string
    --- How long a unary call may take.
    timeout_ns: integer
  end

  --- The most bytes one message may take.
  MOST: integer
end

local type Status = CloudWire.Status

CloudClient.MOST = 16 * 1024 * 1024

--- A client of the service at `base`, signing with `token`.
function CloudClient.new(base: string, token?: string): CloudClient.Client
  return { base = (base:gsub("/+$", "")), token = token, timeout_ns = Clock.seconds(30) }
end

local function headers(c: CloudClient.Client): {string: string}
  local h: mut {string: string} = { ["Content-Type"] = "application/grpc-web+proto", ["X-Grpc-Web"] = "1",
    ["Accept"] = "application/grpc-web+proto" }
  local token = c.token
  if token ~= nil then h["Authorization"] = "Bearer " .. token end
  return h
end

local function failed(message: string): Status
  return { code = -1, message = message }
end

--- Opens `method` with `request`'s bytes: the response, or nil and the status that ended it (a failure to
--- connect, a status of HTTP that is no 200, a reply of trailers alone).
local function open(c: CloudClient.Client, method: string, request: string, timeout_ns: integer): (Http.Response?, Status)
  local url = c.base .. "/" .. CloudWire.SERVICE .. "/" .. method
  local got, why = Http.open(url, { method = "POST", body = CloudWire.frame(request), headers = headers(c),
    timeout_ns = timeout_ns, follow = false })
  if got == nil then return nil, failed(method .. ": " .. tostring(why)) end
  local in_headers = CloudWire.status_of(got.headers)
  if got.status ~= 200 then
    local _, _ = got:close()
    return nil, failed(method .. ": HTTP " .. tostring(got.status))
  end
  if in_headers ~= nil and in_headers.code ~= 0 then
    local _, _ = got:close()
    return nil, in_headers
  end
  return got, { code = 0, message = "" }
end

--- Calls unary `method` with `request`'s bytes: the reply's bytes and the status (code 0), or nil and the status.
function CloudClient.call(c: CloudClient.Client, method: string, request: string): (string?, Status)
  local got, status = open(c, method, request, c.timeout_ns)
  if got == nil then return nil, status end
  local body, why = Stream.read_all(got)
  local _, _ = got:close()
  if body == nil then return nil, failed(method .. ": " .. tostring(why)) end
  local split, bad = CloudWire.frames(body, CloudClient.MOST)
  if split == nil then return nil, failed(method .. ": " .. bad) end
  local reply: string? = nil
  local ended: Status? = CloudWire.status_of(got.headers)
  for _, f in ipairs(split.frames) do
    if f.trailers then
      ended = CloudWire.status_of(CloudWire.trailer_fields(f.data))
    elseif reply == nil then
      reply = f.data
    end
  end
  if ended == nil then return nil, failed(method .. ": the reply ended with no status") end
  if ended.code ~= 0 then return nil, ended end
  return reply or "", ended
end

--- Watches the session from after `after_seq`, calling `each` with each event in order, until the stream ends
--- or `each` says to stop (false): the status it ended with, code 0 where `each` stopped it. A stream the server ends with OK is still an end: the caller watches again. Runs
--- until the task it is in is cancelled, or the stall guard ([`Http.Options.low_speed_ns`]) finds it quiet for a
--- minute (the server beats every few seconds).
function CloudClient.watch(c: CloudClient.Client, session: string, after_seq: integer,
                           each: function(e: CloudWire.Event): boolean): Status
  local got, status = open(c, "Watch", CloudWire.request("Watch", { session_id = session, after_seq = after_seq }),
    Http.FOREVER)
  if got == nil then return status end
  local held = ""
  while true do
    local chunk, why = got:read()
    if chunk == nil then
      local _, _ = got:close()
      return failed("Watch: " .. tostring(why))
    end
    if chunk == false then
      local _, _ = got:close()
      return failed("Watch: the stream ended with no status")
    end
    held = held .. chunk
    local split, bad = CloudWire.frames(held, CloudClient.MOST)
    if split == nil then
      local _, _ = got:close()
      return failed("Watch: " .. bad)
    end
    held = split.rest
    for _, f in ipairs(split.frames) do
      if f.trailers then
        local _, _ = got:close()
        return CloudWire.status_of(CloudWire.trailer_fields(f.data)) or failed("Watch: trailers with no status")
      end
      local e, unread = CloudWire.read_event(f.data)
      if e == nil then
        local _, _ = got:close()
        return failed("Watch: " .. unread)
      end
      if not each(e) then
        local _, _ = got:close()
        return { code = 0, message = "" }
      end
    end
  end
end

return CloudClient
