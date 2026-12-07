--- The herdr contract's schema, in Teal: what cosmic gives the herdr kit beyond the chat protocol
--- ([`cmd.cosmic.agent.chat_schema`]): the layout's props, herdr's functions, and what each `cosmic agent herdr`
--- command the mod runs prints (doc/guides/internal/herdr-contract.md says what each is for). A part names the chat
--- protocol's parts by `$ref` too: [`HerdrSchema.DEFS`] holds both. A field cosmic gives the kit goes here first, or
--- the guide's doctest fails.
--- @public

local ChatSchema = require("cmd.cosmic.agent.chat_schema")
local Json = require("cosmic.json")
local S = require("cosmic.jsonschema.build")

local record HerdrSchema
  --- The herdr parts alone: JSON Schema draft 2020-12, its `$id` cosmic-herdr/N.
  SCHEMA: S.Node
  --- The herdr parts and the chat protocol's, by name: what a herdr part's `$ref` reaches.
  DEFS: {string: Json.Value}
end

HerdrSchema.SCHEMA = S.schema("cosmic-herdr/13", "What cosmic gives the herdr mod and layout, beside the chat protocol", "The herdr kit's own parts: see doc/guides/internal/herdr-contract.md. A $ref to a part " ..
    "it does not define is the chat protocol's (doc/guides/internal/chat-protocol.md).", {
      S.part("layout_props", S.object({
        S.must("dir", S.text(nil, "The folder of the views (this machine).")),
        S.must("app", S.text(nil, "The app name every chat cosmic writes a view of reports to herdr (OSC 7501), " ..
            "where the agent is cosmic's own: the mod knows its chats by it.")),
        S.may("apps", S.list(S.text(), nil, "Every app name a chat cosmic writes a view of may report, one a kind " ..
            "(bridge mode reports `claude-code`, as Claude Code does alone): an agent reporting one is cosmic's " ..
            "only where cosmic has a view of it.")),
        S.may("perf", S.text(nil, "The folder the mod writes what it measures to.")),
        S.must("argv", S.ref("argv", "What starts a new chat, its first word the program that answers the contract's " ..
            "commands (on another machine the mod runs its last name, as that machine's " ..
            "PATH finds it): cosmic, by name where PATH finds it (`cosmic agent new`, which " ..
            "starts the kind, model and effort `cosmic agent default` sets).")),
        S.must("functions", S.list(S.any({
          S.ref("function"),
          S.ref("herdr_function"),
        }), nil, "The line's functions before any chat's view says, and those an older chat's " ..
            "view lacks: the chat's own (chat protocol), then herdr's.")),
        S.may("line_keys", S.map(S.word({ "forward-char", "backward-char", "beginning-of-line", "end-of-line", "forward-word", "backward-word", "delete-char", "backward-delete-char", "kill-line", "unix-line-discard", "unix-word-rubout", "kill-word", "backward-kill-word", "yank", "transpose-chars", "previous-history", "next-history" }), "The keys that edit the line, as readline has them " ..
            "(cmd.cosmic.agent.line_keys): a chord (ctrl-f, alt-backspace) and its edit's " ..
            "readline name. The terminal chat reads the same table.")),
        S.may("sky", S.number("For looking only: a context share the stars show, whatever the chat's.")),
      }, "The props of the cosmic mod's block in layouts/cosmic.json, as `cosmic agent " ..
          "herdr` writes them.")),
      S.part("herdr_function", S.object({
        S.must("call", S.text("^/[a-z]+( [a-z]+)?$")),
        S.must("act", S.word({ "help", "agents", "spaces", "new_space", "rename", "close", "theme", "zoom", "settings", "shell", "terminal", "pin" })),
        S.must("about", S.text()),
        S.may("word", S.word({ "may", "must" }, "Whether words follow the call: must (Enter on the bare call waits for them), " ..
            "may, or none where absent (Enter on its row runs it).")),
        S.may("argv", S.ref("argv")),
        S.may("first", S.text()),
        S.may("args", S.list(S.ref("arg"))),
      }, "One of herdr's functions on the line, which the mod lists after the chat's own " ..
          "(chat protocol, function). act says what the mod does: help (start a chat with " ..
          "argv, first its prompt where the line has no more), agents, spaces, new_space, " ..
          "rename, close, theme, zoom, settings, shell, terminal (the chat's own terminal " ..
          "in the layout's stack), pin (herdr's terminal.pin) (the mod's own, with " ..
          "herdr's commands).")),
      S.part("doc", S.object({
        S.must("path", S.text()),
        S.may("name", S.text()),
        S.may("kind", S.word({ "markdown", "code", "text" })),
        S.may("lang", S.text()),
        S.may("text", S.text()),
        S.may("lines", S.count()),
        S.may("mtime", S.count()),
        S.may("same", S.is(true)),
        S.may("error", S.text()),
      }, "`cosmic agent herdr doc [--since MTIME] PATH`: the text file the reader opens, " ..
          "as it is now (mtime in ms, to tell a change). kind markdown is drawn as " ..
          "Markdown; code is highlighted as lang; text is plain. A file that cannot be " ..
          "opened gives error instead. Where the file still has the mtime --since names, " ..
          "only path, mtime and same (true) come: the reader keeps what it shows.")),
      S.part("wait", S.object({
        S.must("dir", S.text()),
        S.must("now", S.count(nil, "The since of the next wait.")),
        S.must("changed", S.list(S.text(), nil, "File names in dir.")),
      }, "`cosmic agent herdr wait [--since ms] [--timeout s]`, run on a chat's machine: " ..
          "once a view or live file there changed at or after since, or the timeout " ..
          "passed.")),
      S.part("attach", S.object({
        S.must("paths", S.list(S.text())),
        S.must("files", S.list(S.ref("staged"))),
      }, "`cosmic agent herdr attach [--to CHAT] PATH...`: each file copied where the " ..
          "chat can read it, in order. paths are what the mod sends as the prompt's " ..
          "[attach] lines: the copies, or where CHAT is on another machine the copies " ..
          "cosmic made there; files are this machine's copies as the line's chips take " ..
          "them.")),
      S.part("staged", S.object({
        S.must("path", S.text()),
        S.may("kind", S.is("image")),
        S.may("width", S.count()),
        S.may("height", S.count()),
        S.may("asset", S.ref("asset")),
      }, "One file `attach` copied: its copy's path, and an image's kind and pixels so " ..
          "the mod can show it in shape.")),
      S.part("fetch", S.either({
        S.object({
          S.must("path", S.text()),
          S.must("asset", S.ref("asset")),
          S.must("width", S.count()),
          S.must("height", S.count()),
        }),
        S.object({
          S.must("path", S.text()),
          S.must("error", S.text()),
        }),
      }, "`cosmic agent herdr fetch --on MACHINE PATH`: a copy here of the image at PATH " ..
          "on that machine, where herdr draws it (asset), and its pixels; or why there is " ..
          "none. The mod draws a chip of a chat on another machine from it, in place of " ..
          "the view's asset.")),
      S.part("folder", S.object({
        S.may("folder", S.text("^/")),
        S.may("error", S.text()),
      }, "`cosmic agent herdr folder PATH`: the folder /space new makes a space in, as " ..
          "an absolute path (~ is home, a relative path is under home), or why it is " ..
          "none.")),
      S.part("shell", S.object({
        S.may("shell", S.text("^t[0-9]+$")),
        S.may("started", S.flag()),
        S.may("error", S.text()),
      }, "`cosmic agent herdr shell CHAT`: the address of the chat's shell, and whether " ..
          "it was started now; or why there is none.")),
      S.part("sessions", S.object({
        S.must("sessions", S.list(S.object({
          S.must("kind", S.text()),
          S.must("id", S.text()),
          S.must("title", S.text()),
          S.must("state", S.text()),
          S.must("at", S.count()),
          S.must("argv", S.ref("argv")),
        }, "One session kept for a kind (cosmic's sessions.db, Claude Code's transcripts, a service): its kind, id, title, state, when it last changed (ms) and " ..
            "the argv that opens it in a new terminal."))),
        S.must("errors", S.list(S.object({
          S.must("kind", S.text()),
          S.must("error", S.text()),
        }, "A kind whose service could not say, and why."))),
      }, "`cosmic agent herdr sessions [--folder F]`: the kept sessions of the kinds that have them (a kind's " ..
          "sessions hook), newest first. /agent lists those no pane holds, and opens one with its argv.")),
      S.part("toast", S.object({
        S.must("title", S.text()),
        S.must("body", S.text()),
        S.must("level", S.word({ "info", "success", "warning", "error" })),
        S.may("icon", S.types({ "string", "null" })),
        S.may("action", S.types({ "object", "null" })),
        S.may("timeout", S.types({ "number", "null" })),
        S.must("at", S.count()),
      }, "shared(\"cosmic.toast\"), which the cosmic-toast mod sets from herdr's " ..
          "notification and the cosmic mod shows in the line under the input box.")),
    })

local defs: mut {string: Json.Value} = {}
for name, part in pairs(ChatSchema.DEFS) do
  defs[name] = part
end
for name, part in pairs(Json.object_of(HerdrSchema.SCHEMA["$defs"]) or {}) do
  -- A herdr part may not stand in for one of the chat protocol's.
  assert(defs[name] == nil, "herdr schema: the chat protocol defines " .. name .. " already")
  defs[name] = part
end
HerdrSchema.DEFS = defs

return HerdrSchema
