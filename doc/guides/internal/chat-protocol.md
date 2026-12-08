# the chat protocol

What the cosmic bridge writes for a frontend, and what it reads back.
Below the bridge is an agent (cosmic, or Claude Code), each speaking
its own protocol; the bridge keeps one chat per agent process and writes
that chat as the files named here. Above it is a frontend: the herdr
kit ([the herdr contract](herdr-contract.md)), or any other that reads
these files and types prompts. A frontend needs nothing below this
page: what a chat is, how it is cut into entries, what its title or
state is, and which of its functions the line offers are all the
bridge's. The bridge names no frontend; a frontend names no kind of
agent.

To put another agent under the bridge, see [adding an agent under the
bridge](../chat-backends.md).

This page enforces itself. Its schema is Teal,
[`cmd.cosmic.agent.chat_schema`], and its examples are files of one
doctest. The code at the end holds each example to its part, then
builds with [`cmd.cosmic.agent.chat_view`] (the one module that makes
all of it) views of a chat and of a bridge, the live file, pages and
what a chat reads of a typed prompt, and holds each of those to the
schema too. Each object is closed: a field the bridge adds must be
added to the schema first, or the doctest fails.

## the parts

- **The view** (`view`): one JSON file for each chat, everything a
  frontend draws of it but the older turns its `pages` hold. It is
  written whole and atomically, and stays under 900 KB (a frontend
  reads at most 1 MiB), dropping the oldest entries (`earlier` says
  so). Its `entries` are the log since its pages; its `functions` the
  chat's own; `ask` what waits for the person; `context` how full the
  context is; `link` the link to the agent where it is not up (a
  remote service's stream that broke); `perf` when it was written.
- **The pages** (`page`): a long chat's older turns, whole turns about
  128 KB at a time, oldest first, as the view's `pages` lists them. Each
  is written once, before the view that lists it, and never changes, so
  a frontend reads one only when the person scrolls back to it, and
  keeps it. A page's entries come right before the next page's, the
  last page's right before the view's, with the ids they had in the
  view. The first page's `earlier` says whether entries older than its
  own are left out.
- **The live file** (`live`): the model's words streaming in, at most
  every 150 ms, beside the view. A frontend shows it only while its
  `seq` is above the view's `perf.seq`. An empty file is no stream.
- **The input** (`input`): what the chat reads of a prompt a frontend
  types (below).

## where the files are

A frontend names each chat (herdr: by its terminal's address, as
`HC_TERMINAL_ID` gives it), and the chat names its files after that
name, with each character outside `[A-Za-z0-9_-]` made `_`: `t7`,
`box_t3`. Its view is `<name>.json`, its live file `<name>.live.json`
and its pages `<name>.p1.json`, `<name>.p2.json` and on, in the folder
the frontend gives (herdr: the layout's `dir`).

A frontend other than herdr starts a chat (`cosmic agent chat`, or
`cosmic agent bridge` for Claude Code) with `COSMIC_CHAT_DIR` (an
absolute folder) and `COSMIC_CHAT_NAME` set: the chat writes its files
there, under that name, and types its prompts on the chat's standard
input. Such a frontend hears nothing else; herdr also hears what the
chat does (OSC 7501) and how to start it again (OSC 7577).

## what a frontend does with a function

A view's `functions` are the chat's own. A frontend lists them first
and may add its own after them, leaving out a call the chat has. A
function's `act` says what a frontend does when the line runs it:

- `new`: start a chat. Its first argument (`agent`) picks what starts:
  the chosen choice's `argv`, the prompt argument its first prompt;
  where the choice is `reuse`, type the prompt into the chat on screen
  instead. The bridge writes each choice's `argv` whole (the chat's own
  kind first, a chat like the one on screen: its kind, model and
  effort); a frontend adds nothing to it. A function with no `args` (an
  older chat's) starts its own `argv`, the rest of the line its prompt.
- `send`: type the whole line into the chat, as a prompt.
- `stop`: stop the turn, however the frontend interrupts its chats.

A call may be two words (`/tab new`): the line takes the longest
call its words start with. A function's `args` are the words after the
call, in order; one that is `rest` takes the rest of the line. Where
the line runs a function with an argument it `required` missing, it
asks for each argument in turn, by its `ask`, offering its `choices`
(`value`, and `about` for a person); a choice typed or picked fills it.
Where an argument has `more`, a frontend may offer choices of its own
beside them (herdr: the agents its + menu starts, its themes). A
`secret` argument (an API key) shows as dots, as it is typed and
once given.

A choice of an `ask` is typed into the chat as its `call`, as if the
person had typed it. Its call names the ask by number and id
(`/allow 2@req-7`): a number alone starts at 1 again when the chat
starts again, so a choice of an ask that is gone answers nothing
rather than the ask that took its number.

## what a frontend types

A frontend gives a chat one prompt at a time, on its standard input (a
bracketed paste, so a prompt of many lines is still one). A prompt is
the person's words, after a line for each file they attach and then a
line for each comment they make, in this order:

- `[key K]`: first, where the frontend gives one: the prompt's key, K
  at most 64 of `[A-Za-z0-9_-]`, unique to the prompt (herdr: the time
  and a count). The view's `keys` lists it once the chat has the
  prompt, so a frontend that draws a prompt as it is sent knows when to
  stop, by its key and not its words or its clock. The prompt's entry
  carries it as `key`, the same while it waits and once taken (when its
  id changes), so a frontend keeps its rows by it. A prompt whose key
  came before does nothing: one sent twice (a send tried again) runs
  once, and a cloud agent is sent it under that key too. The chat keeps
  the keys across a restart or an upgrade (from the view it wrote). A
  first prompt given in the command line may carry its key the same way,
  as its first line (herdr adds a new chat's task as one argument).

- `[attach PATH]`: a file the prompt carries, PATH a file the chat can
  read.
- `[point PATH X Y] WORDS`: a comment on the image at PATH, at pixel X,
  Y (from the top left), its words to the line's end. PATH is a file
  the chat can read: an attached copy, or an image of the chat's view.
- `[note PATH START STOP "QUOTE"] WORDS`: a comment on bytes START
  (from 0) to STOP (not included) of the text file at PATH, which held
  QUOTE (a JSON string) when the person chose it: the chat finds QUOTE
  again, nearest START, where the file has changed since. QUOTE is at
  most 4096 bytes: a longer choice sends `""`, and the chat reads the
  bytes where they are now.
- `[quote WHO "WORDS"] WORDS`: a comment on words of the chat's own
  (WHO is `reply` or `prompt`; the quoted words a JSON string, at most
  300 characters, as the model is shown no more).
- `[re N] WORDS`: a reply in thread N of the chat's doc (`/doc`). With a
  doc, a `[note]` on the doc's file opens a thread, and other words are a
  comment on the whole doc. The chat numbers the threads, sends the agent
  what changed in the file since its last look, and puts the agent's
  `[re N]` answers in the threads: the view's `doc` holds them. A thread
  whose answer asks something is `asked`, and the chat reports itself
  blocked.

A function typed alone (`/allow 1`) carries no such lines, but a key. The chat
reads them, whatever kind of agent answers ([`ChatView.input`] says
how); a frontend writes nothing else into a prompt. `input` below is
what the chat reads of one.

## schema

The schema is [`cmd.cosmic.agent.chat_schema`]: JSON Schema (draft
2020-12, `$id` `cosmic-chat/1`) written in Teal with the builders of
[`cosmic.jsonschema.build`], a part to each `$defs` entry, each
object closed. Its words say what each field holds; this page says
how the parts fit together. A frontend in another language reads it
as JSON: `Json.encode(ChatSchema.SCHEMA)`.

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
      "call": "/tab new",
      "act": "new",
      "about": "Start an agent: which one, then its first prompt",
      "word": "must",
      "args": [
        {
          "name": "agent",
          "ask": "Which agent?",
          "required": true,
          "more": true,
          "choices": [
            {
              "value": "cosmic",
              "about": "cosmic's own agent, which runs Lua",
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
              "value": "claude",
              "about": "Claude Code, run by cosmic (bridge mode)",
              "argv": [
                "cosmic",
                "agent",
                "new",
                "--kind",
                "bridge"
              ]
            }
          ]
        },
        {
          "name": "prompt",
          "ask": "Its first prompt, or Enter for none",
          "rest": true
        }
      ]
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
        "call": "/allow 1@req-1"
      },
      {
        "label": "Always",
        "call": "/always 1"
      },
      {
        "label": "Deny",
        "call": "/deny 1@req-1"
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

A long chat's view, its older turns in two pages:

```teal file=contract/04-view.json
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

```teal file=contract/05-page.json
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

```teal file=contract/06-input.json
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
local ChatSchema = require("cmd.cosmic.agent.chat_schema")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local JsonSchema = require("cosmic.jsonschema")

local defs = ChatSchema.DEFS
assert(JsonSchema.compile(ChatSchema.SCHEMA))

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

Then it holds to the schema what the bridge itself makes, with
[`cmd.cosmic.agent.chat_view`], the module that makes all of it. A
chat's view, in each state, with each kind of entry: a prompt with
files, prose and code, runs that pass and fail, a picture, a
frontend's note about a helper, a permission answered in words, and a
run still going:

```teal continue
local ChatView = require("cmd.cosmic.agent.chat_view")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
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
  holds("view", ChatView.view({ terminal = "box/t7", session = 4, cwd = "/src/shop", model = "claude-sonnet-4-5",
    effort = "high", state = state, error = "no key", note = "stopped", messages = messages,
    ats = { 100, 101, 102, 103, 104, 105, 106, 107 }, asked = asked, dropped = 2, context = 52000,
    target = 250000 }, 1796528000, perf), state)
end
holds("view", ChatView.view({ terminal = "t1", cwd = "/", state = "idle", messages = {} }, 1), "a new chat")
holds("view", ChatView.view({ terminal = "t2", cwd = "/", state = "idle", messages = {},
  link = { state = "reconnecting", said = "Reconnecting to the service (try 2): connection refused", since = 1796528000 } },
  1796528004), "a stream that broke")
-- With pictures: a picture's copy, the image and text files a reply names and a run's output names, as chips.
local seen = "/home/me/.local/share/cosmic/agent/herdr-files/seen/ab12/shot.png"
local function kept(name: string): ChatView.File
  return { name = name, path = seen, kind = "image", size = "20 KB", why = "", width = 1280, height = 800 }
end
holds("view", ChatView.view({ terminal = "t2", cwd = "/src", state = "idle", messages = {
  { role = "user", content = "[comments on image " .. seen .. " (1280x800)]\n1. at x=640, y=200 (50% across, 25% down): " ..
    "bluer here\n[comments on file /src/plan.md (40 lines)]\n2. lines 3-4, on \"ship it\": why?\n" ..
    "[comments on this chat]\n3. on your reply, \"It is blue\": bluer\ndraw it" },
  { role = "assistant", content = Json.array({ use("e", "run", { code = "draw()" }) }) },
  { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "e", content = "wrote /tmp/a.png" } }) },
  { role = "assistant", content = Json.array({ { type = "text", text = "It is at /tmp/a.png." }, image() }) },
} }, 1, nil, { block = function(_m: string, _d: string): ChatView.File return kept("") end,
  path = function(_p: string): ChatView.File return kept("a.png") end }), "a view with pictures")
holds("live", ChatView.live("Here:\n```sh\nls", 3, 1796528000300), "a live file")
-- A long chat: its whole turns before the last go to pages, and its view lists them and draws the rest.
local long: mut {Json.Value} = {}
for i = 1, 14 do
  long[#long + 1] = { role = "user", content = "turn " .. tostring(i) }
  long[#long + 1] = { role = "assistant", content = Json.array({ { type = "text", text = string.rep("words ", 4000) } }) }
end
local chat: ChatView.View = { terminal = "t7", cwd = "/src/shop", state = "idle", messages = long }
local sealed = 0
local made: mut {Json.Value} = {}
while true do
  local page = ChatView.next_page(chat, sealed)
  if page == nil then break end
  holds("page", page.text, "a page")
  local ref: Json.Value = { file = ChatView.page_name("t7", #made + 1), entries = page.entries, bytes = #page.text }
  made[#made + 1] = ref
  sealed = page.last
end
assert(#made == 2 and sealed == 24, "two pages of whole turns: " .. tostring(#made) .. " " .. tostring(sealed))
local paged = ChatView.view({ terminal = "t7", cwd = "/src/shop", state = "idle", messages = long, sealed = sealed,
  pages = made }, 1)
holds("view", paged, "a view with pages")
assert(#assert(Json.array_of(Json.decode_object(paged)!["entries"])) == 4, "the view draws the turns since")
-- A view's functions are the chat's own: none of a frontend's.
for _, f in ipairs(Json.array_of(Json.decode_object(paged)!["functions"])!) do
  local act = Json.object_of(f)!["act"]
  assert(act == "new" or act == "send" or act == "stop", "a frontend's function in a view: " .. tostring(act))
end
print("chat views")
```

A bridge's view, with a permission and then a question waiting:

```teal continue
local ask = assert(Kinds.BRIDGE.ask)
local bash = ask("Bash", { command = "echo hi > f.txt", description = "Write f.txt" }, 1, true, 2)
local question = ask("AskUserQuestion", { questions = { { question = "Which?",
  options = { { label = "Red" }, { label = "Blue" } } } } }, 2, false, 1)
for _, one in ipairs({ bash, question }) do
  holds("view", ChatView.view({ terminal = "t4", cwd = "/src", state = "working", messages = messages,
    ask = one, kind = Kinds.BRIDGE, program = "/usr/bin/cosmic", model = "claude-opus-5-5" }, 1), "a bridge")
end
print("bridge views")
```

What a chat reads of a prompt a frontend types:

```teal continue
local typed = ChatView.input("[attach /home/me/shot.png]\n[point /home/me/shot.png 640 200] bluer here\n" ..
  '[quote reply "the banner"] which banner?\nfix the colors')
holds("input", ChatView.input('[note /home/me/plan.md 3 9 "ship it"] why?\nok'), "a note")
local keyed = ChatView.input("[key lq3x1]\nhi")
holds("input", keyed, "a keyed prompt")
assert(keyed["key"] == "lq3x1" and keyed["text"] == "hi", "a prompt's key is no words of it")
local with_keys = Json.decode_object(ChatView.view({ terminal = "t5", cwd = "/src", state = "working",
  keys = { "lq3x1" }, places = { [1] = "lq3x1" }, messages = { { role = "user", content = "hi", waiting = true } } }, 1))!
holds("view", with_keys, "a view with keys")
assert((Json.object_of((Json.array_of(with_keys["entries"]) or {})[1]) or {})["key"] == "lq3x1", "a prompt's entry has its key")
holds("input", typed, "input")
local example = Json.decode_object(assert(Fs.read(tmp .. "/contract/06-input.json")))!
assert(Json.encode(typed) == Json.encode(example), "the input example is what the chat reads of its line")
print("input")
```

```output
01-view.json
02-view.json
03-live.json
04-view.json
05-page.json
06-input.json
chat views
bridge views
input
```

[`ChatView.input`]: ../../../cmd/cosmic/agent/chat_view.tl
[`cmd.cosmic.agent.chat_schema`]: ../../../cmd/cosmic/agent/chat_schema.tl
[`cmd.cosmic.agent.chat_view`]: ../../../cmd/cosmic/agent/chat_view.tl
[`cosmic.jsonschema.build`]: ../../../cosmic/jsonschema/build.tl
