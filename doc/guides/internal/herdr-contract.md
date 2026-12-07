# the herdr contract

<!-- policy: grants = { { path = "cmd/cosmic/static/herdr", letters = "r" } } -->

What cosmic gives the herdr kit: the cosmic mod (`mods/cosmic`), the
toast mod (`mods/cosmic-toast`) and the cosmic layout
(`layouts/cosmic.json`). The kit is one frontend of the cosmic bridge:
it draws the chats the bridge writes as [the chat
protocol](chat-protocol.md) says, and types prompts into them as that
page says. This page is the rest: the kit's own parts, which only herdr
needs. Its schema, [`cmd.cosmic.agent.herdr_schema`], defines each,
and the examples below show one of each.

The kit depends on these two pages and nothing below them. The mod
reads no file of cosmic's but the views, pages and live files the chat
protocol names, runs no cosmic command but the six named here (`wait`,
`attach`, `fetch`, `folder`, `shell`, `doc`), and keeps no logic of its
own about a conversation. The mod also uses herdr's own API
(`agents()`, `spaces()`, `hc send`, and the rest), which is herdr's
contract, not cosmic's.

This page enforces itself. Its schema is Teal, and its examples are
files of one doctest; the schema takes the chat protocol's parts in too
(a `$ref` to a part not defined here is the chat protocol's). The code at the end
holds each example to its part, then builds with
[`cmd.cosmic.agent.herdr_view`] the layout's props and what the
commands print, and holds each of those to the schema too. It also
fails where the mod's source names a path of cosmic's (`/agent/`) or a
kind of agent. Each object is closed: a field cosmic adds must be added
to the schema first, or the doctest fails.

## the parts

- **Layout props** (`layout_props`): the props of the mod's block in
  `layouts/cosmic.json`. `cosmic agent herdr` writes them: the folder of
  the views (the chat protocol's folder), the folder the mod writes what
  it measures to, what starts a new chat, and the line's functions
  before any chat says (the chat's own, then herdr's).
- **herdr's functions** (`herdr_function`): what the line offers after
  a chat's own functions: the mod's own acts, done with herdr's
  commands, and /help.
- **The commands** (`wait`, `attach`, `fetch`, `folder`, `shell`,
  `doc`): `cosmic agent herdr wait` follows the views on another
  machine, which the mod cannot watch; `cosmic agent herdr attach`
  copies a file the person attaches to where a sandboxed chat can read
  it, and with `--to` a chat on another machine sends it there; `cosmic
  agent herdr fetch` copies an image of a chat on another machine here,
  where herdr draws it; `cosmic agent herdr folder` says where a folder
  the person names is, for `/space new` (herdr takes only an absolute
  folder); `cosmic agent herdr
  shell` finds or starts a chat's shell; `cosmic agent herdr doc` gives
  a text file the reader opens. Each prints one JSON object. The mod
  runs `wait`, `folder`, `shell` and `doc` on the chat's machine, by the
  program's last name there, and `attach` and `fetch` here.
- **Sessions no pane holds** (`sessions`): `cosmic agent herdr
  sessions [--folder F]` lists the kept sessions of each kind that has
  a sessions hook, with the argv that opens each: cosmic's chats begun
  in the space's folder F (sessions.db, opened with `chat --session
  N`), Claude Code's transcripts for F (opened with `bridge --resume
  ID`), and a service's (the cloud kind). herdr knows only the agents
  its panes hold, so "/agent " offers these after the agents, and opens one
  in a new tab. A terminal holds a session where its label
  `cosmic.session` or its command line names it.
- **The toast** (`toast`): what the toast mod passes the cosmic mod
  through `shared("cosmic.toast")`.
- **The kit's version**: [`Herdr.KIT_VERSION`], kept in
  `mods/cosmic/.installed`. It goes up with each change to the kit, this
  contract or the chat protocol, so a chat started by an older cosmic
  leaves a newer kit alone.

## where the files are

A chat names its files after its terminal's herdr address
(`HC_TERMINAL_ID`), as the chat protocol says, in the layout's `dir`
(on another machine, in the `dir` that `cosmic agent herdr wait` prints
there). The mod writes what it measures to `<name>.ui.json` in the
layout's `perf` folder.

## what the mod does with a function

The line lists a chat's own functions (the chat protocol says what
`new`, `send` and `stop` do; the mod stops a turn with `hc interrupt`),
then herdr's, leaving out a call the chat has. A herdr function's `act`
says what the mod does when the line runs it:

- `help`: start a chat with the function's `argv`, the rest of the line
  its first prompt, or `first` where the line has no more.
- `agents`, `spaces`: list this space's agents, or the spaces, a
  "New" row first; words after show the one they name (a title or
  number, a space's name).
- `new_space`: make a space in the folder its argument names, its
  first chat what the layout's `argv` starts. The line asks for the
  folder where it is missing, as the chat protocol says.
- `rename`, `close`, `theme`, `zoom`, `settings`: the mod's own, done
  with herdr's commands.

A new chat starts where herdr starts a new tab of the space: in the
space's folder, or where its focused terminal is. The mod keeps no
folders of its own. A cosmic chat refuses the home folder (herdr's
first space is there), so in such a space the mod starts no chat: the
line says to make a space in a project folder with `/space new`.
- `shell`: switch the column to the chat's shell (`cosmic agent herdr
  shell` names it), and back.

## what the mod types

The mod types each prompt with `hc send --force` (a bracketed paste),
as the chat protocol's "what a frontend types" says. Its `[attach
PATH]` lines name what `cosmic agent herdr attach` printed (its
`paths`): for a chat on another machine, the copies made there.

## schema

The schema is [`cmd.cosmic.agent.herdr_schema`]: JSON Schema (draft
2020-12, `$id` `cosmic-herdr/N`) written in Teal with the builders of
[`cosmic.jsonschema.build`], a part to each `$defs` entry, each object
closed. Its words say what each field holds. [`HerdrSchema.DEFS`] holds
its parts and the chat protocol's.

## examples

The layout's props:

```teal file=contract/01-layout_props.json
{
  "dir": "/home/me/.local/share/cosmic/agent/herdr",
  "perf": "/home/me/.local/share/cosmic/agent/herdr-perf",
  "app": "cosmic",
  "apps": [
    "cosmic",
    "claude-code"
  ],
  "argv": [
    "cosmic",
    "agent",
    "new"
  ],
  "line_keys": {
    "ctrl-f": "forward-char",
    "ctrl-k": "kill-line",
    "ctrl-y": "yank"
  },
  "functions": [
    {
      "call": "/agent",
      "act": "agents",
      "about": "Pick an agent of this space in the line, or show one by its title or number: /agent login",
      "word": "may"
    },
    {
      "call": "/space new",
      "act": "new_space",
      "about": "Make a space in a folder, its first chat a new agent",
      "word": "must",
      "args": [
        {
          "name": "folder",
          "ask": "Which folder? Such as ~/src/api",
          "required": true,
          "rest": true
        }
      ]
    },
    {
      "call": "/help",
      "act": "help",
      "about": "Ask a new chat about cosmic and herdr; the rest of the line is your question",
      "word": "may",
      "argv": [
        "cosmic",
        "agent",
        "chat",
        "--new",
        "--role",
        "herdr-help"
      ],
      "first": "How do I use cosmic in herdr? Show me around."
    }
  ]
}
```

What `cosmic agent herdr wait` prints:

```teal file=contract/02-wait.json
{
  "dir": "/home/me/.local/share/cosmic/agent/herdr",
  "now": 1796528000500,
  "changed": [
    "t3.json",
    "t3.live.json"
  ]
}
```

What `cosmic agent herdr attach` prints:

```teal file=contract/03-attach.json
{
  "paths": [
    "/home/me/.local/share/cosmic/agent/herdr-files/1/shot.png"
  ],
  "files": [
    {
      "path": "/home/me/.local/share/cosmic/agent/herdr-files/1/shot.png",
      "kind": "image",
      "width": 1280,
      "height": 800,
      "asset": "cosmic-files/1/shot.png"
    }
  ]
}
```

A toast:

```teal file=contract/04-toast.json
{
  "title": "fix the login bug",
  "body": "Done",
  "level": "success",
  "icon": null,
  "action": {
    "name": "agent.focus",
    "args": {
      "terminal": "t7"
    }
  },
  "timeout": null,
  "at": 1796528000600
}
```

What `cosmic agent herdr fetch --on box /home/me/shop/shot.png` prints:

```teal file=contract/05-fetch.json
{
  "path": "/home/me/shop/shot.png",
  "asset": "cosmic-files/fetched/0f3a9c2b1d4e5f60718293a4/shot.png",
  "width": 1280,
  "height": 800
}
```

What `cosmic agent herdr folder ~/src/api` prints:

```teal file=contract/06-folder.json
{
  "folder": "/home/me/src/api"
}
```

What `cosmic agent herdr shell t7` prints:

```teal file=contract/07-shell.json
{
  "shell": "t12",
  "started": true
}
```

What `cosmic agent herdr doc /src/plan.md` prints:

```teal file=contract/08-doc.json
{
  "path": "/src/plan.md",
  "name": "plan.md",
  "kind": "markdown",
  "text": "# Plan\n\nship it\n",
  "lines": 3,
  "mtime": 1796528000123
}
```

What `cosmic agent herdr sessions` prints:

```teal file=contract/09-sessions.json
{
  "sessions": [
    { "kind": "cloud", "id": "s-7f2a", "title": "Fix login", "state": "idle", "at": 1796528000123,
      "argv": ["cosmic", "agent", "cloud", "--resume", "s-7f2a"] }
  ],
  "errors": []
}
```

## checking it

Each example above is a file named after its part. This compiles the
schema, with the chat protocol's parts taken in, and holds each example
to its part:

```teal
local HerdrSchema = require("cmd.cosmic.agent.herdr_schema")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local JsonSchema = require("cosmic.jsonschema")

local defs = HerdrSchema.DEFS
local whole: mut {string: Json.Value} = {}
for key, value in pairs(HerdrSchema.SCHEMA) do
  whole[key] = value
end
whole["$defs"] = defs
assert(JsonSchema.compile(whole))

-- Holds `value` to part `name`: JSON text (a null kept as one, so a null the part does not allow fails) or a value.
local function holds(name: string, value: Json.Value, what: string)
  local part = assert(JsonSchema.compile({ ["$ref"] = "#/$defs/" .. name, ["$defs"] = defs }))
  local checked = value
  if value is string then
    local decoded, bad = Json.decode(value, { null_value = Json.null })
    assert(decoded ~= nil, what .. ": " .. tostring(bad))
    checked = decoded
  end
  local ok, why = part:check(checked)
  assert(ok, what .. " is no " .. name .. ": " .. tostring(why and why.path) .. " " .. tostring(why and why.message))
end

local names: mut {string} = {}
for _, file in ipairs(assert(Fs.list(tmp .. "/contract"))) do
  names[#names + 1] = file
end
table.sort(names)
for _, file in ipairs(names) do
  local name = file:match("^%d+%-([%w_]+)%.json$")
  if name ~= nil then
    holds(name, assert(Fs.read(tmp .. "/contract/" .. file)), file)
    print(file)
  end
end
```

The layout `cosmic agent herdr` installs is a column: a stack (`main`)
over a block (`below`). The stack has two children: the chat (`chat`,
the mod's block), shown first, and the chat's own terminal in its place
(`term`): herdr's agent block, which shows the agent herdr focuses, over
a bar, a second copy of the mod with props `{"role": "bar"}` and none of
the contract's. `below` is a row, hidden at first: the chat's terminal
under the chat's line (`below-body`, another agent block), 634 px at first; the mod resizes
it (`layout.resize`) to the width of the chat's box as the window changes, between two margins (copies of the mod with
props `{"role": "pad"}`, which draw only the background). The strip over
the chat (`chat-top`, props `{"role": "top"}`) drags the window and draws
the top of the chat's sky (shared as `cosmic.view.sky`) and of a pinned
table head (shared as `cosmic.pin`). cmd-j (ctrl-shift-j, `/terminal`)
shows the terminal where the layout's option `terminal` says: `below`
(the default) shows or hides the block under the line; `switch` shows
the stack's other child, and cmd-j there comes back (the shown copy
takes the key, as herdr gives a hidden copy no commands). While the
terminal shows, herdr counts it seen and focused itself. The layout gives the mod the contract's
props, and the mod's source names no path of cosmic's, no words herdr
meant for the model, and no kind of agent:

```teal continue
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local kit = "cmd/cosmic/static/herdr"
local layout = Json.decode_object(HerdrView.layout(assert(Fs.read(kit .. "/layout.json")),
  "/home/me/.local/share/cosmic/agent/herdr", "cosmic"))!
-- The layout's blocks by id: the stack "main" holds the chat and the chat's own terminal with its bar.
local blocks: mut {string: {string: Json.Value}} = {}
local function walk(node: {string: Json.Value})
  local id = Json.string_of(node["id"])
  if id ~= nil then blocks[id] = node end
  for _, child in ipairs(Json.array_of(node["children"]) or {}) do
    walk(assert(Json.object_of(child)))
  end
end
walk(layout)
local function block(id: string): {string: Json.Value} return (assert(blocks[id], id)) end
local function inside(id: string): {string: Json.Value} return (assert(Json.object_of(block(id)["content"]))) end
assert(block("main")["type"] == "stack" and block("main")["active"] == "chat")
-- The chat is a column: a strip that drags the window over the block the mod draws, so a press on the chat stays the chat's.
assert(block("chat")["type"] == "column" and block("chat-top")["window_drag"] == true)
assert(assert(Json.object_of(inside("chat-top")["props"]))["role"] == "top")
assert(block("chat-body")["window_drag"] == nil)
local content = inside("chat-body")
assert(content["mod"] == "cosmic")
holds("layout_props", content["props"]!, "the layout's props")
assert(inside("term-body")["agent"] == "focused")
local bar = inside("term-bar")
assert(bar["mod"] == "cosmic" and assert(Json.object_of(bar["props"]))["role"] == "bar")
assert(inside("below-body")["agent"] == "focused" and block("below")["hidden"] == true)
-- The terminal under the line starts at the width of the chat's box (the mod's MEASURE 600 and its hang, 17 a side), between two margins.
assert(math.tointeger(assert(Json.object_of(block("below-body")["size"]))["px"]) == 634)
for _, side in ipairs({ "below-left", "below-right" }) do
  assert(assert(Json.object_of(inside(side)["props"]))["role"] == "pad")
end
-- The mod is main.js and the parts it imports, read as one.
local main = ""
for _, name in ipairs({ "main.js", "reader.js", "ui.js", "sky.js", "shell.js", "bar.js", "line.js", "form.js", "draft.js", "feed.js", "lists.js" }) do
  main = main .. assert(Fs.read(kit .. "/" .. name))
end
for _, below in ipairs({ "/agent/", ".local/share", "hc read" }) do
  assert(main:find(below, 1, true) == nil, "the mod reaches below the contract: " .. below)
end
-- Nor does it know a kind of agent: it never makes a chat's command line, compares who answers, or names the
-- program or app by a word of its own (the layout and the views give them).
for _, kind in ipairs({ '"--kind"', '"--model"', '"--effort"', 'agent === "', 'agent !== "', 'agent ?? "cosmic"', '"claude',
    'exec("cosmic"', 'a.app === "' }) do
  assert(main:find(kind, 1, true) == nil, "the mod knows a kind of agent: " .. kind)
end
print("layout")
```

What the commands print:

```teal continue
holds("doc", HerdrView.doc("/src/plan.md", "# Plan\n\nship it\n", "", 1796528000123), "a Markdown file")
holds("doc", HerdrView.doc("/src/a.tl", "local x = 1\n", "", 1), "a code file")
holds("doc", HerdrView.doc("/src/gone.md", nil, "no such file", 0), "a file not there")
holds("doc", HerdrView.doc_same("/src/plan.md", 1796528000123), "a file not changed since")
local copy = "/home/me/.local/share/cosmic/agent/herdr-files/1-1/shot.png"
holds("wait", HerdrView.changes("/d", { ["t3.json"] = 20, ["t3.live.json"] = 10 }, 30, 10), "wait")
local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\5\0\0\0\3\32"
local attached = HerdrView.attached({ copy, "/a/n.md" }, function(path: string, _: integer): string?, string
  return if path == copy then png else "words" end, ""
end)
holds("attach", attached, "attach")
local first = assert(Json.object_of(assert(Json.array_of(attached["files"]))[1]))
assert(first["width"] == 1280 and first["asset"] == "cosmic-files/1-1/shot.png")
local sent = HerdrView.attached({ copy }, function(_path: string, _: integer): string?, string return png, "" end,
  { "/home/bx/.local/share/cosmic/agent/herdr-files/2-1/shot.png" })
holds("attach", sent, "attach to a chat on another machine")
assert(Json.array_of(sent["paths"])![1] ~= Json.object_of(Json.array_of(sent["files"])![1])!["path"])
local fetched_copy = "/home/me/.local/share/cosmic/agent/herdr-files/fetched/ab/shot.png"
holds("fetch", HerdrView.fetched("/home/bx/shot.png", fetched_copy, function(_p: string, _m: integer): string?, string
  return png, ""
end), "fetch")
holds("fetch", HerdrView.fetched("/nope.png", nil, function(_p: string, _m: integer): string?, string return nil, "" end,
  "cat: /nope.png: No such file"), "fetch")
local function dirs(path: string): boolean return path == "/home/me/src/api" end
local api = HerdrView.folder("~/src/api", "/home/me", dirs)
holds("folder", api, "folder")
assert(api["folder"] == "/home/me/src/api" and HerdrView.folder("src/api/", "/home/me", dirs)["folder"] == "/home/me/src/api")
local none = HerdrView.folder("/nope", "/home/me", dirs)
holds("folder", none, "folder")
assert(none["error"] == "no folder /nope")
local listed = '{"terminals":[{"address":"t9","state":"finished"},{"address":"t12","state":"live"}]}'
assert(HerdrView.shell_label("t7") == "cosmic.shell=t7" and HerdrView.live_address(listed) == "t12")
holds("shell", HerdrView.shell(HerdrView.live_address(listed), false), "shell")
holds("shell", HerdrView.shell(nil, true, "core did not start"), "shell")
holds("sessions", HerdrView.sessions({ { kind = "cloud", command = "cloud", sessions = {
  { id = "s1", title = "Fix login", state = "idle", at = 5 } } },
  { kind = "other", command = "other", sessions = {}, error = "unreachable" } }, "cosmic"), "sessions")
print("commands")
```

```output
01-layout_props.json
02-wait.json
03-attach.json
04-toast.json
05-fetch.json
06-folder.json
07-shell.json
08-doc.json
09-sessions.json
layout
commands
```

[`cmd.cosmic.agent.herdr_schema`]: ../../../cmd/cosmic/agent/herdr_schema.tl
[`cmd.cosmic.agent.herdr_view`]: ../../../cmd/cosmic/agent/herdr_view.tl
[`cosmic.jsonschema.build`]: ../../../cosmic/jsonschema/build.tl
[`Herdr.KIT_VERSION`]: ../../../cmd/cosmic/agent/herdr.tl
[`HerdrSchema.DEFS`]: ../../../cmd/cosmic/agent/herdr_schema.tl
