# cosmic agent

<!-- policy: profiles = { "cosmic" } -->

`cosmic agent` is a small coding agent. It is Claude, with one tool
that runs programs to read, edit and write the files of one directory,
held to a sandbox.
This guide shows how it works, from an API key to a fixed project.

What it gives you:

- **Checked programs in place of shell commands.** The one tool,
  `run`, takes a short program in the cosmic environment. The agent
  type-checks it before it runs it. A refused program runs nothing,
  and the refusal says how to fix it.
- **No shell by default.** A program reads, edits and writes files
  through `Host` and cosmic's modules. On Linux, under the sandbox, it
  runs no other program. [`Host.bash`] runs one only with `--commands`.
- **A sandbox the kernel holds.** The tools change only the working
  directory and a home of their own. They get no network, and none of
  your environment but `LANG`, `LC_ALL` and `TERM`, so not your API
  key.
- **Everything is kept.** Each session's messages, each tool's whole
  output and each request's cost go to a SQLite database. A later
  prompt goes on with the same session.
- **Limits per turn.** `--budget` caps the cost, requests, time or
  tokens of one prompt.

The examples use `tidy`, a folder of five Markdown files that
document a file-sorting tool. Three of its links are broken, and one
table is not documented yet. Each transcript is the output of a real
run with `--model haiku`, which the commands below leave out. A line
`...` marks text cut from this guide.

## an API key

The agent calls the Claude API directly, so it needs a credential for
it, most simply an Anthropic API key. A Claude.ai subscription alone
does not give API access.

