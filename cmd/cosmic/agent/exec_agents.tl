--- The exec agents on PATH: each runnable `cosmic-agent-NAME` is the agent NAME, a program that speaks
--- doc/guides/exec-wire.md. `cosmic agent exec --agent NAME` runs it, /tab new offers it, and `cosmic agent herdr
--- sessions` lists its sessions.

local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")

local record ExecAgents
  --- What a program's name starts with to be an exec agent.
  PREFIX: string

  record Agent
    --- The name after the prefix: what `--agent` takes.
    name: string
    --- The program's path, the first runnable one on PATH by that name.
    program: string
  end

  --- Whether `name` may name an agent: a letter or digit first, then letters, digits, `.`, `_` and `-`.
  is_name: function(name: string): boolean
  --- The agents on `path` (PATH where nil), by name; the first runnable program of a name holds it, as a shell
  --- finds it. PATH's agents are read once a process: one installed later shows in a chat started later.
  found: function(path?: string): {Agent}
  --- The program of the agent `name` on `path` (PATH where nil), or nil and why.
  program: function(name: string, path?: string): string?, string
end

ExecAgents.PREFIX = "cosmic-agent-"

function ExecAgents.is_name(name: string): boolean
  return name:match("^[%w][%w._-]*$") ~= nil
end

local cached: mut {string: {ExecAgents.Agent}} = {}

function ExecAgents.found(path?: string): {ExecAgents.Agent}
  local search = path or Env.read("PATH") or ""
  local known = cached[search]
  if known ~= nil then return known end
  local out: mut {ExecAgents.Agent} = {}
  local seen: mut {string: boolean} = {}
  for dir in (search .. ":"):gmatch("([^:]*):") do
    for _, entry in ipairs(Fs.list(if dir == "" then "." else dir end) or {}) do
      local name = entry:sub(#ExecAgents.PREFIX + 1)
      if entry:sub(1, #ExecAgents.PREFIX) == ExecAgents.PREFIX and seen[name] == nil and ExecAgents.is_name(name) then
        -- Searched alone, the folder says whether its program runs: one that does not leaves the name to a later one.
        local program, _ = Proc.find(entry, dir)
        if program ~= nil then
          seen[name] = true
          out[#out + 1] = { name = name, program = program }
        end
      end
    end
  end
  table.sort(out, function(a: ExecAgents.Agent, b: ExecAgents.Agent): boolean
    return a.name < b.name
  end)
  cached[search] = out
  return out
end

function ExecAgents.program(name: string, path?: string): string?, string
  if not ExecAgents.is_name(name) then return nil, "no agent is named " .. name end
  local program, why = Proc.find(ExecAgents.PREFIX .. name, path)
  if program == nil then
    return nil, "no " .. ExecAgents.PREFIX .. name .. " on PATH (" .. tostring(why) .. ")"
  end
  return program, ""
end

return ExecAgents
