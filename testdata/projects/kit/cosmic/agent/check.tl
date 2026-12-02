--- @public
--- Checks to set as an agent's `before` ([`Agent.Before`]): each says
--- why a call may not run, or nil. They are one layer of policy, the
--- agent's own, over what a call means to do; the sandbox (`sandbox`,
--- cosmic.agent.policy) holds what code that runs can do, whatever it
--- means.
---
--- Each sees the model's tool calls and a snippet's calls of the agent
--- (`caller` "code", named history, store.get, store.put, mcp.servers,
--- mcp.tools or mcp.call) alike: name a snippet's calls too where it is
--- to make them.
---
---     agent.before = Check.all({
---       Check.only({ "run", "history" }),
---       Check.budget({ run = 20 }),
---     })

local type Agent = require("cosmic.agent")
local Sandbox = require("cosmic.sandbox")
local String = require("cosmic.string")

local record Check
end

--- Each of `checks` in turn: the first reason blocks the call.
function Check.all(checks: {Agent.Before}): Agent.Before
  return function(call: Agent.Call): string?
    for _, c in ipairs(checks) do
      local reason = c(call)
      if reason ~= nil then return reason end
    end
    return nil
  end
end

--- Blocks a call of any name not in `names`: a tool, or a snippet's call
--- of the agent, so `{ "run" }` lets a snippet make none, and
--- `{ "run", "history", "mcp.servers", "mcp.tools", "mcp.call" }`
--- lets it query and reach the MCP servers.
function Check.only(names: {string}): Agent.Before
