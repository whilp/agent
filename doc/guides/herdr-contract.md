# the herdr contract

<!-- policy: grants = { { path = "cmd/cosmic/static/herdr", letters = "r" } } -->

What cosmic gives the herdr kit: the cosmic mod (`mods/cosmic`), the
toast mod (`mods/cosmic-toast`) and the cosmic layout
(`layouts/cosmic.json`). A chat (`cosmic agent chat`) and a bridge
(`cosmic agent bridge`) both keep to it. The schema below defines each
part, and the examples show one of each.

The kit depends on this contract and nothing below it. The mod reads no
file of cosmic's but the views and live files named here, runs no cosmic
command but the six named here (`wait`, `attach`, `fetch`, `folder`,
`shell`, `doc`), and keeps no logic of its own about a conversation:
what a chat is, how it is cut into entries, what its title or state is,
and which functions the line offers are all cosmic's. The mod also uses
herdr's own API (`agents()`, `spaces()`, `hc send`, and the rest), which
is herdr's contract, not cosmic's.

This page enforces itself. Its schema and examples are files of one
doctest. The code at the end holds each example to its part, then
builds with [`cmd.cosmic.agent.herdr_view`] (the one module that makes
all of it) views of a chat and of a bridge, the live file, the layout's
props, and what `wait` and `attach` print, and holds each of those to
the schema too. It also fails where the mod's source names a path of
cosmic's (`/agent/`). Each object is closed: a field cosmic adds must be
added here first, or the doctest fails.

## the parts

- **Layout props** (`layout_props`): the props of the mod's block in
  `layouts/cosmic.json`. `cosmic agent herdr` writes them: the folder of
  the views, the folder the mod writes what it measures to, what starts a
  new chat, and the line's functions before any chat says.
- **The view** (`view`): one JSON file for each chat, everything the mod
  draws of it but the older turns its `pages` hold. It is written whole
  and atomically, and stays under 900 KB (the mod reads at most 1 MiB),
  dropping the oldest entries (`earlier` says so). Its `entries` are the
  log since its pages; its `functions` the line's; `ask` what waits for
  the person; `context` how full the context is; `perf` when it was
  written.
- **The pages** (`page`): a long chat's older turns, whole turns about
  128 KB at a time, oldest first, as the view's `pages` lists them. Each
  is written once, before the view that lists it, and never changes, so
  the mod reads one only when the person scrolls back to it, and keeps
  it. A page's entries come right before the next page's, the last
  page's right before the view's, with the ids they had in the view. The
  first page's `earlier` says whether entries older than its own are
  left out.
- **The live file** (`live`): the model's words streaming in, at most
  every 150 ms, beside the view. The mod shows it only while its `seq` is
  above the view's `perf.seq`. An empty file is no stream.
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
  `mods/cosmic/.installed`. It goes up with each change to the kit or
  this contract, so a chat started by an older cosmic leaves a newer kit
  alone.

## where the files are

A chat in terminal T (its herdr address, as `HC_TERMINAL_ID` gives it)
names its files after T, with each character outside `[A-Za-z0-9_-]`
made `_`: `t7`, `box_t3`. Its view is `<name>.json`, its live file
`<name>.live.json` and its pages `<name>.p1.json`, `<name>.p2.json` and on, in the layout's `dir` (on another machine, in the
`dir` that `cosmic agent herdr wait` prints there). The mod writes what
it measures to `<name>.ui.json` in the layout's `perf` folder.

## what the mod does with a function

A function's `act` says what the mod does when the line runs it:

- `new`: start a chat with the function's `argv` (else the layout's),
  the rest of the line its first prompt; where the function is `reuse`,
  type the rest of the line into the chat on screen instead. `help` does
  the same, with `first` as the prompt where the line has no more. In a
  view, cosmic writes each new chat's `argv` whole (a chat like the one
  on screen: its kind, model and effort); the mod adds nothing to it.
- `send`: type the whole line into the chat, as a prompt.
- `go`, `tabs`, `spaces`, `stop`, `run`, `rename`, `close`, `theme`,
  `zoom`, `settings`: the mod's own, done with herdr's commands.
- `shell`: switch the column to the chat's shell (`cosmic agent herdr
  shell` names it), and back.

A choice of an `ask` is typed into the chat as its `call`, as if the
person had typed it.

## what the mod types

The mod gives a chat one prompt at a time with `hc send` (a bracketed
paste, so a prompt of many lines is still one). A prompt is the
person's words, after a line for each file they attach and then a line
for each comment they make, in this order:

- `[attach PATH]`: a file the prompt carries, PATH as `cosmic agent
  herdr attach` printed it (its `paths`).
- `[point PATH X Y] WORDS`: a comment on the image at PATH, at pixel X,
  Y (from the top left), its words to the line's end. PATH is a file
  the chat can read: an attached copy, or an image of the chat's view.
- `[note PATH START STOP "QUOTE"] WORDS`: a comment on bytes START
  (from 0) to STOP (not included) of the text file at PATH, which held
  QUOTE (a JSON string) when the person chose it: the chat finds QUOTE
  again where the file has changed since. A line without QUOTE is
  older and still read.
- `[quote WHO "WORDS"] WORDS`: a comment on words of the chat's own
  (WHO is `reply` or `prompt`; the quoted words a JSON string).

A function typed alone (`/allow 1`) carries no such lines. The chat
reads them, whatever kind of agent answers ([`HerdrView.input`] says
how); the mod writes nothing else into a prompt. `input` below is what
the chat reads of one.

## schema

```teal file=contract/schema.json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "cosmic-herdr/10",
  "title": "What cosmic gives the herdr mod and layout",
  "description": "The contract between cosmic and the herdr kit: see doc/guides/herdr-contract.md.",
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
            "$ref": "#/$defs/function"
          },
          "description": "The line's functions before any chat's view says, and those an older chat's view lacks."
        },
        "line_keys": {
          "type": "object",
          "description": "The keys that edit the line, as readline has them (cmd.cosmic.agent.line_keys): a chord (ctrl-f, alt-backspace) and its edit's readline name. The terminal chat reads the same table.",
          "additionalProperties": {
            "enum": [
              "forward-char", "backward-char", "beginning-of-line", "end-of-line", "forward-word", "backward-word",
              "delete-char", "backward-delete-char", "kill-line", "unix-line-discard", "unix-word-rubout", "kill-word",
              "backward-kill-word", "yank", "transpose-chars", "previous-history", "next-history"
            ]
          }
        },
        "sky": {
          "type": "number",
          "description": "For looking only: a context share the stars show, whatever the chat's."
        }
      }
    },
    "argv": {
      "type": "array",
      "items": {
        "type": "string"
      },
      "minItems": 1
    },
    "function": {
      "description": "One of the line's functions. act says what the mod does: new (start a chat with argv, the rest of the line its first prompt), help (the same, with first where the line has no more), go, agents, spaces, space, folder, stop, run, rename, close, theme, zoom, settings, shell (the mod's own, with herdr's commands), send (type the line into the chat).",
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
          "pattern": "^/[a-z]+$"
        },
        "act": {
          "enum": [
            "new",
            "help",
            "go",
            "agents",
            "spaces",
            "space",
            "folder",
            "stop",
            "send",
            "run",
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
        "reuse": {
          "description": "A new chat's function in a view: the chat on screen is empty and of the kind argv starts, so the mod types the rest of the line into it rather than start another.",
          "const": true
        },
        "first": {
          "type": "string"
        }
      }
    },
    "input": {
      "description": "What a chat reads of a prompt the mod types (see what the mod types): the attached paths, the comments, and the person's own words.",
      "type": "object",
      "additionalProperties": false,
      "required": ["attach", "comments", "text"],
      "properties": {
        "attach": { "type": "array", "items": { "type": "string", "pattern": "^/" } },
        "comments": {
          "type": "array",
          "items": {
            "oneOf": [
              {
                "type": "object",
                "additionalProperties": false,
                "required": ["kind", "path", "x", "y", "text"],
                "properties": {
                  "kind": { "const": "point" },
                  "path": { "type": "string", "pattern": "^/" },
                  "x": { "type": "integer", "minimum": 0 },
                  "y": { "type": "integer", "minimum": 0 },
                  "text": { "type": "string" }
                }
              },
              {
                "type": "object",
                "additionalProperties": false,
                "required": ["kind", "path", "start", "stop", "text"],
                "properties": {
                  "kind": { "const": "note" },
                  "path": { "type": "string", "pattern": "^/" },
                  "start": { "type": "integer", "minimum": 0 },
                  "stop": { "type": "integer", "minimum": 0 },
                  "quote": { "type": "string" },
                  "text": { "type": "string" }
                }
              },
              {
                "type": "object",
                "additionalProperties": false,
                "required": ["kind", "who", "quote", "text"],
                "properties": {
                  "kind": { "const": "quote" },
                  "who": { "enum": ["reply", "prompt"] },
                  "quote": { "type": "string" },
                  "text": { "type": "string" }
                }
              }
            ]
          }
        },
        "text": { "type": "string" }
      }
    },
    "view": {
      "description": "<name>.json: one chat, all the mod draws of it. Written whole, atomically, under 900 KB.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "v",
        "terminal",
        "title",
        "agent",
        "place",
        "state",
        "updated",
        "functions",
        "entries",
        "earlier"
      ],
      "properties": {
        "v": {
          "const": 2
        },
        "terminal": {
          "type": "string",
          "description": "The chat's herdr address."
        },
        "session": {
          "type": "integer",
          "description": "cosmic's session number (chat mode)."
        },
        "title": {
          "type": "string"
        },
        "agent": {
          "type": "string",
          "description": "Who answers, as the person calls it: cosmic, or Claude Code in bridge mode. The mod shows it and never compares it."
        },
        "empty": {
          "description": "The chat has nothing to show yet: no entries, no turn, nothing failed or waiting. The mod draws its empty screen, and closes it when the person goes to another chat.",
          "const": true
        },
        "about": {
          "type": "string",
          "description": "What the chat works on, one line: the person's last prompt. The lists show it under the title."
        },
        "place": {
          "type": "string",
          "description": "The last name of the chat's folder."
        },
        "model": {
          "type": "string"
        },
        "model_name": {
          "type": "string",
          "description": "The model as people say it (Opus 5.5 for claude-opus-5-5): what the mod shows."
        },
        "effort": {
          "type": "string"
        },
        "state": {
          "enum": [
            "idle",
            "working",
            "blocked",
            "error",
            "ended"
          ]
        },
        "error": {
          "type": "string",
          "description": "Why the last turn failed."
        },
        "error_detail": {
          "type": "string",
          "description": "The whole failure, which the mod folds under Details; error is its one sentence."
        },
        "note": {
          "type": "string",
          "description": "A quiet line that is no message or failure (\"stopped\")."
        },
        "doing": {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "word",
            "at"
          ],
          "description": "While the turn waits on the model with nothing else moving (no words streaming, no run going): the mod draws word at the log's end, softly breathing, with the seconds since at counting up.",
          "properties": {
            "word": {
              "type": "string",
              "description": "What the turn does, as the person reads it: Thinking."
            },
            "at": {
              "type": "integer",
              "description": "When it began, seconds since 1970."
            }
          }
        },
        "ask": {
          "$ref": "#/$defs/ask"
        },
        "context": {
          "$ref": "#/$defs/context"
        },
        "functions": {
          "type": "array",
          "items": {
            "$ref": "#/$defs/function"
          }
        },
        "perf": {
          "$ref": "#/$defs/perf"
        },
        "updated": {
          "type": "integer",
          "description": "When it was written, seconds since 1970."
        },
        "done": {
          "type": "integer",
          "description": "When the chat's last turn ended (its last message), seconds since 1970: the lists' time, as how long ago (\"3m\"). Absent while a turn runs, or before the first; the lists then say \"now\", or use herdr's time."
        },
        "entries": {
          "type": "array",
          "items": {
            "$ref": "#/$defs/entry"
          }
        },
        "earlier": {
          "type": "boolean",
          "description": "Whether older entries are left out: with pages, between the last page and these entries."
        },
        "pages": {
          "type": "array",
          "description": "The pages of the older turns, oldest first; none while the chat is short.",
          "items": {
            "$ref": "#/$defs/page_ref"
          }
        }
      }
    },
    "page_ref": {
      "description": "A page as the view lists it: its file beside the view, how many entries it holds, its size.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "file",
        "entries",
        "bytes"
      ],
      "properties": {
        "file": {
          "type": "string",
          "pattern": "^[A-Za-z0-9_-]+\\.p[0-9]+\\.json$"
        },
        "entries": {
          "type": "integer"
        },
        "bytes": {
          "type": "integer"
        }
      }
    },
    "page": {
      "description": "<name>.p<n>.json: whole turns of a long chat, written once, under 900 KB.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "v",
        "entries",
        "earlier"
      ],
      "properties": {
        "v": {
          "const": 1
        },
        "entries": {
          "type": "array",
          "items": {
            "$ref": "#/$defs/entry"
          }
        },
        "earlier": {
          "type": "boolean",
          "description": "Whether entries older than its own are left out (the first page's says so for the chat)."
        }
      }
    },
    "context": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "target",
        "share",
        "label"
      ],
      "properties": {
        "target": {
          "type": "integer",
          "description": "The session length to aim for, tokens."
        },
        "share": {
          "type": "number",
          "description": "How full the context is, as a share of target (0.25)."
        },
        "label": {
          "type": "string",
          "description": "That in words: \"context 25% of 250k\"."
        }
      }
    },
    "perf": {
      "description": "What writing views costs, for the mod's lag and perf files.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "seq",
        "at_ms"
      ],
      "properties": {
        "seq": {
          "type": "integer",
          "description": "Counts the views and live files written: a live file is shown only while its seq is above the view's."
        },
        "at_ms": {
          "type": "integer",
          "description": "When it was written, ms since 1970."
        },
        "before_bytes": {
          "type": "integer"
        },
        "before_ms": {
          "type": "number"
        }
      }
    },
    "ask": {
      "description": "What waits for the person (bridge mode: a permission Claude Code asks for). The mod sends a choice's call as if typed; a line typed instead answers it in words.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "n",
        "tool",
        "summary",
        "code",
        "choices",
        "waiting",
        "typing"
      ],
      "properties": {
        "n": {
          "type": "integer"
        },
        "tool": {
          "type": "string"
        },
        "summary": {
          "type": "string"
        },
        "code": {
          "$ref": "#/$defs/code"
        },
        "choices": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": [
              "label",
              "call"
            ],
            "properties": {
              "label": {
                "type": "string"
              },
              "call": {
                "type": "string",
                "pattern": "^/(allow|always|deny|answer) [0-9]+( [0-9]+)?$",
                "description": "Typed into the chat as the answer: /allow N, /always N, /deny N, /answer N OPTION."
              }
            }
          }
        },
        "waiting": {
          "type": "integer",
          "description": "How many asks wait, this one first."
        },
        "typing": {
          "type": "string",
          "description": "The line's placeholder while it waits."
        }
      }
    },
    "code": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "lang",
        "text"
      ],
      "properties": {
        "lang": {
          "type": "string"
        },
        "text": {
          "type": "string"
        }
      }
    },
    "part": {
      "description": "A piece of a text: prose (Markdown) or a fenced code block, its language as herdr's editor names it.",
      "oneOf": [
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "text"
          ],
          "properties": {
            "kind": {
              "const": "text"
            },
            "text": {
              "type": "string"
            }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "lang",
            "text"
          ],
          "properties": {
            "kind": {
              "const": "code"
            },
            "lang": {
              "type": "string"
            },
            "text": {
              "type": "string"
            }
          }
        }
      ]
    },
    "parts": {
      "type": "array",
      "items": {
        "$ref": "#/$defs/part"
      }
    },
    "file": {
      "description": "A file a prompt attaches, or an image the chat shows (a reply names it, a run holds it), shown as a chip: never its bytes.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "name",
        "path",
        "kind",
        "size"
      ],
      "properties": {
        "name": {
          "type": "string"
        },
        "path": {
          "type": "string",
          "description": "Where the chat reads it, for the chip's tooltip."
        },
        "kind": {
          "enum": [
            "image",
            "text",
            "file"
          ],
          "description": "image (sent as an image), text (its words in the prompt) or file (named only)."
        },
        "size": {
          "type": "string",
          "description": "Its size in words: 4 KB."
        },
        "why": {
          "type": "string",
          "description": "Why the chat could not read it."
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
    "point": {
      "description": "A comment on an image, a text file or the chat's own words: n its number in the prompt, text its words. On an image (path, name), x and y the pixel it points at in the image's own pixels; on a text file (kind text, path, name), line and last_line the lines it covers and quote the words it is on, cut; on the chat (kind chat, no path), who says whose words (reply or prompt) and quote the words, cut.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "n",
        "text"
      ],
      "properties": {
        "n": {
          "type": "integer"
        },
        "path": {
          "type": "string"
        },
        "name": {
          "type": "string"
        },
        "x": {
          "type": "integer"
        },
        "y": {
          "type": "integer"
        },
        "text": {
          "type": "string"
        },
        "kind": {
          "enum": [
            "text",
            "chat"
          ]
        },
        "who": {
          "enum": [
            "reply",
            "prompt"
          ]
        },
        "line": {
          "type": "integer"
        },
        "last_line": {
          "type": "integer"
        },
        "quote": {
          "type": "string"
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
    "doc": {
      "description": "`cosmic agent herdr doc PATH`: the text file the reader opens, as it is now (mtime in ms, to tell a change). kind markdown is drawn as Markdown; code is highlighted as lang; text is plain. A file that cannot be opened gives error instead.",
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
        "error": {
          "type": "string"
        }
      }
    },
    "asset": {
      "type": "string",
      "description": "Where herdr's image() finds an image cosmic copied: a path under herdr-app's home. The mod opens an image only where it has one, and never makes one of a path.",
      "pattern": "^cosmic-files/"
    },
    "run": {
      "description": "One tool call: its first line, its code, what it gave, when it began and how long it took.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "kind",
        "id",
        "status",
        "summary",
        "code"
      ],
      "properties": {
        "kind": {
          "const": "run"
        },
        "id": {
          "type": "string"
        },
        "status": {
          "enum": [
            "running",
            "ran",
            "failed",
            "stopped"
          ]
        },
        "summary": {
          "type": "string"
        },
        "code": {
          "$ref": "#/$defs/code"
        },
        "output": {
          "type": "string"
        },
        "reason": {
          "type": "string",
          "description": "Why a failed run failed, in a few words."
        },
        "at": {
          "type": "integer"
        },
        "took": {
          "type": "string",
          "description": "\"<1s\", \"4s\", \"2m\"."
        },
        "asked": {
          "type": "string",
          "description": "How the person answered its permission ask: \"you allowed\"."
        },
        "files": {
          "type": "array",
          "description": "Image files it names or holds, which cosmic copied: chips that pop out.",
          "items": {
            "$ref": "#/$defs/file"
          }
        }
      }
    },
    "entry": {
      "description": "One thing in the log. Each has an id that stays while the chat grows.",
      "oneOf": [
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "id",
            "parts"
          ],
          "description": "The person's prompt; asked: the run whose ask these words answer; steered: sent during a turn, it came beside a tool result and steered the turn; waiting: sent, not yet taken (bridge mode).",
          "properties": {
            "kind": {
              "const": "you"
            },
            "steered": {
              "const": true
            },
            "waiting": {
              "const": true
            },
            "id": {
              "type": "string"
            },
            "parts": {
              "$ref": "#/$defs/parts"
            },
            "at": {
              "type": "integer"
            },
            "files": {
              "type": "array",
              "items": {
                "$ref": "#/$defs/file"
              }
            },
            "points": {
              "type": "array",
              "description": "The prompt's comments on images, in order: chips that pop their image out with its pins.",
              "items": {
                "$ref": "#/$defs/point"
              }
            },
            "asked": {
              "type": "string"
            }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "id",
            "parts"
          ],
          "description": "The model's words.",
          "properties": {
            "kind": {
              "const": "said"
            },
            "id": {
              "type": "string"
            },
            "parts": {
              "$ref": "#/$defs/parts"
            },
            "files": {
              "type": "array",
              "description": "Image files it names or holds, which cosmic copied: chips that pop out.",
              "items": {
                "$ref": "#/$defs/file"
              }
            }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "id",
            "text"
          ],
          "description": "herdr's note about one of the chat's helpers, in herdr's words, drawn quiet.",
          "properties": {
            "kind": {
              "const": "note"
            },
            "id": {
              "type": "string"
            },
            "text": {
              "type": "string"
            },
            "at": {
              "type": "integer"
            }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "id"
          ],
          "description": "A picture in the conversation that no prompt attached (a tool's result, a screenshot Claude Code read): file is its copy, a chip that pops out; without one (cosmic could not copy it) only the word.",
          "properties": {
            "kind": {
              "const": "picture"
            },
            "id": {
              "type": "string"
            },
            "file": {
              "$ref": "#/$defs/file"
            }
          }
        },
        {
          "$ref": "#/$defs/run"
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": [
            "kind",
            "id",
            "title",
            "runs"
          ],
          "description": "Runs side by side, folded: \"Ran 3 actions\"; note \"1 failed\"; asked the answers given. While running (a run goes, or they are the last thing of a turn still going) the title is \"Running actions\", with no count, note or took, so it settles once.",
          "properties": {
            "kind": {
              "const": "runs"
            },
            "running": {
              "type": "boolean"
            },
            "id": {
              "type": "string"
            },
            "title": {
              "type": "string"
            },
            "note": {
              "type": "string"
            },
            "asked": {
              "type": "string"
            },
            "at": {
              "type": "integer"
            },
            "took": {
              "type": "string"
            },
            "runs": {
              "type": "array",
              "items": {
                "$ref": "#/$defs/run"
              }
            }
          }
        }
      ]
    },
    "live": {
      "description": "<name>.live.json: the model's words streaming in, beside the view; empty when none stream. A code block not closed yet is held back: holding counts its lines.",
      "type": "object",
      "additionalProperties": false,
      "required": [
        "v",
        "seq",
        "at_ms",
        "parts",
        "holding"
      ],
      "properties": {
        "v": {
          "const": 1
        },
        "seq": {
          "type": "integer"
        },
        "at_ms": {
          "type": "integer"
        },
        "parts": {
          "$ref": "#/$defs/parts"
        },
        "holding": {
          "type": "integer"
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
          "required": ["path", "asset", "width", "height"],
          "properties": {
            "path": { "type": "string" },
            "asset": { "$ref": "#/$defs/asset" },
            "width": { "type": "integer" },
            "height": { "type": "integer" }
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": ["path", "error"],
          "properties": {
            "path": { "type": "string" },
            "error": { "type": "string" }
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

A chat's view, its state idle:

```teal file=contract/01-view.json
{
  "v": 2,
  "terminal": "t7",
  "session": 12,
  "title": "fix the login bug",
  "agent": "cosmic",
  "about": "the session cookie expires too soon",
  "place": "shop",
  "model": "claude-sonnet-5-5",
  "model_name": "Sonnet 5.5",
  "effort": "medium",
  "state": "idle",
  "context": {
    "target": 250000,
    "share": 0.12,
    "label": "context 12% of 250k"
  },
  "functions": [
    {
      "call": "/new",
      "act": "new",
      "about": "Start a chat; the rest of the line is its first prompt",
      "word": "may",
      "argv": [
        "cosmic",
        "agent",
        "new",
        "--kind",
        "cosmic",
        "--model",
        "claude-sonnet-5-5",
        "--effort",
        "medium"
      ]
    },
    {
      "call": "/help",
      "act": "help",
      "about": "ask a new chat about cosmic and herdr",
      "argv": [
        "cosmic",
        "agent",
        "chat",
        "--new",
        "--role",
        "herdr-help",
        "--model",
        "claude-sonnet-5-5",
        "--effort",
        "medium"
      ],
      "first": "How do I use cosmic in herdr? Show me around."
    }
  ],
  "perf": {
    "seq": 41,
    "at_ms": 1796528000123,
    "before_bytes": 5120,
    "before_ms": 0.21
  },
  "updated": 1796528000,
  "done": 1796527990,
  "entries": [
    {
      "kind": "you",
      "id": "1",
      "parts": [
        {
          "kind": "text",
          "text": "the session cookie expires too soon"
        }
      ],
      "at": 1796527900,
      "files": [
        {
          "name": "shot.png",
          "path": "/home/me/.local/share/cosmic/agent/herdr-files/1/shot.png",
          "kind": "image",
          "size": "20 KB",
          "width": 800,
          "height": 600,
          "asset": "cosmic-files/1/shot.png"
        }
      ]
    },
    {
      "kind": "said",
      "id": "2.1",
      "parts": [
        {
          "kind": "text",
          "text": "Looking at the cookie code."
        }
      ]
    },
    {
      "kind": "runs",
      "id": "g2.2",
      "title": "Ran 2 actions",
      "note": "1 failed",
      "at": 1796527905,
      "took": "3s",
      "runs": [
        {
          "kind": "run",
          "id": "2.2",
          "status": "ran",
          "summary": "grep -rn maxAge src",
          "code": {
            "lang": "lua",
            "text": "print(Host.bash(\"grep -rn maxAge src\"))"
          },
          "output": "src/session.lua:12: maxAge = 60",
          "at": 1796527905,
          "took": "<1s"
        },
        {
          "kind": "run",
          "id": "2.3",
          "status": "failed",
          "summary": "run the tests",
          "code": {
            "lang": "sh",
            "text": "make test"
          },
          "output": "1 failed",
          "at": 1796527906,
          "took": "2s",
          "asked": "you allowed"
        }
      ]
    },
    {
      "kind": "note",
      "id": "3",
      "text": "t9 fixer exited (exit 0)",
      "at": 1796527950
    },
    {
      "kind": "said",
      "id": "4.1",
      "parts": [
        {
          "kind": "text",
          "text": "Fixed:"
        },
        {
          "kind": "code",
          "lang": "lua",
          "text": "maxAge = 3600"
        }
      ]
    }
  ],
  "earlier": false
}
```

A bridge's view while Claude Code asks to run a command:

```teal file=contract/02-view.json
{
  "v": 2,
  "terminal": "box/t3",
  "title": "tidy the README",
  "agent": "Claude Code",
  "place": "site",
  "model": "claude-opus-5-5",
  "model_name": "Opus 5.5",
  "state": "blocked",
  "ask": {
    "n": 1,
    "tool": "Bash",
    "summary": "rm -rf build",
    "code": {
      "lang": "sh",
      "text": "rm -rf build"
    },
    "choices": [
      {
        "label": "Allow",
        "call": "/allow 1"
      },
      {
        "label": "Always",
        "call": "/always 1"
      },
      {
        "label": "Deny",
        "call": "/deny 1"
      }
    ],
    "waiting": 1,
    "typing": "Or type what to do instead"
  },
  "functions": [
    {
      "call": "/allow",
      "act": "send",
      "about": "allow the ask (or ask N)"
    }
  ],
  "updated": 1796528100,
  "entries": [
    {
      "kind": "you",
      "id": "1",
      "parts": [
        {
          "kind": "text",
          "text": "tidy the README"
        }
      ]
    },
    {
      "kind": "run",
      "id": "2.1",
      "status": "running",
      "summary": "rm -rf build",
      "code": {
        "lang": "sh",
        "text": "rm -rf build"
      }
    }
  ],
  "earlier": false
}
```

A live file, three lines of a code block held back:

```teal file=contract/03-live.json
{
  "v": 1,
  "seq": 42,
  "at_ms": 1796528000300,
  "parts": [
    {
      "kind": "text",
      "text": "Here is the fix:"
    }
  ],
  "holding": 3
}
```

The layout's props:

```teal file=contract/04-layout_props.json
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
      "call": "/new",
      "act": "new",
      "about": "Start a chat; the rest of the line is its first prompt",
      "word": "may"
    }
  ]
}
```

What `cosmic agent herdr wait` prints:

```teal file=contract/05-wait.json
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

```teal file=contract/06-attach.json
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

```teal file=contract/07-toast.json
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

```teal file=contract/14-fetch.json
{
  "path": "/home/me/shop/shot.png",
  "asset": "cosmic-files/fetched/0f3a9c2b1d4e5f60718293a4/shot.png",
  "width": 1280,
  "height": 800
}
```

What `cosmic agent herdr folder ~/src/api` prints:

```teal file=contract/08-folder.json
{
  "folder": "/home/me/src/api"
}
```

What `cosmic agent herdr shell t7` prints:

```teal file=contract/09-shell.json
{
  "shell": "t12",
  "started": true
}
```

What `cosmic agent herdr doc /src/plan.md` prints:

```teal file=contract/10-doc.json
{
  "path": "/src/plan.md",
  "name": "plan.md",
  "kind": "markdown",
  "text": "# Plan\n\nship it\n",
  "lines": 3,
  "mtime": 1796528000123
}
```

A long chat's view, its older turns in two pages:

```teal file=contract/11-view.json
{
  "v": 2,
  "terminal": "t7",
  "title": "Fix the cookie banner",
  "agent": "cosmic",
  "place": "shop",
  "state": "idle",
  "functions": [],
  "updated": 1796528200,
  "entries": [
    {
      "kind": "you",
      "id": "241",
      "parts": [
        {
          "kind": "text",
          "text": "and on mobile?"
        }
      ]
    }
  ],
  "earlier": false,
  "pages": [
    {
      "file": "t7.p1.json",
      "entries": 118,
      "bytes": 131072
    },
    {
      "file": "t7.p2.json",
      "entries": 96,
      "bytes": 129544
    }
  ]
}
```

Its second page, cut short here (a page holds whole turns):

```teal file=contract/12-page.json
{
  "v": 1,
  "entries": [
    {
      "kind": "you",
      "id": "130",
      "parts": [
        {
          "kind": "text",
          "text": "now the footer"
        }
      ]
    },
    {
      "kind": "said",
      "id": "131.1",
      "parts": [
        {
          "kind": "text",
          "text": "Done: the footer stays under the banner."
        }
      ]
    }
  ],
  "earlier": false
}
```

What a chat reads of a prompt with a file, a comment on it and one on
the last reply, typed as `[attach /home/me/shot.png]`, `[point
/home/me/shot.png 640 200] bluer here`, `[quote reply "the banner"]
which banner?` and `fix the colors`, each on its own line:

```teal file=contract/13-input.json
{
  "attach": [
    "/home/me/shot.png"
  ],
  "comments": [
    {
      "kind": "point",
      "path": "/home/me/shot.png",
      "x": 640,
      "y": 200,
      "text": "bluer here"
    },
    {
      "kind": "quote",
      "who": "reply",
      "quote": "the banner",
      "text": "which banner?"
    }
  ],
  "text": "fix the colors"
}
```

## checking it

Each example above is a file named after its part. This compiles the
schema and holds each example to its part:

```teal
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local JsonSchema = require("cosmic.jsonschema")

local schema = Json.decode_object(assert(Fs.read(tmp .. "/contract/schema.json")))!
local defs = assert(Json.object_of(schema["$defs"]))
assert(JsonSchema.compile(schema))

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

Then it holds to the schema what cosmic itself makes, with
[`cmd.cosmic.agent.herdr_view`], the module that makes all of it. A
chat's view, in each state, with each kind of entry: a prompt with
files, prose and code, runs that pass and fail, a picture, herdr's note
about a helper, a permission answered in words, and a run still going:

```teal continue
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local copy = "/home/me/.local/share/cosmic/agent/herdr-files/1-1/shot.png"
local function use(id: string, name: string, input: {string: Json.Value}): Json.Value
  return { type = "tool_use", id = id, name = name, input = input }
end
local function image(): Json.Value
  return { type = "image", source = { type = "base64", media_type = "image/png", data = "AAAA" } }
end
local messages: {Json.Value} = {
  { role = "user", content = Json.array({ { type = "text", text = "[attached image " .. copy ..
    " (PNG, 1280x800, 20 KB)]\n[attached file /a/b.bin (2 MB, not text)]\nfix the cookie" }, image() }) },
  { role = "assistant", content = Json.array({ { type = "text", text = "Looking:\n```lua\nlocal x = 1\n```" },
    use("a", "run", { code = "print(1)", reply = "Done." }), use("b", "run", { code = "error('x')" }) }) },
  { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "a", content = "1\n" },
    { type = "tool_result", tool_use_id = "b", content = "x", is_error = true } }) },
  { role = "assistant", content = Json.array({ image() }) },
  { role = "user", content = "<hc>t9 fixer exited (exit 0). Read: hc read t9</hc>" },
  { role = "assistant", content = Json.array({ use("c", "Bash", { command = "rm -rf build",
    description = "Clear the build" }) }) },
  { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "c", is_error = true,
    content = "The person denied this: use make clean" } }) },
  { role = "assistant", content = Json.array({ use("d", "run", { code = "os.exit(0)" }) }) },
}
local asked: {string: Json.Value} = { c = { answer = "denied", said = "use make clean", at = 9 } }
local perf: {string: Json.Value} = { seq = 2, at_ms = 1796528000123, before_bytes = 5120, before_ms = 0.21 }
for _, state in ipairs({ "working", "idle", "error", "ended" }) do
  holds("view", HerdrView.view({ terminal = "box/t7", session = 4, cwd = "/src/shop", model = "claude-sonnet-4-5",
    effort = "high", state = state, error = "no key", note = "stopped", messages = messages,
    ats = { 100, 101, 102, 103, 104, 105, 106, 107 }, asked = asked, dropped = 2, context = 52000,
    target = 250000 }, 1796528000, perf), state)
end
holds("view", HerdrView.view({ terminal = "t1", cwd = "/", state = "idle", messages = {} }, 1), "a new chat")
-- With pictures: a picture's copy, the image files a reply names and a run's output names, as chips.
local seen = "/home/me/.local/share/cosmic/agent/herdr-files/seen/ab12/shot.png"
local function kept(name: string): HerdrView.File
  return { name = name, path = seen, kind = "image", size = "20 KB", why = "", width = 1280, height = 800 }
end
holds("view", HerdrView.view({ terminal = "t2", cwd = "/src", state = "idle", messages = {
  { role = "user", content = "[comments on image " .. seen .. " (1280x800)]\n1. at x=640, y=200 (50% across, 25% down): " ..
    "bluer here\n[comments on file /src/plan.md (40 lines)]\n2. lines 3-4, on \"ship it\": why?\n" ..
    "[comments on this chat]\n3. on your reply, \"It is blue\": bluer\ndraw it" },
  { role = "assistant", content = Json.array({ use("e", "run", { code = "draw()" }) }) },
  { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "e", content = "wrote /tmp/a.png" } }) },
  { role = "assistant", content = Json.array({ { type = "text", text = "It is at /tmp/a.png." }, image() }) },
} }, 1, nil, { block = function(_m: string, _d: string): HerdrView.File return kept("") end,
  path = function(_p: string): HerdrView.File return kept("a.png") end }), "a view with pictures")
holds("doc", HerdrView.doc("/src/plan.md", "# Plan\n\nship it\n", "", 1796528000123), "a Markdown file")
holds("doc", HerdrView.doc("/src/a.tl", "local x = 1\n", "", 1), "a code file")
holds("doc", HerdrView.doc("/src/gone.md", nil, "no such file", 0), "a file not there")
holds("live", HerdrView.live("Here:\n```sh\nls", 3, 1796528000300), "a live file")
-- A long chat: its whole turns before the last go to pages, and its view lists them and draws the rest.
local long: mut {Json.Value} = {}
for i = 1, 14 do
  long[#long + 1] = { role = "user", content = "turn " .. tostring(i) }
  long[#long + 1] = { role = "assistant", content = Json.array({ { type = "text", text = string.rep("words ", 4000) } }) }
end
local chat: HerdrView.View = { terminal = "t7", cwd = "/src/shop", state = "idle", messages = long }
local sealed = 0
local made: mut {Json.Value} = {}
while true do
  local page = HerdrView.next_page(chat, sealed)
  if page == nil then break end
  holds("page", page.text, "a page")
  local ref: Json.Value = { file = HerdrView.page_name("t7", #made + 1), entries = page.entries, bytes = #page.text }
  made[#made + 1] = ref
  sealed = page.last
end
assert(#made == 2 and sealed == 24, "two pages of whole turns: " .. tostring(#made) .. " " .. tostring(sealed))
local paged = HerdrView.view({ terminal = "t7", cwd = "/src/shop", state = "idle", messages = long, sealed = sealed,
  pages = made }, 1)
holds("view", paged, "a view with pages")
assert(#assert(Json.array_of(Json.decode_object(paged)!["entries"])) == 4, "the view draws the turns since")
print("chat views")
```

A bridge's view, with a permission and then a question waiting:

```teal continue
local ask = assert(HerdrView.BRIDGE.ask)
local bash = ask("Bash", { command = "echo hi > f.txt", description = "Write f.txt" }, 1, true, 2)
local question = ask("AskUserQuestion", { questions = { { question = "Which?",
  options = { { label = "Red" }, { label = "Blue" } } } } }, 2, false, 1)
for _, one in ipairs({ bash, question }) do
  holds("view", HerdrView.view({ terminal = "t4", cwd = "/src", state = "working", messages = messages,
    ask = one, kind = HerdrView.BRIDGE, program = "/usr/bin/cosmic", model = "claude-opus-5-5" }, 1), "a bridge")
end
print("bridge views")
```

The layout `cosmic agent herdr` installs gives the mod the contract's
props, and the mod's source names no path of cosmic's, no words herdr
meant for the model, and no kind of agent:

```teal continue
local kit = "cmd/cosmic/static/herdr"
local layout = Json.decode_object(HerdrView.layout(assert(Fs.read(kit .. "/layout.json")),
  "/home/me/.local/share/cosmic/agent/herdr", "cosmic"))!
local block = assert(Json.object_of(assert(Json.array_of(layout["children"]))[1]))
local content = assert(Json.object_of(block["content"]))
assert(content["mod"] == "cosmic")
holds("layout_props", content["props"]!, "the layout's props")
local main = assert(Fs.read(kit .. "/main.js"))
for _, below in ipairs({ "/agent/", ".local/share", "hc read" }) do
  assert(main:find(below, 1, true) == nil, "main.js reaches below the contract: " .. below)
end
-- Nor does it know a kind of agent: it never makes a chat's command line, compares who answers, or names the
-- program or app by a word of its own (the layout and the views give them).
for _, kind in ipairs({ '"--kind"', '"--model"', '"--effort"', 'agent === "', 'agent !== "', 'agent ?? "cosmic"', '"claude',
    'exec("cosmic"', 'a.app === "' }) do
  assert(main:find(kind, 1, true) == nil, "main.js knows a kind of agent: " .. kind)
end
print("layout")
```

What `cosmic agent herdr wait` and `cosmic agent herdr attach` print:

```teal continue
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
local typed = HerdrView.input("[attach /home/me/shot.png]\n[point /home/me/shot.png 640 200] bluer here\n" ..
  '[quote reply "the banner"] which banner?\nfix the colors')
holds("input", HerdrView.input("[note /home/me/plan.md 3 9] why?\nok"), "a note")
holds("input", HerdrView.input('[note /home/me/plan.md 3 9 "ship it"] why?\nok'), "a note with its words")
holds("input", typed, "input")
local example = Json.decode_object(assert(Fs.read(tmp .. "/contract/13-input.json")))!
assert(Json.encode(typed) == Json.encode(example), "the input example is what the chat reads of its line")
print("commands")
```

```output
01-view.json
02-view.json
03-live.json
04-layout_props.json
05-wait.json
06-attach.json
07-toast.json
08-folder.json
09-shell.json
10-doc.json
11-view.json
12-page.json
13-input.json
14-fetch.json
chat views
bridge views
layout
commands
```

[`cmd.cosmic.agent.herdr_view`]: ../../cmd/cosmic/agent/herdr_view.tl
[`Herdr.KIT_VERSION`]: ../../cmd/cosmic/agent/herdr.tl
[`HerdrView.input`]: ../../cmd/cosmic/agent/herdr_view.tl
