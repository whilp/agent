--- The chat protocol's schema, in Teal: what the cosmic bridge writes for any frontend (doc/guides/internal/chat-protocol.md
--- says what each part is for). Each part is written with [`cosmic.jsonschema.build`]'s builders, closed: a field
--- the bridge writes goes here first, or the guide's doctest, which holds what [`cmd.cosmic.agent.chat_view`] makes
--- to these parts, fails. A frontend in another language reads it as JSON (`Json.encode(ChatSchema.SCHEMA)`).
---
---     local JsonSchema = require("cosmic.jsonschema")
---     local view = JsonSchema.compile({ ["$ref"] = "#/$defs/live", ["$defs"] = ChatSchema.DEFS })!
---     assert(view:check({ text = "Hi", seq = 1, at = 1796528000300 }))
--- @public

local Json = require("cosmic.json")
local S = require("cosmic.jsonschema.build")

local record ChatSchema
  --- The whole schema: JSON Schema draft 2020-12, its `$id` cosmic-chat/N.
  SCHEMA: S.Node
  --- Its parts, by name: the schema's `$defs`.
  DEFS: {string: Json.Value}
end

ChatSchema.SCHEMA = S.schema("cosmic-chat/1", "What the cosmic bridge writes for a frontend",
  "The chat protocol between the cosmic bridge and any frontend: see doc/guides/internal/chat-protocol.md.", {
    S.part("argv", S.list(S.text(), 1)),
    S.part("chat_doc", S.doc(
      "The chat's doc (/doc): one Markdown file the person writes in and comments on, and the comment threads " ..
        "on it. path is the file, rev how many times comments were sent. A frontend draws the file (it reads " ..
        "it itself) with each open thread on its words, and sends new comments as [note] lines, replies as " ..
        "[re N] lines and other words as a comment on the whole doc.",
      S.object({
        S.must("path", S.text()),
        S.must("rev", S.count()),
        S.must("threads", S.list(S.object({
          S.must("id", S.count(1)),
          S.must("state", S.word({ "open", "asked", "done" },
            "open; asked where the agent's last word asks the person something (herdr shows the chat blocked); " ..
              "done once the agent resolved it.")),
          S.may("quote", S.text(nil, "The words it is on; absent for a comment on the whole doc.")),
          S.may("start", S.count(nil, "Where the words are in the file now, bytes from 0.")),
          S.may("stop", S.count(nil, "Where they end, bytes from 0, not included.")),
          S.may("line", S.count(1, "The line they start on.")),
          S.may("moved", S.is(true,
            "The words are gone from the file: start to stop is the paragraph nearest where they were.")),
          S.must("entries", S.list(S.object({
            S.must("who", S.word({ "you", "agent" })),
            S.must("text", S.text()),
            S.must("at", S.count(nil, "Seconds since 1970.")),
          }))),
        }))),
      }))),
    S.part("choice", S.doc(
      "One value an argument takes: value what the line types for it, about what it is for a person. A " ..
        "choice of /tab new's agent also carries argv, what it starts, and reuse where the chat on screen " ..
        "is empty and of that kind.",
      S.object({
        S.must("value", S.text("^[^ ]+$")),
        S.must("about", S.text()),
        S.may("argv", S.ref("argv")),
        S.may("reuse", S.is(true)),
      }))),
    S.part("arg", S.doc(
      "A word a function takes after its call (see what a frontend does with a function): name, what the " ..
        "line asks for it (ask), whether the function needs it (required), whether it takes the rest of the " ..
        "line (rest), whether it is a secret (secret), its choices, and whether a frontend may add choices " ..
        "of its own (more).",
      S.object({
        S.must("name", S.text()),
        S.must("ask", S.text()),
        S.may("required", S.is(true)),
        S.may("rest", S.is(true)),
        S.may("more", S.is(true)),
        S.may("secret", S.is(true,
          "A key or a password: a frontend shows it as dots, as it is typed and once given.")),
        S.may("choices", S.list(S.ref("choice"))),
      }))),
    S.part("function", S.doc(
      "One of the chat's own functions. act says what a frontend does: new (start a chat: the agent " ..
        "argument's choice's argv, the prompt argument its first prompt), send (type the line into the " ..
        "chat), stop (stop the turn). A frontend lists its own functions after these.",
      S.object({
        S.must("call", S.text("^/[a-z]+( [a-z]+)?$")),
        S.must("act", S.word({ "new", "send", "stop" })),
        S.must("about", S.text()),
        S.may("word", S.word({ "may", "must" },
          "Whether words follow the call: must (Enter on the bare call waits for them), may, or none " ..
            "where absent (Enter on its row runs it).")),
        S.may("argv", S.ref("argv")),
        S.may("reuse", S.is(true,
          "An older chat's new function: the chat on screen is empty and of the kind argv starts, so a " ..
            "frontend types the rest of the line into it rather than start another.")),
        S.may("args", S.list(S.ref("arg"))),
      }))),
    S.part("input", S.doc(
      "What a chat reads of a prompt a frontend types (see what a frontend types): the attached paths, " ..
        "the comments, and the person's own words.",
      S.object({
        S.must("attach", S.list(S.text("^/"))),
        S.must("comments", S.list(S.either({
          S.object({
            S.must("kind", S.is("point")),
            S.must("path", S.text("^/")),
            S.must("x", S.count(0)),
            S.must("y", S.count(0)),
            S.must("text", S.text()),
          }),
          S.object({
            S.must("kind", S.is("note")),
            S.must("path", S.text("^/")),
            S.must("start", S.count(0)),
            S.must("stop", S.count(0)),
            S.must("quote", S.text()),
            S.must("text", S.text()),
          }),
          S.object({
            S.must("kind", S.is("quote")),
            S.must("who", S.word({ "reply", "prompt" })),
            S.must("quote", S.text()),
            S.must("text", S.text()),
          }),
        }))),
        S.must("text", S.text()),
        S.may("key", S.text("^[A-Za-z0-9_-]{1,64}$", "The key the frontend gave the prompt, its `[key K]` line.")),
      }))),
    S.part("view", S.doc(
      "<name>.json: one chat, all a frontend draws of it. Written whole, atomically, under 900 KB.",
      S.object({
        S.must("v", S.is(2)),
        S.must("terminal", S.text(nil,
          "Where the chat is, as its frontend names it (in herdr, the terminal's address).")),
        S.may("session", S.count(nil, "cosmic's session number (chat mode).")),
        S.must("title", S.text()),
        S.must("agent", S.text(nil,
          "Who answers, as the person calls it: cosmic, or Claude Code in bridge mode. A frontend shows " ..
            "it and never compares it.")),
        S.may("empty", S.is(true,
          "The chat has nothing to show yet: no entries, no turn, nothing failed or waiting. A frontend " ..
            "draws its empty screen; the herdr mod closes it when the person goes to another chat.")),
        S.may("about", S.text(nil,
          "What the chat works on, one line: what it does now, as cosmic's namer sums up its last turn, " ..
            "else the person's last prompt. The lists show it under the title.")),
        S.must("place", S.text(nil, "The last name of the chat's folder.")),
        S.may("model", S.text()),
        S.may("model_name", S.text(nil,
          "The model as people say it (Opus 5.5 for claude-opus-5-5): what a frontend shows.")),
        S.may("effort", S.text()),
        S.must("state", S.word({ "idle", "working", "blocked", "error", "ended" })),
        S.may("error", S.text(nil, "Why the last turn failed.")),
        S.may("error_detail", S.text(nil,
          "The whole failure, which a frontend folds under Details; error is its one sentence.")),
        S.may("note", S.text(nil,
          "A quiet line that is no message or failure: Stopping… while a stop takes effect, Stopped. once " ..
            "it has.")),
        S.may("link", S.object({
          S.must("state", S.word({ "reconnecting", "down" })),
          S.must("said", S.text(nil,
            "What cosmic says of it, whole: Reconnecting to the service (try 3): connection refused.")),
          S.may("since", S.count(nil, "When the link was lost, seconds since 1970.")),
        },
          "The chat's link to its agent where it is not up (a remote service's stream that broke): " ..
            "reconnecting while cosmic tries again by itself, down once it waits for the person. None while " ..
            "the link is up. A frontend draws said as a quiet line at the log's end.")),
        S.may("doing", S.object({
          S.must("word", S.text(nil,
            "What the turn does, as the person reads it: Thinking, or Writing an action while the model " ..
              "writes an action (which comes whole).")),
          S.must("at", S.count(nil, "When it began, seconds since 1970.")),
        },
          "While the turn waits on the model with nothing else moving (no words streaming, no run going): " ..
            "a frontend draws word at the log's end, softly breathing, with the seconds since at counting " ..
            "up.")),
        S.may("ask", S.ref("ask")),
        S.may("doc", S.ref("chat_doc")),
        S.may("keys", S.list(S.text("^[A-Za-z0-9_-]{1,64}$"), nil,
          "The keys of the prompts typed lately, oldest first, at most 32: a frontend's prompt has come to " ..
            "the chat (it shows as an entry, or ran as a function or an ask's answer) once its key is here.")),
        S.may("context", S.ref("context")),
        S.must("functions", S.list(S.ref("function"))),
        S.may("perf", S.ref("perf")),
        S.must("updated", S.count(nil, "When it was written, seconds since 1970.")),
        S.may("done", S.count(nil,
          "When the chat's last turn ended (its last message), seconds since 1970: the lists' time, as " ..
            "how long ago (\"3m\"). Absent while a turn runs, or before the first; the lists then say \"now\", " ..
            "or use the frontend's own time.")),
        S.must("entries", S.list(S.ref("entry"))),
        S.must("earlier", S.flag(
          "Whether older entries are left out: with pages, between the last page and these entries.")),
        S.may("pages", S.list(S.ref("page_ref"), nil,
          "The pages of the older turns, oldest first; none while the chat is short.")),
      }))),
    S.part("page_ref", S.doc(
      "A page as the view lists it: its file beside the view, how many entries it holds, its size.",
      S.object({
        S.must("file", S.text("^[A-Za-z0-9_-]+\\.p[0-9]+\\.json$")),
        S.must("entries", S.count()),
        S.must("bytes", S.count()),
      }))),
    S.part("page", S.doc(
      "<name>.p<n>.json: whole turns of a long chat, written once, under 900 KB.",
      S.object({
        S.must("v", S.is(1)),
        S.must("entries", S.list(S.ref("entry"))),
        S.must("earlier", S.flag(
          "Whether entries older than its own are left out (the first page's says so for the chat).")),
      }))),
    S.part("context", S.object({
      S.must("target", S.count(nil, "The session length to aim for, tokens.")),
      S.must("share", S.number("How full the context is, as a share of target (0.25).")),
      S.must("label", S.text(nil, "That in words: \"context 25% of 250k\".")),
    })),
    S.part("perf", S.doc(
      "What writing views costs, for a frontend's lag and perf files.",
      S.object({
        S.must("seq", S.count(nil,
          "Counts the views and live files written: a live file is shown only while its seq is above the " ..
            "view's.")),
        S.must("at_ms", S.count(nil, "When it was written, ms since 1970.")),
        S.may("before_bytes", S.count()),
        S.may("before_ms", S.number()),
      }))),
    S.part("ask", S.doc(
      "What waits for the person (bridge mode: a permission Claude Code asks for). A frontend sends a " ..
        "choice's call as if typed; a line typed instead answers it in words.",
      S.object({
        S.must("n", S.count()),
        S.must("tool", S.text()),
        S.must("summary", S.text()),
        S.must("code", S.ref("code")),
        S.must("choices", S.list(S.object({
          S.must("label", S.text()),
          S.must("call", S.text("^/(allow|always|deny|answer) [0-9]+(@[A-Za-z0-9_.:-]+)?( [0-9]+)?$",
            "Typed into the chat as the answer: /allow N@ID, /always N@ID, /deny N@ID, /answer N@ID OPTION " ..
              "(ID the ask's own, so a choice of an ask that is gone answers nothing).")),
        }))),
        S.must("waiting", S.count(nil, "How many asks wait, this one first.")),
        S.must("typing", S.text(nil, "The line's placeholder while it waits.")),
      }))),
    S.part("code", S.object({
      S.must("lang", S.text()),
      S.must("text", S.text()),
    })),
    S.part("part", S.doc(
      "A piece of a text: prose (Markdown) or a fenced code block, its language as editors commonly name " ..
        "it.",
      S.either({
        S.object({
          S.must("kind", S.is("text")),
          S.must("text", S.text()),
        }),
        S.object({
          S.must("kind", S.is("code")),
          S.must("lang", S.text()),
          S.must("text", S.text()),
        }),
      }))),
    S.part("parts", S.list(S.ref("part"))),
    S.part("file", S.doc(
      "A file a prompt attaches, or an image the chat shows (a reply names it, a run holds it), shown as " ..
        "a chip: never its bytes.",
      S.object({
        S.must("name", S.text()),
        S.must("path", S.text(nil, "Where the chat reads it, for the chip's tooltip.")),
        S.must("kind", S.word({ "image", "text", "file" },
          "image (sent as an image, or one the chat shows), text (an attached file's words in the prompt, " ..
            "or a text file a reply or run names, which the reader opens where it is) or file (named only).")),
        S.must("size", S.text(nil, "Its size in words: 4 KB.")),
        S.may("why", S.text(nil, "Why the chat could not read it.")),
        S.may("width", S.count()),
        S.may("height", S.count()),
        S.may("asset", S.ref("asset")),
      }))),
    S.part("point", S.doc(
      "A comment on an image, a text file or the chat's own words: n its number in the prompt, text its " ..
        "words. On an image (path, name), x and y the pixel it points at in the image's own pixels; on a " ..
        "text file (kind text, path, name), line and last_line the lines it covers and quote the words it " ..
        "is on, cut; on the chat (kind chat, no path), who says whose words (reply or prompt) and quote the " ..
        "words, cut.",
      S.object({
        S.must("n", S.count()),
        S.may("path", S.text()),
        S.may("name", S.text()),
        S.may("x", S.count()),
        S.may("y", S.count()),
        S.must("text", S.text()),
        S.may("kind", S.word({ "text", "chat" })),
        S.may("who", S.word({ "reply", "prompt" })),
        S.may("line", S.count(nil,
          "The first line a text comment is on, from 1; 0 where its place is known only by bytes (its " ..
            "words were gone, or the file not readable).")),
        S.may("last_line", S.count(nil, "The last line a text comment is on; 0 with line 0.")),
        S.may("quote", S.text()),
        S.may("width", S.count()),
        S.may("height", S.count()),
        S.may("asset", S.ref("asset")),
      }))),
    S.part("asset", S.doc(
      "Where a frontend finds a copy of an image to draw: a path under the frontend's own file folder " ..
        "(herdr: under herdr-app's home, for image()). A frontend opens an image only where it has one, and " ..
        "never makes one of a path.",
      S.text("^cosmic-files/"))),
    S.part("run", S.doc(
      "One tool call: its first line, its code, what it gave, when it began and how long it took.",
      S.object({
        S.must("kind", S.is("run")),
        S.must("id", S.text()),
        S.must("status", S.word({ "running", "ran", "failed", "stopped" })),
        S.must("summary", S.text(nil,
          "What it does: the model's words for it, else what its code acts on. Prose: a frontend sets it " ..
            "as text, not code.")),
        S.must("code", S.ref("code")),
        S.may("parts", S.list(S.object({
          S.must("label", S.text()),
          S.must("lang", S.text()),
          S.must("text", S.text()),
        }), nil,
          "The code as it shows when the run is open, one box each: the command laid out (label " ..
            "\"command\", or \"in DIR\" where a leading cd went to the label), then each heredoc body and " ..
            "quoted program, labelled by what it is (\"report.sh\", \"python3 input\", \"commit message\"). Only " ..
            "spaces and line breaks differ from code, and … stands where a body moved to its own box; code " ..
            "stays the whole text, for Copy.")),
        S.may("output", S.text(nil,
          "What it printed, as it shows: without lines the ending says (\"Exit code 1\").")),
        S.may("output_from", S.is("end",
          "A long output shows its last lines first (a failed run's, where the error is).")),
        S.may("ending", S.text(nil,
          "How it ended, in cosmic's words, shown after the summary in place of the status: \"exit 1: 1 " ..
            "failed in 0.01s\", \"not found: frobnicate\", \"timed out after 2s\", \"in background\", \"no output\".")),
        S.may("reason", S.text(nil, "Why a failed run failed, in a few words.")),
        S.may("at", S.count()),
        S.may("took", S.text(nil, "\"<1s\", \"4s\", \"2m\".")),
        S.may("asked", S.text(nil, "How the person answered its permission ask: \"you allowed\".")),
        S.may("files", S.list(S.ref("file"), nil,
          "Image files it names or holds, which cosmic copied, and text files it names, left where they " ..
            "are: chips that pop out or open in the reader.")),
      }))),
    S.part("entry", S.doc(
      "One thing in the log. Each has an id that stays while the chat grows.",
      S.either({
        S.object({
          S.must("kind", S.is("you")),
          S.may("steered", S.is(true)),
          S.may("waiting", S.is(true)),
          S.must("id", S.text()),
          S.must("parts", S.ref("parts")),
          S.may("at", S.count()),
          S.may("files", S.list(S.ref("file"))),
          S.may("points", S.list(S.ref("point"), nil,
            "The prompt's comments on images, text files and the chat's own words, in order: chips that " ..
              "open their image (with its pins) or file, or are the chat's words.")),
          S.may("asked", S.text()),
          S.may("key", S.text("^[A-Za-z0-9_-]{1,64}$")),
        },
          "The person's prompt; asked: the run whose ask these words answer; steered: sent during a turn, " ..
            "it came beside a tool result and steered the turn; waiting: sent, not yet taken by the turn; " ..
            "key: the key its frontend gave it, the same while it waits and once taken (its id changes)."),
        S.object({
          S.must("kind", S.is("said")),
          S.must("id", S.text()),
          S.must("parts", S.ref("parts")),
          S.may("files", S.list(S.ref("file"), nil,
            "Image files it names or holds, which cosmic copied, and text files it names, left where they " ..
              "are: chips that pop out or open in the reader.")),
        }, "The model's words."),
        S.object({
          S.must("kind", S.is("note")),
          S.must("id", S.text()),
          S.must("text", S.text()),
          S.may("at", S.count()),
        },
          "The frontend's note about one of the chat's helpers, in its own words (herdr: hc's), drawn " ..
            "quiet."),
        S.object({
          S.must("kind", S.is("picture")),
          S.must("id", S.text()),
          S.may("file", S.ref("file")),
        },
          "A picture in the conversation that no prompt attached (a tool's result, a screenshot Claude " ..
            "Code read): file is its copy, a chip that pops out; without one (cosmic could not copy it) " ..
            "only the word."),
        S.ref("run"),
        S.object({
          S.must("kind", S.is("runs")),
          S.may("running", S.flag()),
          S.must("id", S.text()),
          S.must("title", S.text()),
          S.may("note", S.text()),
          S.may("asked", S.text()),
          S.may("at", S.count()),
          S.may("took", S.text()),
          S.must("runs", S.list(S.ref("run"))),
        },
          "Runs side by side, folded: \"Ran 3 actions\"; note \"1 failed\"; asked the answers given. While " ..
            "running (a run goes, or they are the last thing of a turn still going) the title is \"Running " ..
            "actions\", with no count, note or took, so it settles once."),
      }))),
    S.part("live", S.doc(
      "<name>.live.json: the model's words streaming in, beside the view; empty when none stream. A code " ..
        "block not closed yet is held back: holding counts its lines.",
      S.object({
        S.must("v", S.is(1)),
        S.must("seq", S.count()),
        S.must("at_ms", S.count()),
        S.must("parts", S.ref("parts")),
        S.must("holding", S.count()),
      }))),
  })
ChatSchema.DEFS = Json.object_of(ChatSchema.SCHEMA["$defs"]) or {}

return ChatSchema
