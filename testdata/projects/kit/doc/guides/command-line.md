# the command line

<!-- policy: profiles = { "cosmic" }, grants = { { path = "o/bin", letters = "rx" } } -->

`cosmic` takes a verb, such as `test`, `fix`, `build` or `docs`, or a
path to a file to run. The examples here run `cosmic` and show what it
prints. The Teal ones start it through [`cosmic.child`], the way
`cosmic test` starts its workers: [`Proc.relaunch`] names the core it runs
on and what the launcher would hand it, so the start needs no shell.

## a one-liner

`cosmic -e '<chunk>'` runs a chunk of Teal against the standard
library. No tree is built. The chunk is checked as a file is, and one
the checker refuses does not run: its messages are printed and `-e`
exits 4, the status of code that did not compile. It takes the library by `require("cosmic.json")`, with a
literal name, as a file does, and the tool's own modules the same way.
It requires a module of the working directory as a file at the root of
that tree does: `require("util")` reads `util.tl` (or `util/init.tl`),
which is checked with the chunk. Nothing is bound for it. The words after
the chunk are its `...`, each a `string?`, and an integer it returns is
the exit code. A table it returns is printed as JSON, and it exits 0.
The last expression of the chunk is what it returns, as if `return` stood
before it: `cosmic -e 'local x = 2 ; x + 1'` exits 3. A file does the same
(the language guide says where an expression may stand as a statement).
A name the chunk never uses is let pass: a run is not a review, and
`cosmic fix` still refuses it in a file.

```sh
cosmic -e 'print(select("#", ...), ...)' a b
cosmic -e 'return 3'  # exits 3
cosmic -e 'return { n = 1 }'
```

```output
2	a	b
{"n":1}
```

A chunk prints only what it prints. It gets no summary, as a file run
