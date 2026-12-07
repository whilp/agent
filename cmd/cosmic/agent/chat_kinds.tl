--- What sets each kind of agent apart in its chat views, one record a kind: cosmic's own chat ([`Kinds.COSMIC`]) and
--- Claude Code in bridge mode ([`Kinds.BRIDGE`]). A kind says who answers, how a call of each of its tools shows, how
--- it asks the person and what the line offers to answer. The rest of a view is the same for every kind
--- ([`cmd.cosmic.agent.chat_view`]), and the mod knows no kind at all. A kind also says what starts it: its command,
--- its help, how the line's /tab new picks it, and which models it takes. Every list of kinds (`cosmic agent new
--- --kind`, /default, the help, the line's functions) is read from [`Kinds.ALL`], so another agent is
--- one more record here, the process that writes its view, and the line in cmd/cosmic/agent/init.tl that names that
--- process's function (doc/guides/chat-backends.md).
---
---     local c = Kinds.BRIDGE.call("Bash", { command = "make test", description = "Run the tests" })
---     assert(c.summary == "Run the tests" and c.lang == "sh" and c.code == "make test")
---     local e = c.ended("Exit code 127\n/bin/bash: line 1: frobnicate: command not found", true)
---     assert(e.ending == "not found: frobnicate" and e.output == "/bin/bash: line 1: frobnicate: command not found")
---     assert(Kinds.COSMIC.call("run", { reply = "Done." }).quiet == true)
---
--- @public

local Agent = require("cosmic.agent")
local Entries = require("cmd.cosmic.agent.chat_entries")
local type Flags = require("cosmic.flags")
local Json = require("cosmic.json")
local Settings = require("cosmic.agent.settings")
local ShellLayout = require("cmd.cosmic.agent.shell_layout")

local record Kinds
  --- One of the line's functions a kind adds: what to type, what a frontend does (doc/guides/internal/chat-protocol.md), what
  --- it does for a person, and whether words follow ("must", "may", nil).
  record Answer
    call: string
    act: string
    about: string
    word?: string
    --- The words after the call, which the line asks for one at a time ([`Kinds.Arg`]).
    args?: {Arg}
  end
  --- One word (or the rest of the line) a function takes: its name, what the line asks for it, whether the function
  --- needs it, whether it takes the rest of the line, whether it is a secret (a frontend shows it as dots once
  --- given, and as it is typed), and the choices it is one of. `more`: a frontend may add choices of its own (herdr: the agents of its
  --- + menu, its themes).
  record Arg
    name: string
    ask: string
    required?: boolean
    rest?: boolean
    more?: boolean
    secret?: boolean
    choices?: {Choice}
  end
  --- One value an argument takes: what the line types for it, and what it is, for a person.
  record Choice
    value: string
    about: string
  end
  --- A kind as a choice of the line's /tab new: the word that picks it, and what it is.
  record Pick
    word: string
    about: string
  end
  --- One kind of agent.
  record Kind
    --- The kind as `cosmic agent new --kind` and /default take it.
    name: string
    --- Who answers, as the person calls it.
    agent: string
    --- The app name its chats report to a frontend (herdr's OSC 7501 `app`), which names the program there: as the
    --- agent reports itself where it runs alone (Claude Code: `claude-code`), so herdr shows the agent, not cosmic.
    app: string
    --- Its command: `cosmic agent <command>` runs a chat of this kind.
    command: string
    --- What starts a new chat of this kind, after the program: `agent chat --new`.
    start: {string}
    --- The command's help and options, which the command line needs to take the command at all; nil only for
    --- cosmic's chat, which cmd/cosmic/help/agent.tl writes (it shares its options with ask).
    help?: Flags.Command
    --- How the line's /tab new picks this kind: its word (`/tab new claude`) and what it is, for a person.
    pick: Pick
    --- Whether it takes an OpenRouter model (vendor/name): a default such model leaves out --model where it does not.
    routed_models: boolean
    --- How a call of its tool `name` with `input` shows.
    call: Entries.Describe
    --- What the view shows of an ask waiting (`tool` asked with `input`, its number `n`, whether a rule can be kept,
    --- how many wait): {n, tool, summary, code = {lang, text}, choices = {{label, call}}, waiting, typing}. Nil where
    --- the kind never asks.
    ask?: function(tool: string, input: {string: Json.Value}, n: integer, always: boolean, waiting: integer): Json.Value
    --- The functions that answer an ask, which the line lists while one waits.
    answers: {Answer}
    --- What the kind offers to name and sum up a chat (Will): the command line of a one-shot call of its agent
    --- (`program`) told `system`, the chat's words on standard input, its answer on standard output; the process
    --- that hosts the agent runs [`Kinds.HELPERS`] through it, whatever the kind. Nil where the kind's own chat does
    --- this in its process (cosmic's namer).
    once?: function(program: string, system: string): {string}
    --- A kind that runs as a command but is not offered: /tab new, /default and the help's list of kinds leave
    --- it out ([`Kinds.OFFERED`]). For a backend that is a test of the bridge more than a choice for a person.
    experimental?: boolean
    --- Whether the agent names its chats itself (a service's session title): the bridge's namer leaves them be.
    names_itself?: boolean
    --- The keys and tokens the kind's process reads, kept as the person's other secrets: `cosmic agent login
    --- <name>` and /login keep each in settings.db ([`Settings.name`] takes its setting), and the process reads it
    --- from the environment or there (Base.env_of).
    secrets?: {Secret}
  end
  --- A secret a kind reads, as login offers it ([`Login.Service`]'s shape).
  record Secret
    --- Its name, as login takes it.
    name: string
    --- Its name as people say it.
    label: string
    --- What it is for, in login's list.
    about: string
    --- What it is called: "token" or "key".
    secret: string
    --- The setting (and variable of the environment) it is kept as.
    setting: string
    --- What the setting is, for a person ([`Settings.NAMES`]).
    means: string
  end
  --- What a kind's `once` is asked for, by name: the system prompt it is told and the most bytes of its answer.
  record Helper
    system: string
    most: integer
  end
  --- The helpers every kind is asked for: `name` (the chat's title) and `summarize` (the lists' line on what it
  --- does now).
  HELPERS: {string: Helper}
  COSMIC: Kind
  BRIDGE: Kind
  --- An agent on a remote service (the invented API of doc/guides/cloud-sessions.proto): `cosmic agent cloud`.
  CLOUD: Kind
  --- Every kind, cosmic's own first.
  ALL: {Kind}
  --- The kinds a person is offered to pick: every kind but the experimental ones.
  OFFERED: {Kind}
  --- The kinds by name.
  BY_NAME: mut {string: Kind}
  --- The kinds by command.
  BY_COMMAND: mut {string: Kind}
  --- The offered kinds' names, in [`Kinds.OFFERED`]'s order.
  names: function(): {string}
  --- An AskUserQuestion's question ([`Kinds.question`]).
  record Question
    --- Its words; nil where the input holds none.
    text?: string
    --- Its options' labels.
    labels: {string}
  end
  --- The question of an AskUserQuestion `input` (its first; Claude Code is asked one at a time) and its options'
  --- labels; no text and no labels where it holds none.
  question: function(input: {string: Json.Value}): Question
end

local function field(input: {string: Json.Value}, key: string): string
  return Json.string_of(input[key]) or ""
end

--- Cosmic's tool is run: Lua (`code`) the model describes, else what its Host calls say; a reply with no code ran
--- nothing, and only the reply shows.
local function cosmic_call(name: string, input: {string: Json.Value}): Entries.Call
  local code = Json.string_of(input["code"])
  local reply = Json.string_of(input["reply"])
  if code == nil then
    if name == "run" and reply ~= nil then
      return { summary = name, lang = "lua", code = "", reply = reply, quiet = true }
    end
    local c = Entries.call(name, input)
    return { summary = c.summary, lang = c.lang, code = c.code, reply = reply }
  end
  local about = field(input, "description")
  local summary = if about ~= "" then about else Entries.lua_summary(code) or Entries.code_line(code) or name end
  return { summary = summary, lang = "lua", code = code, reply = reply }
end

--- Claude Code's tools (Bash, Read, Edit, Write, Grep, Glob, WebFetch, WebSearch, Task) show what they act on; any
--- other tool, its input as JSON.
-- How a Bash result reads: Claude Code writes "Exit code N" first where a command failed (127: not found, 143 with
-- "Command timed out after 2s": its timeout), its notice where a command runs in the background, and a sentence
-- where it printed nothing. The words go on the run's line; the output keeps what the command printed.
local function bash_ending(output: string, failed: boolean): Entries.Ending
  if failed then
    local code, after = output:match("^Exit code (%d+)\n?(.*)$")
    if code == nil or after == nil then
      return { ending = Entries.failure(output), output = output, from_end = true }
    end
    local rest: string = after
    local timeout = rest:match("Command timed out after (%S+)")
    if timeout ~= nil then
      return { ending = "timed out after " .. timeout, output = rest, from_end = true }
    end
    local missing = rest:match("([^%s:]+): command not found")
    if code == "127" and missing ~= nil then
      return { ending = "not found: " .. missing, output = rest, from_end = true }
    end
    local why = Entries.failure(rest)
    return { ending = "exit " .. code .. (if why ~= nil then ": " .. why else "" end), output = rest, from_end = true }
  end
  local id = output:match("^Command running in background with ID: ([%w_-]+)")
  if id ~= nil then
    return { ending = "in background", output = "Runs in background as " .. id, from_end = false }
  end
  if output:match("^%s*%(Bash completed with no output%)%s*$") ~= nil then
    return { ending = "no output", output = "", from_end = false }
  end
  return { output = output, from_end = false }
end

local function claude_call(name: string, input: {string: Json.Value}): Entries.Call
  local path = field(input, "file_path")
  if name == "Bash" then
    local command = field(input, "command")
    local about = field(input, "description")
    -- The command laid out to be read; its first line follows Claude's words on the run's line.
    local laid = ShellLayout.layout(command)
    local parts: mut {Entries.Part} = {}
    for _, part in ipairs(laid.parts) do
      parts[#parts + 1] = { label = part.label, lang = part.lang, text = part.text }
    end
    return { summary = if about ~= "" then about else laid.first end, lang = "sh", code = command,
      parts = parts, ended = bash_ending }
  elseif name == "Read" then
    return { summary = "Read " .. path, lang = "text", code = path }
  elseif name == "Edit" then
    return { summary = "Edit " .. path, lang = "diff",
      code = Entries.marked("-", field(input, "old_string")) .. "\n" .. Entries.marked("+", field(input, "new_string")) }
  elseif name == "Write" then
    return { summary = "Write " .. path, lang = "text", code = field(input, "content") }
  elseif name == "Grep" or name == "Glob" then
    local where = field(input, "path")
    return { summary = name .. " " .. field(input, "pattern"), lang = "text",
      code = field(input, "pattern") .. (if where ~= "" then " in " .. where else "" end) }
  elseif name == "WebFetch" then
    return { summary = "Fetch " .. field(input, "url"), lang = "text", code = field(input, "url") .. "\n" .. field(input, "prompt") }
  elseif name == "WebSearch" then
    return { summary = "Search " .. field(input, "query"), lang = "text", code = field(input, "query") }
  elseif name == "Task" or name == "Agent" then
    local about = field(input, "description")
    return { summary = if about ~= "" then about else name end, lang = "markdown", code = field(input, "prompt") }
  end
  return Entries.call(name, input)
end

function Kinds.question(input: {string: Json.Value}): Kinds.Question
  local first = Json.object_of((Json.array_of(input["questions"]) or {})[1])
  if first == nil then return { labels = {} } end
  local labels: mut {string} = {}
  for _, option in ipairs(Json.array_of(first["options"]) or {}) do
    local label = Json.string_of((Json.object_of(option) or {})["label"])
    if label ~= nil then labels[#labels + 1] = label end
  end
  return { text = Json.string_of(first["question"]), labels = labels }
end

--- Claude Code's ask: a question's choices are its options; a permission's are Allow, Always (where it suggested a
--- rule to keep) and Deny.
local function claude_ask(tool: string, input: {string: Json.Value}, n: integer, always: boolean, waiting: integer): Json.Value
  local c = claude_call(tool, input)
  local summary = c.summary
  local number = tostring(n)
  local choices: mut {Json.Value} = {}
  local asked = Kinds.question(input)
  local question, labels = asked.text, asked.labels
  if tool == "AskUserQuestion" and question ~= nil then
    summary = question
    for i, label in ipairs(labels) do
      choices[#choices + 1] = { label = label, call = "/answer " .. number .. " " .. tostring(i) }
    end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. number }
  else
    choices[#choices + 1] = { label = "Allow", call = "/allow " .. number }
    if always then choices[#choices + 1] = { label = "Always", call = "/always " .. number } end
    choices[#choices + 1] = { label = "Deny", call = "/deny " .. number }
  end
  local view: {string: Json.Value} = { n = n, tool = tool, summary = summary, code = { lang = c.lang, text = c.code },
    choices = Json.array(choices), waiting = waiting,
    typing = if tool == "AskUserQuestion" then "Or type an answer" else "Or type what to do instead" end }
  return view
end

local EFFORTS <const> = { "low", "medium", "high", "xhigh", "max" }

--- Claude Code's one-shot call: print mode, Haiku, no tools, no MCP servers, nothing kept. It signs in as the chat's
--- Claude Code does, so the chat needs no key of cosmic's own.
local function claude_once(program: string, system: string): {string}
  return { program, "-p", "--model", "haiku", "--no-session-persistence", "--tools", "", "--strict-mcp-config",
    "--system-prompt", system }
end

Kinds.COSMIC = {
  name = "cosmic", agent = "cosmic", app = "cosmic", command = "chat", start = { "agent", "chat", "--new" },
  pick = { word = "cosmic", about = "cosmic's own agent, which runs Lua" },
  routed_models = true, call = cosmic_call, answers = {},
}
Kinds.BRIDGE = {
  name = "bridge", agent = "Claude Code", app = "claude-code", command = "bridge", start = { "agent", "bridge" },
  routed_models = false,
  help = {
    about = "bridge mode: Claude Code, run by cosmic and drawn by a frontend (herdr's cosmic mod); words given are the first prompt",
    usage = "[options] [prompt...]",
    spec = { ["--resume"] = { value = "id", about = "go on with this Claude Code session" },
      ["--model"] = { value = "model", about = "the model Claude Code uses (an alias such as sonnet, or a full name)" },
      ["--effort"] = { value = "level", about = "Claude Code's effort level", choices = EFFORTS } } },
  pick = { word = "claude", about = "Claude Code, run by cosmic (bridge mode)" },
  call = claude_call, ask = claude_ask, once = claude_once,
  answers = {
    { call = "/allow", act = "send", about = "Allow the ask (or ask N)", word = "may" },
    { call = "/always", act = "send", about = "Allow it, and keep the rule Claude Code suggests" },
    { call = "/deny", act = "send", about = "Deny it; words after say why", word = "may",
      args = { { name = "why", ask = "Why? Enter for no reason", rest = true } } },
    { call = "/answer", act = "send", about = "Answer a question: the ask's number, then an option", word = "must",
      args = { { name = "ask", ask = "Which ask?", required = true }, { name = "option", ask = "Which option?", required = true } } },
  },
}
--- The cloud agent's ask: a permission, Allow or Deny. The API keeps no rule, so there is no Always.
local function cloud_ask(tool: string, input: {string: Json.Value}, n: integer, _always: boolean, waiting: integer): Json.Value
  local c = claude_call(tool, input)
  local number = tostring(n)
  local view: {string: Json.Value} = { n = n, tool = tool, summary = c.summary, code = { lang = c.lang, text = c.code },
    choices = Json.array({ { label = "Allow", call = "/allow " .. number }, { label = "Deny", call = "/deny " .. number } }),
    waiting = waiting, typing = "Or type what to do instead" }
  return view
end

Kinds.CLOUD = {
  name = "cloud", agent = "Cloud agent", app = "cosmic", command = "cloud", start = { "agent", "cloud" },
  routed_models = false, experimental = true, names_itself = true,
  secrets = { { name = "agentcloud", label = "Cloud agent service", about = "the cloud agent's sessions", secret = "token",
    setting = "AGENTCLOUD_TOKEN", means = "the token cosmic agent cloud signs its calls of the service (AGENTCLOUD_URL) with" } },
  help = {
    about = "experimental: an agent on a remote service (AGENTCLOUD_URL; its token: cosmic agent login agentcloud, or AGENTCLOUD_TOKEN), drawn by a frontend; words given are the first prompt",
    usage = "[options] [prompt...]",
    spec = { ["--resume"] = { value = "id", about = "go on with this session of the service" },
      ["--serve"] = { value = "port", about = "serve cosmic's own agent through this API on 127.0.0.1:port (0 picks one)" },
      ["--fake"] = { value = "port", about = "serve a fake service on 127.0.0.1:port (0 picks one) to try the kind against" },
      ["--list"] = { about = "list the service's sessions (what --resume takes), newest first, and start no chat" },
      ["--key"] = { value = "key", about = "the chat's own key: its session is the one the service made for it" },
      ["--model"] = { value = "model", about = "the model a new session uses" } } },
  pick = { word = "cloud", about = "an agent on a remote service" },
  -- Its tools are named as Claude Code's are (the fake's Bash), so their calls show the same way.
  call = claude_call, ask = cloud_ask,
  answers = {
    { call = "/allow", act = "send", about = "Allow the ask (or ask N)", word = "may" },
    { call = "/deny", act = "send", about = "Deny it; words after say why", word = "may",
      args = { { name = "why", ask = "Why? Enter for no reason", rest = true } } },
  },
}

Kinds.ALL = { Kinds.COSMIC, Kinds.BRIDGE, Kinds.CLOUD }
Kinds.BY_NAME = {}
Kinds.BY_COMMAND = {}
local offered: mut {Kinds.Kind} = {}
for _, k in ipairs(Kinds.ALL) do
  Kinds.BY_NAME[k.name] = k
  Kinds.BY_COMMAND[k.command] = k
  if k.experimental ~= true then offered[#offered + 1] = k end
  for _, secret in ipairs(k.secrets or {}) do
    Settings.name(secret.setting, secret.means)
  end
end
Kinds.OFFERED = offered

function Kinds.names(): {string}
  local out: mut {string} = {}
  for i, k in ipairs(Kinds.OFFERED) do
    out[i] = k.name
  end
  return out
end
Kinds.HELPERS = { name = { system = Agent.TITLE_SYSTEM, most = 60 }, summarize = { system = Agent.SUMMARY_SYSTEM, most = 120 } }

return Kinds
