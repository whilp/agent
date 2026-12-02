--- `cosmic eval <run|report|stand-in> ...`: runs fixed tasks through a
--- tool's coding agent exactly as `cosmic agent serve` runs a session,
--- grades each run by a check against a truth, and keeps what each run
--- spent.
---
--- - `run --tasks DIR [--task NAME,...] [--tool PATH] [--name NAME]
---   [--reps N] [--model M] [--serve WORDS] [--round ID] [--out DIR]
---   [--timeout S] [--replay] [--again] [--jobs N] [--fixture DIR]` runs each task REPS times with
---   the tool under test (this binary unless `--tool`). The tool says
---   how its serve starts sessions (`cosmic agent serve --lines` with
---   `--serve`'s words, as the deployed serve has them, and the task's):
---   each run starts the meta session from that line, then the task's
---   session as serve starts a sibling of it, and sends its prompts as
---   the page does, over `agent rpc`. So the run has serve's system
---   prompt, run text, checker, worker, sandbox, Host calls, model and
---   provider. A run keeps its events as `transcript.jsonl`, and its
---   grade, turns, tokens, cost, tool errors, checker refusals (with
---   their codes) and seconds in `<out>/runs.db`. A round goes on where it
---   ended: a run the store holds is skipped, unless `--again`. `--jobs N`
---   runs N at once, each set in a process of its own (`--shard K/N`).
--- - `--replay` runs against a stand-in model API, at no cost: each
---   turn's request gets the next assistant message of the task's
---   `replay.jsonl` (a transcript a run wrote). The harness around the
---   model is the real one, so a replay that passed before and fails now
---   names a change to the harness, not to the model.
--- - `report [--out DIR] [--round ID]` prints, for each round, tool and
---   task, the runs that passed and the mean cost, requests, refusals,
---   errors and seconds, then the refusal codes.
--- - `stand-in --replay FILE --port-file FILE` serves the stand-in API
---   (what `run --replay` starts).
---
--- A task is a directory holding `task.json` (cmd/cosmic/eval/task.tl
--- says its form): its prompt, a check, and optionally a truth,
--- a setup, a fixture tree, serve words, a session config and a role.
--- The check and truth are `sh -c` commands, run with `TOOL`, `TASK` and
--- `TREE` set. A live run reads the model's key as the session does
--- (ANTHROPIC_API_KEY, OPENROUTER_API_KEY or the settings it keeps).
---
--- Its output is a line per run, and the report. It exits 0 when every
--- run passed, 1 when one did not, 2 for a command line it refuses.
--- @public

local Flags = require("cosmic.flags")

local command: Flags.Command = {
  about = "grade the agent on tasks, run as serve runs them",
  usage = "<run|report|stand-in> ...",
  examples = {
    { line = "run --tasks eval/tasks --replay", about = "every task, against its recorded replies, at no cost" },
    { line = "run --tasks eval/tasks --task count --reps 3 --model claude-sonnet-5-5", about = "one task, three times, live" },
    { line = "report", about = "what the rounds passed and spent" },
  },
  subcommands = {
    run = {
      about = "run tasks and grade them",
      spec = {
        ["--tasks"] = { value = "dir", about = "the directory of the tasks, one directory each", required = true },
        ["--task"] = { value = "names", about = "only these tasks (comma-separated)" },
        ["--tool"] = { value = "path", about = "the cosmic binary under test (default: this one)" },
        ["--name"] = { value = "name", about = "the tool's name in the store (default: the file's name)" },
        ["--sample"] = { value = "n", about = "only n of the tasks, picked by --seed (the same seed, the same n tasks)", integer = { min = 1, max = 1000 } },
        ["--seed"] = { value = "text", about = "what --sample picks by (default: the round's name, so a new round takes other tasks)" },
        ["--reps"] = { value = "n", about = "runs of each task", integer = { min = 1, max = 100 }, default = "1" },
        ["--model"] = { value = "model", about = "the model, as serve's --model takes it" },
        ["--fixture"] = { value = "dir", about = "the tree of the tasks whose tree is \"round\", such as a checkout of cosmic (`git archive <commit> | tar -x -C DIR`)" },
        ["--serve"] = { value = "words", about = "more of serve's command line, as the deployed serve has it (\"--commands --sandbox write\")" },
        ["--round"] = { value = "id", about = "the round's name in the store (default: today's date and the mode)" },
        ["--out"] = { value = "dir", about = "where runs and runs.db go (default: ~/.cache/cosmic/eval)" },
        ["--timeout"] = { value = "s", about = "each turn's deadline, in seconds", integer = { min = 10, max = 7200 }, default = "600" },
        ["--replay"] = { about = "answer each turn from the task's replay.jsonl, with a stand-in model API, at no cost" },
        ["--jobs"] = { value = "n", about = "runs at once, each set of runs in a process of its own (a run waits on the model, not a core)", integer = { min = 1, max = 32 }, default = "1" },
        ["--shard"] = { value = "k/n", about = "only every nth run, from the kth (what --jobs gives each process)" },
        ["--again"] = { about = "run again what the store already holds" },
      },
    },
    report = {
      about = "what the rounds passed and spent",
      spec = {
        ["--out"] = { value = "dir", about = "where runs.db is (default: ~/.cache/cosmic/eval)" },
        ["--round"] = { value = "id", about = "only this round" },
      },
    },
    ["stand-in"] = {
      about = "serve the stand-in model API of a replay",
      spec = {
        ["--replay"] = { value = "file", about = "the transcript whose assistant messages are replayed", required = true },
        ["--port-file"] = { value = "file", about = "where the port goes once it serves", required = true },
      },
    },
  },
}

return command
