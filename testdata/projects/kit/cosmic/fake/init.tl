--- Fake programs, for a test that needs an outside program to start:
--- a fake `git`, `zig` or `cosmic`, a process to leave running, a child
--- to sandbox. A fake runs a module of the tree, its main, with no
--- system shell. It is a host program of the running core, laid out as
--- `cosmic build --host` lays one out ([`Store.host_program`]): a static
--- executable of the core and a small database, which the kernel runs
--- directly and which reads only itself. A caller that starts it with no
--- environment and no descriptors of its own starts it all the same,
--- where a shell script would need /bin/sh, and a program run from
--- source would need its launcher.
---
--- The main is a module of the test's import closure -- the test
--- requires it -- that returns a `function(argv: {string}): integer`, as
--- a module `cosmic build` makes a program of does. `build` makes the
--- fake and `place` copies it where a test needs one, with text the copy
--- reads by [`Fake.given`]:
---
---     -- my.git_fake is a module whose main prints Fake.given() and returns 0
---     local Fake = require("cosmic.fake")
---     local _ = require("my.git_fake")
---     local program = assert(Fake.build(tmp .. "/fake", "my.git_fake"))
---     assert(Fake.place(program, tmp .. "/bin/git", "abc1234"))
---     local ran = assert(Child.run({ tmp .. "/bin/git", "rev-parse", "HEAD" },
---       { stdout = "capture" }))
---     print(ran.stdout) -- abc1234
---
--- A fake that only answers its first argument needs no module of its
--- own: [`Fake.reply`] places the reply fake, [`Fake.REPLY`], with a
--- table of answers. A main that does more is made of the steps of
--- [`cosmic.fake.steps`]: read a file, write one, start a child, test a
--- descriptor.
---
--- `build` takes a few milliseconds past reading the core. A test that
--- builds one declares nothing for it in its [`Test.policy`]: the build
--- starts nothing and reads only the running core and the modules the
--- fake carries, which are of the test's import closure. It writes
--- `dir`, and a scratch directory of [`Store.seal`]'s under `TMPDIR`,
--- which `cosmic test` points at the test's own directory.

local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local Store = require("cosmic.store")
local _ = require("cosmic.internal.fake_reply")
local Json = require("cosmic.json")
local type _ = require("cosmic.errors")
-- TODO: make a hard link to `program` where one can be made (the same
