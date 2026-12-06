# the herdr contract

<!-- policy: grants = { { path = "cmd/cosmic/static/herdr", letters = "r" }, { path = "doc/guides/chat-protocol.md", letters = "r" } } -->

What cosmic gives the herdr kit: the cosmic mod (`mods/cosmic`), the
toast mod (`mods/cosmic-toast`) and the cosmic layout
(`layouts/cosmic.json`). The kit is one frontend of the cosmic bridge:
it draws the chats the bridge writes as [the chat
protocol](chat-protocol.md) says, and types prompts into them as that
page says. This page is the rest: the kit's own parts, which only herdr
needs. The schema below defines each, and the examples show one of
each.

The kit depends on these two pages and nothing below them. The mod
reads no file of cosmic's but the views, pages and live files the chat
protocol names, runs no cosmic command but the six named here (`wait`,
`attach`, `fetch`, `folder`, `shell`, `doc`), and keeps no logic of its
own about a conversation. The mod also uses herdr's own API
(`agents()`, `spaces()`, `hc send`, and the rest), which is herdr's
contract, not cosmic's.

This page enforces itself. Its schema and examples are files of one
doctest, whose schema takes the chat protocol's parts in too (a `$ref`
to a part not defined here is the chat protocol's). The code at the end
holds each example to its part, then builds with
[`cmd.cosmic.agent.herdr_view`] the layout's props and what the
commands print, and holds each of those to the schema too. It also
fails where the mod's source names a path of cosmic's (`/agent/`) or a
kind of agent. Each object is closed: a field cosmic adds must be added
here first, or the doctest fails.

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
  the person names is, for a space's new chats; `cosmic agent herdr
  shell` finds or starts a chat's shell; `cosmic agent herdr doc` gives
  a text file the reader opens. Each prints one JSON object. The mod
  runs `wait`, `folder`, `shell` and `doc` on the chat's machine, by the
  program's last name there, and `attach` and `fetch` here.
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
- `folder`, `rename`, `close`, `theme`, `zoom`, `settings`: the mod's
  own, done with herdr's commands.
- `shell`: switch the column to the chat's shell (`cosmic agent herdr
  shell` names it), and back.

## what the mod types

The mod types each prompt with `hc send --force` (a bracketed paste),
as the chat protocol's "what a frontend types" says. Its `[attach
PATH]` lines name what `cosmic agent herdr attach` printed (its
`paths`): for a chat on another machine, the copies made there.

## schema

```teal file=contract/schema.json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "cosmic-herdr/12",
  "title": "What cosmic gives the herdr mod and layout, beside the chat protocol",
  "description": "The herdr kit's own parts: see doc/guides/herdr-contract.md. A $ref to a part it does not define is the chat protocol's (doc/guides/chat-protocol.md).",
  "$defs": {
    "layout_props": {
      "description": "The props of the cosmic mod's block in layouts/cosmic.json, as `cosmic agent herdr` writes them.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "dir",
        "app",
        "argv",
        "functions"
      ],
      "properties": {
        "dir": {
          "type": "string",
          "description": "The folder of the views (this machine)."
        },
        "app": {
          "type": "string",
          "description": "The app name every chat cosmic writes a view of reports to herdr (OSC 7501), whatever agent answers in it (bridge mode too): the mod knows its chats by it."
        },
        "perf": {
          "type": "string",
          "description": "The folder the mod writes what it measures to."
        },
        "argv": {
          "$ref": "#/$defs/argv",
          "description": "What starts a new chat, its first word the program that answers the contract's commands (on another machine the mod runs its last name, as that machine's PATH finds it): cosmic, by name where PATH finds it (`cosmic agent new`, which starts the kind, model and effort `cosmic agent default` sets)."
        },
        "functions": {
          "type": "array",
          "items": {
            "anyOf": [
              {
                "$ref": "#/$defs/function"
              },
              {
                "$ref": "#/$defs/herdr_function"
              }
            ]
          },
          "description": "The line's functions before any chat's view says, and those an older chat's view lacks: the chat's own (chat protocol), then herdr's."
        },
        "line_keys": {
          "type": "object",
          "description": "The keys that edit the line, as readline has them (cmd.cosmic.agent.line_keys): a chord (ctrl-f, alt-backspace) and its edit's readline name. The terminal chat reads the same table.",
          "additionalProperties": {
            "enum": [
              "forward-char",
              "backward-char",
              "beginning-of-line",
              "end-of-line",
              "forward-word",
              "backward-word",
              "delete-char",
              "backward-delete-char",
              "kill-line",
              "unix-line-discard",
              "unix-word-rubout",
              "kill-word",
              "backward-kill-word",
              "yank",
              "transpose-chars",
              "previous-history",
              "next-history"
            ]
          }
        },
        "sky": {
          "type": "number",
          "description": "For looking only: a context share the stars show, whatever the chat's."
        }
      }
    },
    "herdr_function": {
      "description": "One of herdr's functions on the line, which the mod lists after the chat's own (chat protocol, function). act says what the mod does: help (start a chat with argv, first its prompt where the line has no more), agents, spaces, new_space, folder, rename, close, theme, zoom, settings, shell (the mod's own, with herdr's commands).",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "call",
        "act",
        "about"
      ],
      "properties": {
        "call": {
          "type": "string",
          "pattern": "^/[a-z]+( [a-z]+)?$"
        },
        "act": {
          "enum": [
            "help",
            "agents",
            "spaces",
            "new_space",
            "folder",
            "rename",
            "close",
            "theme",
            "zoom",
            "settings",
            "shell"
          ]
        },
        "about": {
          "type": "string"
        },
        "word": {
          "description": "Whether words follow the call: must (Enter on the bare call waits for them), may, or none where absent (Enter on its row runs it).",
          "enum": [
            "may",
            "must"
          ]
        },
        "argv": {
          "$ref": "#/$defs/argv"
        },
        "first": {
          "type": "string"
        },
        "args": {
          "type": "array",
          "items": {
            "$ref": "#/$defs/arg"
          }
        }
      }
    },
    "doc": {
      "description": "`cosmic agent herdr doc [--since MTIME] PATH`: the text file the reader opens, as it is now (mtime in ms, to tell a change). kind markdown is drawn as Markdown; code is highlighted as lang; text is plain. A file that cannot be opened gives error instead. Where the file still has the mtime --since names, only path, mtime and same (true) come: the reader keeps what it shows.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "path"
      ],
      "properties": {
        "path": {
          "type": "string"
        },
        "name": {
          "type": "string"
        },
        "kind": {
          "enum": [
            "markdown",
            "code",
            "text"
          ]
        },
        "lang": {
          "type": "string"
        },
        "text": {
          "type": "string"
        },
        "lines": {
          "type": "integer"
        },
        "mtime": {
          "type": "integer"
        },
        "same": {
          "const": true
        },
        "error": {
          "type": "string"
        }
      }
    },
    "wait": {
      "description": "`cosmic agent herdr wait [--since ms] [--timeout s]`, run on a chat's machine: once a view or live file there changed at or after since, or the timeout passed.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "dir",
        "now",
        "changed"
      ],
      "properties": {
        "dir": {
          "type": "string"
        },
        "now": {
          "type": "integer",
          "description": "The since of the next wait."
        },
        "changed": {
          "type": "array",
          "items": {
            "type": "string"
          },
          "description": "File names in dir."
        }
      }
    },
    "attach": {
      "description": "`cosmic agent herdr attach [--to CHAT] PATH...`: each file copied where the chat can read it, in order. paths are what the mod sends as the prompt's [attach] lines: the copies, or where CHAT is on another machine the copies cosmic made there; files are this machine's copies as the line's chips take them.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "paths",
        "files"
      ],
      "properties": {
        "paths": {
          "type": "array",
          "items": {
            "type": "string"
          }
        },
        "files": {
          "type": "array",
          "items": {
            "$ref": "#/$defs/staged"
          }
        }
      }
    },
    "staged": {
      "description": "One file `attach` copied: its copy's path, and an image's kind and pixels so the mod can show it in shape.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "path"
      ],
      "properties": {
        "path": {
          "type": "string"
        },
        "kind": {
          "const": "image"
        },
        "width": {
          "type": "integer"
        },
        "height": {
          "type": "integer"
        },
        "asset": {
          "$ref": "#/$defs/asset"
        }
      }
    },
    "fetch": {
      "description": "`cosmic agent herdr fetch --on MACHINE PATH`: a copy here of the image at PATH on that machine, where herdr draws it (asset), and its pixels; or why there is none. The mod draws a chip of a chat on another machine from it, in place of the view's asset.",
      "oneOf": [
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "path",
            "asset",
            "width",
            "height"
          ],
          "properties": {
            "path": {
              "type": "string"
            },
            "asset": {
              "$ref": "#/$defs/asset"
            },
            "width": {
              "type": "integer"
            },
            "height": {
              "type": "integer"
            }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "path",
            "error"
          ],
          "properties": {
            "path": {
              "type": "string"
            },
            "error": {
              "type": "string"
            }
          }
        }
      ]
    },
    "folder": {
      "description": "`cosmic agent herdr folder PATH`: the folder a space's new chats start in, as an absolute path (~ is home, a relative path is under home), or why it is none.",
      "type": "object",
      "additionalProperties": false,
      "properties": {
        "folder": {
          "type": "string",
          "pattern": "^/"
        },
        "error": {
          "type": "string"
        }
      }
    },
    "shell": {
      "description": "`cosmic agent herdr shell CHAT`: the address of the chat's shell, and whether it was started now; or why there is none.",
      "type": "object",
      "additionalProperties": false,
      "properties": {
        "shell": {
          "type": "string",
          "pattern": "^t[0-9]+$"
        },
        "started": {
          "type": "boolean"
        },
        "error": {
          "type": "string"
        }
      }
    },
    "toast": {
      "description": "shared(\"cosmic.toast\"), which the cosmic-toast mod sets from herdr's notification and the cosmic mod shows in the line under the input box.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "title",
        "body",
        "level",
        "at"
      ],
      "properties": {
        "title": {
          "type": "string"
        },
        "body": {
          "type": "string"
        },
        "level": {
          "enum": [
            "info",
            "success",
            "warning",
            "error"
          ]
        },
        "icon": {
          "type": [
            "string",
            "null"
          ]
        },
        "action": {
          "type": [
            "object",
            "null"
          ]
        },
        "timeout": {
          "type": [
            "number",
            "null"
          ]
        },
        "at": {
          "type": "integer"
        }
      }
    }
  }
}
```

## examples

The layout's props:

```teal file=contract/01-layout_props.json
{
  "dir": "/home/me/.local/share/cosmic/agent/herdr",
  "perf": "/home/me/.local/share/cosmic/agent/herdr-perf",
  "app": "cosmic",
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
      "about": "List this space's agents, or show one by its title or number: /agent login",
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

## checking it

Each example above is a file named after its part. This compiles the
schema, with the chat protocol's parts taken in from its page, and
holds each example to its part:

```teal
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local JsonSchema = require("cosmic.jsonschema")

local schema = Json.decode_object(assert(Fs.read(tmp .. "/contract/schema.json")))!
-- The chat protocol's schema: the first `teal file=contract/schema.json` block of its page.
local page = assert(Fs.read("doc/guides/chat-protocol.md"))
local fence = "```teal file=contract/schema.json\n"
local from = assert(page:find(fence, 1, true)) + #fence
local to = assert(page:find("\n```", from, true))
local chat = Json.decode_object(page:sub(from, to))!
local defs: mut {string: Json.Value} = {}
for name, part in pairs(assert(Json.object_of(chat["$defs"]))) do
  defs[name] = part
end
for name, part in pairs(assert(Json.object_of(schema["$defs"]))) do
  assert(defs[name] == nil, "the chat protocol defines " .. name .. " already")
  defs[name] = part
end
local whole: mut {string: Json.Value} = {}
for key, value in pairs(schema) do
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

The layout `cosmic agent herdr` installs gives the mod the contract's
props, and the mod's source names no path of cosmic's, no words herdr
meant for the model, and no kind of agent:

```teal continue
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local kit = "cmd/cosmic/static/herdr"
local layout = Json.decode_object(HerdrView.layout(assert(Fs.read(kit .. "/layout.json")),
  "/home/me/.local/share/cosmic/agent/herdr", "cosmic"))!
local block = assert(Json.object_of(assert(Json.array_of(layout["children"]))[1]))
local content = assert(Json.object_of(block["content"]))
assert(content["mod"] == "cosmic")
holds("layout_props", content["props"]!, "the layout's props")
-- The mod is main.js and the parts it joins: all its .js files are read as one.
local main = ""
for _, name in ipairs({ "main.js", "base.js", "views.js", "chats.js", "line.js", "lists.js", "log.js", "foot.js",
    "reader.js", "sky.js" }) do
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
layout
commands
```

[`cmd.cosmic.agent.herdr_view`]: ../../cmd/cosmic/agent/herdr_view.tl
[`Herdr.KIT_VERSION`]: ../../cmd/cosmic/agent/herdr.tl
