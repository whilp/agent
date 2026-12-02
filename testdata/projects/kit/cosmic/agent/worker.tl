--- @public
--- The worker of `cosmic agent`'s `run` tool: one process a session, `cosmic agent worker`, that checks and runs the
--- snippets of Teal the model sends, one after another, under the sandbox the other tools are held to. It is started
--- when the model first calls `run`, and lives until the session ends. A snippet that runs past its timeout, or a turn
--- the user stops, ends the worker, and the next `run` starts another. Its checker lives as long as it does, so a snippet that requires what an
--- earlier one did is checked in a few milliseconds.
---
---     local w = Worker.new()
---     local answer = assert(Worker.run(w, "print(1)", { cwd = "/work", seconds = 30 }))
---     print(answer["output"]) -- 1
---     Worker.close(w)
---
--- The worker reads requests, `{"id":1,"code":"..."}`, one JSON object a line, and responds to each with a response line holding
--- the request's `id` and one of: `refused`, the checker's lines, for a snippet that did not run; `ok` true and `value`
--- (the JSON of what it returned, where it returned one, at most 64KB); `ok` false and `error`, for one that raised; or
--- `error` alone, for a request it could not read. One of a snippet that ran may hold `changes`, the files it changed
--- through Host.edit and Host.write, for a person to see. What a snippet writes to standard output and standard error goes to
--- the worker's standard error, a pipe this module reads while the snippet runs, between the request's marks
--- ([`Worker.mark`]): a response line of `ok` gains `output`, all of it as UTF-8 where it is 64KB or less, else its first
--- 16KB and its last 48KB with a line between them of how many bytes were cut, `cut` true then, and `head_bytes` and
--- `tail_bytes`, the length of each part; and `bytes`, how much was written. Only its start and its end are held, so a
--- snippet that prints without end fills no file. Before its response line, a snippet may call the
--- agent ([`cosmic.agent.host`]): a line `{"id":1,"call":"history","call_id":1,"args":{...}}`, which
--- [`Worker.Options.serve`] serves in the agent and the reply goes back on the worker's input, with the call's
--- `call_id`: `{"call_id":1,"reply":...}` or `{"call_id":1,"failed":"..."}`. A snippet sets no global, which the checker
--- refuses; what it keeps for the next it keeps with [`Host.store`], or writes to a file. Its standard input is /dev/null.
---
--- Under a policy the worker is held as Host.bash's programs are, with these changes. Where it runs no commands
--- ([`Worker.Options.commands`] false), on Linux no grant keeps `x`, and it has no fork promise, so no program runs; on
--- macOS the grants keep `x` (Seatbelt's `x` maps libraries too). Beside that: it runs as this program, whose core its
--- start runs with no grant of its file, and it is not given the nest promise, beside which this program cannot be
--- started again, so Landlock holds its files too. Its environment is the policy's alone, so no key of the user's reaches it. With no
--- policy (`--sandbox off`) it has the agent's whole environment, the API key included, and so does what it runs.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local String = require("cosmic.string")
local Sandbox = require("cosmic.sandbox")
local Stream = require("cosmic.stream")
local sys = require("cosmic.sys")
--- program's file is read alone.
local function held_to(given: Sandbox.Policy, runs: boolean, program?: string,
  -- TODO: copy `merged` whole, changing its calls alone, once a record can be copied with a field changed: a field
  -- TODO: hold an x grant on macOS as map-only (Seatbelt's file-map-executable alone) once a grant can say so.
--- The worker of `set`, started under `opts` where none runs.
local function started(set: Worker.Set, opts: Worker.Options): (Stream.Lines) | (nil, Failure)
