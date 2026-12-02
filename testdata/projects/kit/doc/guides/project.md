# your first project

<!-- policy: profiles = { "cosmic" }, grants = { { path = "o/bin", letters = "rx" } } -->

A cosmic project is a directory of modules, tests, examples and
programs. They are Teal files: typed Lua, documented at
<https://teal-language.org>. This guide builds a small project,
`tally`, that counts the words in a file, and shows where each kind of
file goes. Run the first build or test at the project's root, the
directory that holds the files below. After that, a verb run from any
directory inside the project uses the root's tree.

## the files

A file's name says what it is.

- `name.tl` is a library module, `require("name")`. A directory
  `name/` holding an `init.tl` is the same module, `require("name")`,
  with room for files of its own beside it: a package, whose other
  files only its own may require ([a package](#a-package)).
- `name.tmpl` is a typed template ([`cosmic.template`]), built into the
  module `require("name")` with a `render` function: `pages/home.tmpl`
  is `pages.home`, `pages/init.tmpl` is `pages`. Nothing generated is
  kept, and an error carries the template's own line (its column is the
  generated code's).
- `name_test.tl` holds tests: each top-level `local function test_*`
  is one test. Nothing is returned or registered.
- `name_example.tl` holds worked examples: it returns a record named
  `Example`, with one function per example.
- `cmd/<name>/main.tl` is a program: it returns a function of `argv`,
  the words after the file on the command line.

`cosmic docs cosmic.layout` and `cosmic docs cosmic.entrypoint` say
the same in full.

A module shares a value by returning it for another to `require`. A
build refuses `global` (`global x`, `global function`, `global record`)
and a `function f()` with no local `f` in scope, at the line and column
of the declaration: put the value in a module and require it. It refuses
them in a `.d.tl` file too.
