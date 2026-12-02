--- @public
--- The system prompt of `cosmic agent`, built as pi builds its own: a line
--- of who the model is, the tools in a line each, the rules the tools
--- bring, the project's instructions (each AGENTS.md or CLAUDE.md from
--- the root down to the working directory). It
--- names no path of the machine, only paths relative to the working
--- directory, so sessions in other directories read it from the cache;
--- the working directory and the MCP servers, which differ from one session
--- to the next, are a block of their own after it ([`Prompt.where`]). Code mode adds no section of its own: what a
--- snippet of `run` may do is in that tool's description, so a session
--- that never runs one pays for little more than the tool.

local AgentMcp = require("cosmic.agent.mcp")
local Fs = require("cosmic.fs")
local Data = require("cosmic.agent.prompt_data")
local Text = require("cosmic.agent.prompt_text")
local WhereText = require("cosmic.agent.where_text")
local Json = require("cosmic.json")
local Tools = require("cosmic.agent.tools")

local record Prompt
  --- One file of project instructions.
  record Context
    --- The file's path.
    path: string
    --- What it holds.
    content: string
  end

  --- What a prompt holds beside the project's instructions.
  record Options
    --- The tools the model is offered, each a line and its rules; [`Tools.all`] where nil, as an agent's.
    tools?: {Tools.Tool}
    --- Whether a snippet may run programs (Host.bash), as the agent's `commands`; false where nil.
    commands?: boolean
    --- The cosmic.* modules a snippet may require, a line each, which the prompt lists where run is offered;
    --- [`Host.modules`]' from this binary's docs where nil, "" for none.
    modules?: string
    --- What a snippet loads code from, as the agent's `modules` ([`Worker.Options`]); [`Worker.MODULES`] where nil.
    --- Without `cosmic` the prompt lists no `cosmic.*` module; with `.` it says a snippet may require the working
--- where it is in neither.
local function seen_from(path: string, cwd: string): string
  local loads = given or require("cosmic.agent.worker").MODULES
      local read, listed = pcall(require("cosmic.agent.host").modules)
