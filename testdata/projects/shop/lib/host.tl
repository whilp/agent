--- Runs the rules of lib for the receipt tool.

local Parse = require("lib.parse")
local Queue = require("lib.queue")
local Cache = require("lib.cache")
local Route = require("lib.route")
local Limit = require("lib.limit")
local Token = require("lib.token")
local Scan = require("lib.scan")
local Store = require("lib.store")
local Text = require("text")

local record Host
end

--- The first rule of each of eight modules, one a line.
function Host.run(n: integer): string
  local lines: mut {string} = {}
  lines[#lines + 1] = Parse.run(n)
  lines[#lines + 1] = Queue.run(n)
  lines[#lines + 1] = Cache.run(n)
  lines[#lines + 1] = Route.run(n)
  lines[#lines + 1] = Limit.run(n)
  lines[#lines + 1] = Token.run(n)
  lines[#lines + 1] = Scan.run(n)
  lines[#lines + 1] = Store.run(n)
  return Text.pad_left(table.concat(lines, "\n"), 0)
end

return Host
