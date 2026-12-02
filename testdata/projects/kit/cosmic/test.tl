--- To write a test, put top-level `local function test_*` functions in a
--- `<name>_test.tl` file ([`cosmic.layout`]). This module is what such a
--- module tells `cosmic test` about itself: what its tests
--- are held to, and read beyond their default inputs, with `policy`:
---
---     local Test = require("cosmic.test")
---     Test.policy {
---       grants = { { path = "testdata/", letters = "r" } },
---       env = { "PATH" },
---     }
---
--- A test's default inputs are its module's import closure, as source
--- files; every fuzz corpus (`testdata/fuzz/`), when that closure holds
--- the fuzz module; and the variables `cosmic test` itself pins. What else
--- the tests read, their module declares.
---
--- A test's verdict is keyed by what it declares, and stands until that
--- changes. Where `cosmic test` sandboxes its workers (Linux), a test is
--- given what it declares and nothing else, so a read it does not
--- declare fails. Where it cannot (macOS, or COSMIC_TEST_SANDBOX=0), the
--- run trusts the declaration: an undeclared read works, but its change
--- moves no key, so the verdict stands stale on it. Declare it anyway:
--- a sandboxed run of the same test is what enforces it, where an
--- undeclared read finds nothing and the test fails with its own error.
--- A start or a read that found nothing at an absolute path the
--- sandbox left out -- /bin/sh, say, for a test that does not grant it
--- -- says so beneath that error, naming what to declare: a test that
--- starts a host program grants it by its absolute path.
---
--- The closure is what the build finds `require`d by a literal name,
--- or handed to `pcall(require, "<name>")`, anywhere in the module and
--- in each it requires. A name that is computed is refused when the
--- module is compiled; under `cosmic test`, a `require` of any other
--- module of the tree that gets past that (a `require` held in a
--- variable) fails, naming the module: require it by its literal name. The modules the core itself
--- carries, which no file of the tree is, load as ever.
---
--- The build reads the declaration from the source, without running
--- the module, so the call is held to one shape: a statement at the
--- top of a test or example module, once, on the name a `local` binds
--- `require("cosmic.test")` to, with one table written out as a literal
local errors = require("cosmic.internal.errors")
local TestPolicy = require("cosmic.internal.test_policy")
local Env = require("cosmic.env")
local Proc = require("cosmic.proc")
local sys = require("cosmic.sys")
local type Child = require("cosmic.child")
