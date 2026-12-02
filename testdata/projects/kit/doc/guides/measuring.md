# measuring

<!-- policy: profiles = { "cosmic" }, grants = { { path = "o/bin", letters = "rx" } } -->

This guide shows how to find where a project's code and tests spend their
time, and which lines the tests reach. `cosmic test` records each test's
time and the lines it ran in the build directory's database, and
`cosmic sql --build` reads that database. [`Clock.span`] times a region of
the code itself.

## what a test run records

Each project has a build directory outside its checkout, and in it
`build.db`, the working database every build and test run writes.
`cosmic db` prints its path. `cosmic sql --build '<statement>'`, run in the
project's root, runs one read-only SQL statement against it and prints a
header line and a row a line, separated by tabs (`--to csv` or
`--to ndjson` for another format). A line on standard error says how many
rows came back.

These tables and columns are the interface this guide relies on. A query
that names only them keeps working as cosmic changes; the other tables of
`build.db` are the build's own and may change.

- `runs` holds one row per test, from the latest run that named it:
  - `path`: the test module, by module name (`tally_test`, or
    `lib.parse_test` for `lib/parse_test.tl`).
  - `test`: the test function's name.
  - `passed`: 1 for a pass, 0 for a failure, a skip, a pass that called no
    `assert`, or a test that cannot run on this host.
  - `message`: why it did not pass, or "" for a pass.
  - `elapsed_ns`: how long the test took, in nanoseconds, in the run that
    reached its verdict. A test whose verdict stood was not run again, so
    its time is that earlier run's.
  - `run_at_ns`: when the run that reached the verdict started, in
    nanoseconds since the epoch. A verdict taken from another checkout's run
    holds the time of the run that took it.
- `coverage` holds one row per executable line of the project, for each of
  the latest few runs:
  - `ran_at_ns`: when that run started. The latest run's rows are those
