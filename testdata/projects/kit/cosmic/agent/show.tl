--- @public
--- How `cosmic agent` shows an agent's events ([`Agent.Event`]): each a
--- function to set as an agent's `on`, so a program of its own shows them
--- as the verb does, or wraps one to show more.
---
--- [`Show.text`] is the verb's at a terminal: the turn's answer to one
--- writer, and each tool call, the first lines of what run (or an older
--- session's bash) printed, each call that failed, and what the model says on the way,
--- to another.
--- [`Show.json`] is its `--json` and its rpc: a line of JSON an event.
---
---     local agent = Agent.new({ sign = sign, cwd = cwd })
---     local text = Show.text(print, function(line: string) io.stderr:write(line, "\n") end)
---     agent.on = function(e: Agent.Event)
---       if e.kind == "request" then print("cost", e.request.cost) end
---       text(e)
---     end

local type Agent = require("cosmic.agent")
local type AgentEdit = require("cosmic.edit")
local Diff = require("cosmic.diff")
local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local String = require("cosmic.string")
local Sessions = require("cosmic.agent.sessions")
local Tools = require("cosmic.agent.tools")

local record Show
  --- Lays out a run call's code for showing, or returns nil to show it as the model wrote it. `cosmic agent` gives
  --- the layout `cosmic fix` writes.
  type Arrange = function(code: string): string?

  --- The options of [`Show.session`].
  record SessionOptions
    --- The most lines shown of one tool result or call input; nil for all of them.
    most_lines?: integer
  end
end

--- The lines of `text`, a final newline making no empty line.
local function lines_of(text: string): {string}
--- move the terminal's cursor or send it escape sequences.
local function plain(text: string): string
--- terminals) and the characters that turn text around (bidi marks and overrides).
local function safe(text: string): string
--- `line` cut to 120 bytes.
local function cut(line: string): string
--- closes it.
local function fenced(err: function(line: string), info: string, lines: {string}, lead: string, most: integer)
--- `newText` at the top; or nil and why.
local function replacements(input: Tools.Object): {AgentEdit.Replacement}?, string
--- line "@@".
local function edited(put: function(line: string), path: string, made: {AgentEdit.Replacement})
--- The line a write of `n` lines to `path` shows.
local function written(path: string, n: integer): string
  local out: mut {string} = {}
  local function put(line: string) out[#out + 1] = line end
