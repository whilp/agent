--- `cosmic --overlay` (build/overlay.tl): what counts as changed, what a compile of the change refuses, and what
--- `require` loads once a snapshot is installed.

local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Test = require("cosmic.test")
local Overlay = require("build.overlay")

-- The compile types the files against the declarations the tool carries, which only a worker that holds the tool's
-- database ("cosmic") has.
Test.policy{ profiles = { "cosmic" } }

--- A module of one function that returns `body`, declared to return a `kind`.
local function module(kind: string, body: string): string
  return "local record Probe\n  word: function(): " .. kind .. "\nend\n\nfunction Probe.word(): " .. kind ..
      "\n  return " .. body .. "\nend\n\nreturn Probe\n"
end

local function changed(name: string, text: string, carried?: string): Overlay.Changed
  return { module = name, file = (name:gsub("%.", "/")) .. ".tl", text = text, carried = carried }
end

local function write(root: string, file: string, text: string)
  local parent = assert(file:match("^(.*)/"))
  assert(Fs.mkdirs(root .. "/" .. parent))
  assert(Fs.write(root .. "/" .. file, text))
end

local function test_changed_is_what_differs_and_the_new_modules_it_requires()
  local root = Test.tmpdir()
  write(root, "app/same.tl", "return 1\n")
  write(root, "app/edited.tl", "local New = require(\"app.new\")\nreturn New\n")
  write(root, "app/new.tl", "return 2\n")
  local carried: {string: {string}} = {
    ["app.same"] = { "app/same.tl", Hash.hex_sha256("return 1\n") },
    ["app.edited"] = { "app/edited.tl", Hash.hex_sha256("return 0\n") },
    ["app.gone"] = { "app/gone.tl", Hash.hex_sha256("return 3\n") },
  }
  local got = assert(Overlay.changed(root, carried, function(_name: string): string? return "return 0\n" end))
  assert(#got == 2, "two modules")
  assert(got[1]!.module == "app.edited" and got[1]!.carried == "return 0\n")
  assert(got[2]!.module == "app.new" and got[2]!.carried == nil)
end

local function test_nothing_changed_makes_no_snapshot()
  local made = assert(Overlay.make({}, Test.tmpdir(), {}))
  assert(made.directory == "" and #made.modules == 0)
end

local function test_a_syntax_error_is_refused()
  local made, why = Overlay.make({ changed("app.probe", "local x = (\n") }, Test.tmpdir(), {})
  assert(made == nil)
  assert(why:find("app/probe.tl:", 1, true) ~= nil, why)
end

local function test_a_type_error_the_change_brings_is_refused()
  local old = module("integer", "1")
  local made, why = Overlay.make({ changed("app.probe", module("integer", "\"one\""), old) }, Test.tmpdir(), {})
  assert(made == nil)
  assert(why:find("integer", 1, true) ~= nil, why)
end

local function test_a_type_error_the_old_text_has_does_not_stop_the_run()
  local old = module("integer", "\"one\"")
  local made, why = Overlay.make({ changed("app.probe", "-- a line more\n" .. old, old) }, Test.tmpdir(), {})
  assert(made ~= nil, why)
end

local function test_an_error_beside_an_unseen_require_is_only_a_note()
  local text = "local Unseen = require(\"build.no_such_module\")\nlocal _ = Unseen\n" .. module("integer", "\"one\"")
  local made, why = Overlay.make({ changed("app.probe", text) }, Test.tmpdir(), {})
  assert(made ~= nil, why)
  assert(#made.notes > 0)
end

local function test_a_module_that_is_held_or_handed_a_raw_value_is_refused()
  local base = Test.tmpdir()
  local held, why = Overlay.make({ changed("app.probe", module("integer", "1")) }, base, { ["app.probe"] = true })
  assert(held == nil and why:find("cannot be loaded", 1, true) ~= nil, why)
  local wrapper, wrapper_why = Overlay.make({ changed("cosmic.store", module("integer", "1")) }, base, {})
  assert(wrapper == nil and wrapper_why:find("cannot be loaded", 1, true) ~= nil, wrapper_why)
end

local function test_a_snapshot_is_named_by_what_it_holds()
  local base = Test.tmpdir()
  local one = assert(Overlay.make({ changed("app.probe", module("integer", "1")) }, base, {}))
  local again = assert(Overlay.make({ changed("app.probe", module("integer", "1")) }, base, {}))
  local other = assert(Overlay.make({ changed("app.probe", module("integer", "2")) }, base, {}))
  assert(one.directory == again.directory)
  assert(one.directory ~= other.directory)
  assert(assert(Fs.read(one.directory .. "/app.probe.lua")):find("return 1", 1, true) ~= nil,
    "a later compile leaves it as it was")
end

local function test_install_loads_the_snapshot()
  local name = "app.overlay_installed_probe"
  local made = assert(Overlay.make({ changed(name, module("integer", "41")) }, Test.tmpdir(), {}))
  local ok, why = Overlay.install(made.directory)
  assert(ok, why)
  assert(package.preload[name] ~= nil, "require finds it")
end

local function test_install_leaves_another_binarys_snapshot_alone()
  local name = "app.overlay_other_binary_probe"
  local made = assert(Overlay.make({ changed(name, module("integer", "1")) }, Test.tmpdir(), {}))
  assert(Fs.write(made.directory .. "/binary", "another"))
  local ok, why = Overlay.install(made.directory)
  assert(ok, why)
  assert(package.preload[name] == nil)
end

local function test_install_refuses_a_snapshot_it_cannot_read()
  local ok, why = Overlay.install(Test.tmpdir() .. "/none")
  assert(not ok and why ~= "")
end
