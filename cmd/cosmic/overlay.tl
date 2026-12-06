--- `cosmic --overlay <dir> [command ...]`: runs any command of the tool (`agent serve`, `fix`, `docs`, a verb under
--- work) with the checkout's changed `.tl` files over the modules the binary carries, with no rebuild of the tool.
---
--- A rebuild writes the whole projection and a whole binary, whatever changed. A change to the body of a module needs
--- neither to run: this compiles only the files whose text differs from what the binary carries, writes their Lua to a
--- directory named by its content, and has the agent's processes load those modules from it, ahead of the binary's.
---
--- It is for iterating, and it checks less than a build does:
---
--- - a module that requires one of them is not checked again, so a changed signature is not held against its callers;
--- - a file that requires a module the compile cannot see (most `build.*` ones) has its type errors listed, and none
---   of them stops the run: only a syntax error does;
--- - in any other file, an error the change brings in stops the run. One the old text has too (a rule that binds a
---   project's files and not the standard library's) does not.
---
--- A snapshot is for the binary that made it. Another one given its name, as a test of the tool that an agent runs
--- inherits it, takes its own modules. So does a snippet worker held to a sandbox, which is not given the name.
---
--- Which processes load it: the one the command runs in, always; and, for `agent`, each process of the agent's (a
--- session's rpc child), which inherit its name. Any other command's children (a test worker, a build) take the
--- binary as it is: they are named the snapshot with the pid it is for ([`Overlay.PID`]), and theirs differ.
---
--- A change this cannot load is refused: to a module that is loaded before the overlay is, or that the binary hands a
--- raw value. A change to a template, the C core or the build is not seen at all. `cosmic fix` and `cosmic test` are
--- what check a change before it is committed.

local Compile = require("cmd.cosmic.compile")
local Compiled = require("cosmic.internal.compiled")
local Env = require("cosmic.env")
local exit_status = require("build.exit_status")
local Fs = require("cosmic.fs")
local Globals = require("cosmic.internal.globals")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Proc = require("cosmic.proc")
local Store = require("cosmic.store")
local type Grammar = require("build.compile_grammar")
local _ = require("build.reads.all")
local log = require("build.logger").log

local record Overlay
  --- A module of the checkout that differs from what the binary carries.
  record Changed
    module: string
    --- Its file, from the root.
    file: string
    --- The file's text.
    text: string
    --- The text the binary carries, nil for a module it has none of.
    carried: string?
  end

  --- What [`Overlay.make`] made.
  record Made
    --- The snapshot's directory, or "" where nothing differs.
    directory: string
    modules: {string}
    --- What the compiles said that does not stop the run.
    notes: {string}
  end

  --- The environment variable that names a snapshot to the processes it is for.
  VARIABLE: string
  --- The environment variable that names the process a command other than `agent` runs in: only it loads the snapshot.
  PID: string
  --- The root of cosmic's checkout at or above `dir`: the nearest that holds cmd/cosmic/dispatch.tl; nil where none does.
  root_above: function(dir: string): string?
  --- The modules of the tree at `root` that differ from `carried`, which maps a module to its file and the SHA-256 of
  --- the text the binary has; and the modules they require that the binary has none of. In the order of their names.
  changed: function(root: string, carried: {string: {string}}, source: function(string): string?): {Changed}?, string
  --- The text of the module `name` that the binary carries, or nil.
  source: function(name: string): string?
  --- What the binary carries, as [`Overlay.changed`] takes it.
  carried: function(): {string: {string}}?, string
  --- Compiles `changed` into a snapshot under `base`. Nil and why where a file does not compile, where the change
  --- brings in a type error that can be trusted, or where a module in `held` changed.
  make: function(changed: {Changed}, base: string, held: {string: boolean}): Made?, string
  --- Has `require` load the modules of the snapshot at `directory`, ahead of the binary's; a snapshot another binary
  --- made is left alone. False and why where it cannot: the snapshot is unreadable, or one of its modules is loaded already.
  install: function(directory: string): boolean, string
  --- `cosmic --overlay <dir> [command ...]`, `argv` from `--overlay`: what [`cmd.cosmic.dispatch`] runs for it.
  main: function(argv: {string}): integer
end

Overlay.VARIABLE = "COSMIC_OVERLAY"
Overlay.PID = "COSMIC_OVERLAY_PID"

function Overlay.root_above(dir: string): string?
  local at = dir
  while true do
    local status, _ = Fs.status(at .. "/cmd/cosmic/dispatch.tl")
    if status ~= nil and status.exists == true then return at end
    local up = Fs.dirname(at)
    if up == at or up == "" then return nil end
    at = up
  end
end

--- The modules the binary's searcher hands a raw value as it loads them (core/store.c's `raw_modules`): loaded any
--- other way, they would not have it.
local WRAPPERS <const>: {string: boolean} = {
  ["cosmic.store"] = true, ["build.artifact"] = true, ["build.test_worker"] = true, ["cosmic.coverage"] = true,
  ["build.coverage_hits"] = true, ["cosmic.fuzz"] = true, ["build.assertions"] = true,
}

--- The list of a snapshot's modules, written last.
local LIST <const> = "modules.json"

--- The file of a snapshot that names the binary it was compiled by.
local BINARY <const> = "binary"

--- What tells this binary from another: the digest of its image.
local function this_binary(): string
  return Store.meta("image_hash") or Store.meta("built_from") or ""
end

function Overlay.source(name: string): string?
  local text, _ = Store.source(name)
  return text
end

function Overlay.carried(): {string: {string}}?, string
  local databases = Store.databases()
  -- The binary's own database is the last searched.
  local own = databases[#databases]
  if own == nil then return nil, "this program has no database of modules" end
  local rows, why = own:rows("SELECT path, file, CAST(source_hash AS TEXT) FROM modules")
  if rows == nil then return nil, tostring(why) end
  local out: mut {string: {string}} = {}
  for _, row in ipairs(rows) do
    out[row:text(1)] = { row:text(2), row:text(3) }
  end
  return out, ""
end

--- The file under `root` that holds the module `name`, or nil.
local function file_of(root: string, name: string): string?
  local stem = name:gsub("%.", "/")
  for _, file in ipairs({ stem .. ".tl", stem .. "/init.tl" }) do
    local status, _ = Fs.status(root .. "/" .. file)
    if status ~= nil and status.exists == true then return file end
  end
  return nil
end

function Overlay.changed(root: string, carried: {string: {string}}, source: function(string): string?):
    {Overlay.Changed}?, string
  local out: mut {Overlay.Changed} = {}
  local names: mut {string} = {}
  for name in pairs(carried) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local held = assert(carried[name])
    local file = held[1] or ""
    if file:sub(-3) == ".tl" and file:sub(-5) ~= ".d.tl" then
      -- A file the tree has no more is left to the binary: what stops requiring it has changed too.
      local text, _ = Fs.read(root .. "/" .. file)
      if text ~= nil and Hash.hex_sha256(text) ~= held[2] then
        out[#out + 1] = { module = name, file = file, text = text, carried = source(name) }
      end
    end
  end
  -- A new module is one a changed file requires and the binary has not.
  local seen: mut {string: boolean} = {}
  local next_one = 1
  while next_one <= #out do
    local one = assert(out[next_one])
    next_one = next_one + 1
    for name in one.text:gmatch("require%(\"([%w_%.]+)\"%)") do
      if carried[name] == nil and seen[name] ~= true then
        seen[name] = true
        local file = file_of(root, name)
        if file ~= nil then
          local text, why = Fs.read(root .. "/" .. file)
          if text == nil then return nil, tostring(why) end
          out[#out + 1] = { module = name, file = file, text = text, carried = nil }
        end
      end
    end
  end
  table.sort(out, function(a: Overlay.Changed, b: Overlay.Changed): boolean
    return a.module < b.module
  end)
  return out, ""
end

--- The errors of `compiled` that name no place, each with how often it is said: what two texts of a file are
--- compared by, since a line added moves every error below it.
local function counted(compiled: Grammar.Compiled): mut {string: integer}
  local out: mut {string: integer} = {}
  for _, e in ipairs(compiled.type_errors) do
    local key = e.code .. " " .. e.msg
    out[key] = (out[key] or 0) + 1
  end
  return out
end

--- Whether the compile saw every module the file requires.
local function complete(compiled: Grammar.Compiled): boolean
  for _, e in ipairs(compiled.type_errors) do
    if e.code == "require_unknown" or e.code == "module_not_found" then return false end
  end
  return true
end

function Overlay.make(changed: {Overlay.Changed}, base: string, held: {string: boolean}): Overlay.Made?, string
  if #changed == 0 then return { directory = "", modules = {}, notes = {} }, "" end
  local now: mut {Grammar.Source} = {}
  local before: mut {Grammar.Source} = {}
  for _, one in ipairs(changed) do
    if held[one.module] == true or WRAPPERS[one.module] == true then
      return nil, one.file .. ": " .. one.module .. " cannot be loaded over the binary's; build the tool instead " ..
        "(bin/cosmic help, which rebuilds it)"
    end
    now[#now + 1] = { path = one.file, relative = one.file, text = one.text, declaration = false }
    local old = one.carried
    if old ~= nil then
      before[#before + 1] = { path = one.file, relative = one.file, text = old, declaration = false }
    end
  end
  local made, why = Compile.checked(now)
  if made == nil then return nil, why end
  local refusals: mut {string} = {}
  for _, compiled in ipairs(made) do
    for _, e in ipairs(compiled.syntax_errors) do
      refusals[#refusals + 1] = compiled.path .. ":" .. tostring(e.y) .. ":" .. tostring(e.x) .. ": " .. e.msg
    end
    if #compiled.syntax_errors == 0 and compiled.trouble ~= "" then
      refusals[#refusals + 1] = compiled.path .. ": " .. compiled.trouble
    end
  end
  if #refusals > 0 then return nil, table.concat(refusals, "\n") end

  -- The old text is compiled only where there is something to hold against it.
  local old_errors: mut {string: {string: integer}} = {}
  local any_errors = false
  for _, compiled in ipairs(made) do
    any_errors = any_errors or #compiled.type_errors > 0
  end
  if any_errors and #before > 0 then
    local old, old_why = Compile.checked(before)
    if old == nil then return nil, old_why end
    for _, compiled in ipairs(old) do
      old_errors[compiled.path] = counted(compiled)
    end
  end
  local notes: mut {string} = {}
  for _, compiled in ipairs(made) do
    local known: mut {string: integer} = {}
    for key, n in pairs(old_errors[compiled.path] or {}) do
      known[key] = n
    end
    local trusted = complete(compiled)
    for _, e in ipairs(compiled.type_errors) do
      local key = e.code .. " " .. e.msg
      local left = known[key] or 0
      if left > 0 then
        known[key] = left - 1
      else
        local line = compiled.path .. ":" .. tostring(e.y) .. ":" .. tostring(e.x) .. ": " .. e.msg
        if trusted then
          refusals[#refusals + 1] = line
        else
          notes[#notes + 1] = line
        end
      end
    end
  end
  if #refusals > 0 then return nil, table.concat(refusals, "\n") end

  local modules: mut {string} = {}
  local parts: mut {string} = { this_binary() }
  local lua: mut {string: string} = {}
  for index, compiled in ipairs(made) do
    local one = assert(changed[index])
    local code = assert(compiled.code, "a source with no syntax error and no trouble has Lua")
    modules[#modules + 1] = one.module
    lua[one.module] = code
    parts[#parts + 1] = one.module .. " " .. Hash.hex_sha256(code)
  end
  -- A snapshot is named by what it holds and never written again, so a process that was given one loads the same
  -- code for as long as it runs, whatever is compiled meanwhile.
  local directory = base .. "/" .. Hash.hex_sha256(table.concat(parts, "\n")):sub(1, 16)
  local there, _ = Fs.status(directory .. "/" .. LIST)
  if there == nil or there.exists ~= true then
    local made_directory, directory_why = Fs.mkdirs(directory)
    if not made_directory then return nil, tostring(directory_why) end
    for _, name in ipairs(modules) do
      local wrote, write_why = Fs.write(directory .. "/" .. name .. ".lua", assert(lua[name]))
      if not wrote then return nil, tostring(write_why) end
    end
    local named, named_why = Fs.write(directory .. "/" .. BINARY, this_binary())
    if not named then return nil, tostring(named_why) end
    local list = assert(Json.encode_any(modules))
    local wrote, write_why = Fs.write(directory .. "/" .. LIST, list)
    if not wrote then return nil, tostring(write_why) end
  end
  return { directory = directory, modules = modules, notes = notes }, ""
end

function Overlay.install(directory: string): boolean, string
  -- A chunk of Lua, since the language lets no checked code write `package.preload`.
  local preload = assert(load("local name, chunk = ... package.preload[name] = chunk return true", "=overlay", "t",
    Globals.table()))
  local made_by, made_why = Fs.read(directory .. "/" .. BINARY)
  if made_by == nil then return false, tostring(made_why) end
  if made_by ~= this_binary() then return true, "" end
  local text, why = Fs.read(directory .. "/" .. LIST)
  if text == nil then return false, tostring(why) end
  local list, bad = Json.decode_array(text)
  if list == nil then return false, directory .. "/" .. LIST .. ": " .. tostring(bad) end
  local loaders: mut {string: function(...: any): any...} = {}
  for _, name in ipairs(list) do
    if not name is string then
      return false, directory .. "/" .. LIST .. ": not a list of modules"
    end
    if package.loaded[name] ~= nil then
      return false, name .. " is loaded before the overlay is; build the tool instead"
    end
    local lua, read_why = Fs.read(directory .. "/" .. name .. ".lua")
    if lua == nil then return false, tostring(read_why) end
    -- The compiler's loader: what it wrote may spell the class forms (`{ ... } @ C`), which `load` refuses.
    local chunk, load_why = Compiled.load(lua, "@" .. name, Globals.table())
    if chunk == nil then return false, tostring(load_why) end
    loaders[name] = chunk
  end
  for name, chunk in pairs(loaders) do
    local _ = assert(preload(name, chunk))
  end
  return true, ""
end

--- `cosmic --overlay <dir> [command ...]`: compiles the modules of the checkout here (this directory or one above it)
--- that differ from this binary's into a snapshot under `dir` ([`cmd.cosmic.overlay`]), then replaces this process with this
--- program running the command, told to load them. The process keeps its id, so a supervisor's signal reaches it. With
--- no command it compiles and reports alone: the check a reload makes before it stops what runs. 0 when it did what was
--- asked, 1 where it cannot, 2 for a line it refuses, 4 where the change does not compile.
--- @param argv the command line, `--overlay` at slot 1
function Overlay.main(argv: {string}): integer
  -- What is loaded now is loaded when the new process installs the overlay too: it cannot be replaced.
  local held: mut {string: boolean} = {}
  for name in pairs(package.loaded) do
    if name is string then held[name] = true end
  end
  local base = argv[2]
  if base == nil or base == "" or base:sub(1, 1) == "-" or argv[3] == "--overlay" then
    log:complain("--overlay takes a directory, then nothing (to check the change) or a command line, " ..
        "`cosmic --overlay <dir> agent serve ...`")
    return 2
  end
  local here, here_why = Fs.absolute(".")
  if here == nil then
    log:complain("--overlay: " .. tostring(here_why))
    return 1
  end
  local root = Overlay.root_above(here)
  if root == nil then
    log:complain("--overlay: run it in cosmic's checkout; " .. here .. " is in none")
    return 2
  end
  local ready, ready_why = Fs.mkdirs(base)
  if not ready then
    log:complain("--overlay: " .. tostring(ready_why))
    return 1
  end
  local into, into_why = Fs.absolute(base)
  if into == nil then
    log:complain("--overlay: " .. tostring(into_why))
    return 1
  end
  local carried, carried_why = Overlay.carried()
  if carried == nil then
    log:complain("--overlay: " .. carried_why)
    return 1
  end
  local changed, changed_why = Overlay.changed(root, carried, Overlay.source)
  if changed == nil then
    log:complain("--overlay: " .. changed_why)
    return 1
  end
  local made, why = Overlay.make(changed, into, held)
  if made == nil then
    log:complain("--overlay: " .. why)
    return exit_status.uncompiled
  end
  local _, _ = Fs.put(Fs.stderr, "cosmic: overlay: " .. tostring(#made.modules) .. " changed" ..
      (if #made.modules > 0 then " (" .. table.concat(made.modules, ", ") .. ")" else "" end) .. "\n")
  for _, note in ipairs(made.notes) do
    local _, _ = Fs.put(Fs.stderr, "cosmic: overlay: not checked in full: " .. note .. "\n")
  end
  if argv[3] == nil then return 0 end
  local program, missing = Proc.executable()
  if program == nil then
    log:complain("--overlay: cannot start the tool again: " .. tostring(missing))
    return 1
  end
  local environment = Env.all()
  -- Empty where nothing changed, so that one inherited names no snapshot.
  environment[Overlay.VARIABLE] = made.directory
  -- The process keeps its id across the exec: a command other than `agent` loads the snapshot there alone.
  environment[Overlay.PID] = tostring(Proc.pid())
  local again: mut {string} = { program }
  for slot = 3, #argv do
    again[#again + 1] = argv[slot]
  end
  local failure = Proc.exec(again, { env = environment })
  log:complain("--overlay: cannot start the tool again: " .. tostring(failure))
  return 1
end

return Overlay
