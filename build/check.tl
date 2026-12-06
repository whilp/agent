--- The checker of snippets: Teal text checked and run as `cosmic -e` checks a chunk, by a checker that lives as long as
--- its holder does ([`Pipeline.kept_alone`]), so what one snippet lowers of the standard library is not lowered again
--- for the next. [`Check.new`] makes one; a snippet goes through [`Check.snippet`] and, where it passes, [`Check.load`].
---
--- A snippet may load code only from what its options say: the standard library (`cosmic.*`), the modules of some
--- trees ([`build.nearby`]), and the holder's own modules (`allow`), whose Teal the holder may add as it learns of
--- them (`teal`). A refused snippet whose errors have rewrites ([`lang.rewrite`]) is rewritten and checked again.
--- [`Check.file`] checks a file of a tree as `cosmic fix` does. `cosmic agent worker` is its holder.

local Driver = require("build.driver")
local Json = require("cosmic.json")
local Markers = require("build.markers")
local Nearby = require("build.nearby")
local Pipeline = require("build.pipeline")
local Rewrite = require("lang.rewrite")
local Store = require("cosmic.store")
local StandardText = require("build.standard_text")
local standalone = require("build.standalone")

local record Check
  --- How a refusal names the holder's own things: what a snippet may load beside the standard library and the trees,
  --- the flag that widens it, and the call that checks a file of a tree.
  record Words
    --- What comes first in the list of what a snippet may load ("Host", "the MCP servers' modules").
    own: {string}
    --- The command line that sets what it may load ("cosmic agent --modules").
    flag: string
    --- The call that checks `file` against the tree ("Host.check(\"a.tl\")").
    check: function(file: string): string
  end

  record Options
    --- What a snippet may load code from: "cosmic" for the standard library, and the root of each tree.
    loads: {string}
    --- The Teal of the holder's own modules by name, which the checker reads where the binary has none of the name. The
    --- holder may add to it as it goes.
    teal: {string: string}
    --- Whether a snippet may require `name` whatever `loads` says: the holder's own modules.
    allow: function(name: string): boolean
    --- The holder's modules a snippet may use with no require, each {name, module} ("Host", "cosmic.agent.host"): where a
    --- snippet reads a field of one and binds no name of it, its require goes before the snippet's first line, on that
    --- line, so the lines the checker tells of stay the snippet's own. Each must be one `allow` lets it require. A
    --- third field "lib" ({"Fs", "cosmic.fs", "lib"}) marks a standard-library module, bound so only where a snippet
    --- may load no other module of the standard library (where it may, the checker binds it as it binds the rest).
    prelude: {{string}}
    words: Words
  end

  --- A snippet as the checker made it.
  record Made
    --- Its Lua, where the checker passed it; nil where it refused it.
    lua?: string
    --- The checker's lines (none where it passed), with a line for each module of the standard library the snippet
    --- reads whose copy in a tree differs from the binary's.
    lines: {string}
    --- What the rewrites changed, a line each ([`Rewrite.told`]): none where it was checked as written.
    fixed: {string}
    --- The Lua of each module of the trees it requires, with its file, for [`Check.load`].
    nearby: {string: standalone.Near}
  end

  --- A checker: what [`Check.new`] makes, which the other functions take.
  record State
    roots: {string}
    cosmic: boolean
    --- The modules of the trees the checker read, by module ([`Pipeline.Options.nearby`]).
    found: mut {string: Pipeline.Nearby}
    --- The holder's modules and the standard library, without the trees: what [`Check.file`] reads beside trees of
    --- its own, so its reads leave `found` as the snippets' checker left it.
    carried: Driver.Provider
    options: Pipeline.Options
    mut kept: Pipeline.Kept
    given: Check.Options
  end

  --- The name each snippet is checked and run as.
  NAME: string

  --- A checker of `options`, or nil and why it could not be made.
  new: function(options: Options): Check.State?, string
  --- Whether a snippet may require `name`.
  may_require: function(Check.State, name: string): boolean
  --- What the checker makes of `code`: refused where it requires a module it may not load, else checked (and, refused,
  --- rewritten and checked again). A module of a tree changed on disk since it was read is read again.
  snippet: function(Check.State, code: string): Made
  --- The checker's lines of `text`, the file `path` of a tree, as `cosmic fix` checks it: an unused name is refused,
  --- where a snippet's is not, a `_test.tl` file is checked as a test, and a finding its `-- checked:` markers hold
  --- is none. It reads the trees anew each time, so the snippets' checker still sees what changed since it read them.
  file: function(Check.State, path: string, text: string): {string}
  --- The chunk of `made`, a snippet the checker passed, with `require` of each holder's module in `values` giving its
  --- table, and of each module of the trees running its Lua: held to what a snippet may require. Nil and why where
  --- it does not load.
  load: function<M>(Check.State, made: Made, values: {string: M}): standalone.Main?, string
end

Check.NAME = "run.tl"

local SNIPPET <const> = Check.NAME

--- The most rounds of the checker's rewrites a refused snippet is given ([`lang.rewrite`]).
local ROUNDS <const> = 4

function Check.new(given: Check.Options): Check.State?, string
  local options, why = Pipeline.alone()
  if options == nil then return nil, why end
  local standard = options.standard or Pipeline.carried()
  local made = Driver.stubs(given.teal)
  local roots: mut {string} = {}
  local cosmic = false
  for _, word in ipairs(given.loads) do
    if word == "cosmic" then cosmic = true else roots[#roots + 1] = word end
  end
  local found: mut {string: Pipeline.Nearby} = {}
  local near = Nearby.provider(roots, found)
  -- The checker reads the standard library whatever a snippet may load: the holder's declarations are made of it.
  local carried = function(module: string): Driver.Source?
    return made(module) or standard(module)
  end
  options.standard = function(module: string): Driver.Source?
    return carried(module) or (if #roots > 0 then near(module) else nil end)
  end
  options.nearby = found
  -- A snippet runs once and no one reads it after: an unused name is no reason to refuse it.
  options.lax = true
  local c: Check.State = { roots = roots, cosmic = cosmic, found = found, carried = carried, options = options,
    kept = Pipeline.kept_alone(SNIPPET, options), given = given }
  return c, ""
end

--- Whether `code` binds `name` itself, as a local (`local Json = ...`, `local A, Json = ...`) or a local function.
local function binds(code: string, name: string): boolean
  for names in code:gmatch("%f[%w_]local%s+([%w_,%s]-)%s*[=<:\n]") do
    if (", " .. names .. ","):find("[,%s]" .. name .. "%s*,") ~= nil then return true end
  end
  return code:find("%f[%w_]local%s+function%s+" .. name .. "%f[^%w_]") ~= nil
end

--- The requires of each prelude module `code` reads a field of and does not bind itself (each it reads, where
--- `whole`), on one line: "" where it reads none. A "lib" entry is bound only where `cosmic` is false.
local function prelude_of(prelude: {{string}}, code: string, whole: boolean, cosmic: boolean): string
  local bound: mut {string} = {}
  for _, entry in ipairs(prelude) do
    local name, module = entry[1] or "", entry[2] or ""
    local let = entry[3] ~= "lib" or not cosmic
    if let and code:find("%f[%w_]" .. name .. "%s*[%.:]") ~= nil and (whole or not binds(code, name)) then
      bound[#bound + 1] = "local " .. name .. " = require(\"" .. module .. "\") "
    end
  end
  -- A snippet that begins with `(`, past a comment even, would be read as a call of the last require: `do end` ends
  -- the prelude first.
  if #bound > 0 then bound[#bound + 1] = "do end " end
  return table.concat(bound)
end

--- `lines` with a column of line 1 told as the snippet's own, `width` bytes of prelude before it taken off.
local function unshifted(lines: {string}, width: integer): {string}
  local out: mut {string} = {}
  for _, line in ipairs(lines) do
    local column, rest = line:match("^run%.tl:1:(%d+):(.*)$")
    local at = math.tointeger(tonumber(column))
    local told = if at ~= nil and rest ~= nil and at > width then
      "run.tl:1:" .. tostring(at - width) .. ":" .. rest else line end
    -- A place the message names on line 1 is the snippet's too.
    out[#out + 1] = told:gsub("declared at 1:(%d+)", function(c: string): string
      local n = math.tointeger(tonumber(c)) or 0
      return "declared at 1:" .. tostring(if n > width then n - width else n end)
    end)
  end
  return out
end

--- The edits of `made`, a refusal of a text with `width` bytes of prelude before the snippet, as places of the snippet:
--- an edit within the prelude is left out.
local function edits_of(made: Pipeline.Alone, width: integer): {Rewrite.Edit}
  local out: mut {Rewrite.Edit} = {}
  for _, e in ipairs(made.edits or {}) do
    if e.offset > width then
      out[#out + 1] = { code = e.code, y = e.y, x = if e.y == 1 then e.x - width else e.x end, offset = e.offset - width,
        length = e.length, before = e.before, after = e.after, text = e.text }
    end
  end
  return out
end

--- What `c`'s kept checker made of `code` and its prelude ([`prelude_of`]). Where the snippet binds a name of the
--- prelude itself, the prelude without it, else the whole one, else the refusal of the first. Otherwise, where that is
--- refused and the snippet alone is not, the snippet alone; where both are, the refusal of the one with the prelude,
--- unless it tells of a name the prelude declares (`declared at 1:C`, C within the prelude). A refusal's edits are the
--- snippet's.
local function snippet_check(c: Check.State, code: string): Pipeline.Alone
  local kept, cosmic = c.kept, c.cosmic
  local prelude = prelude_of(c.given.prelude, code, false, c.cosmic)
  local whole = prelude_of(c.given.prelude, code, true, c.cosmic)
  -- [`binds`] reads no comment or string apart: where it takes one for a binding and the snippet is refused for it,
  -- the whole prelude is tried.
  if whole ~= prelude then
    local fewer = kept:check(prelude .. code, not cosmic)
    if fewer.code ~= nil then return fewer end
    local all = kept:check(whole .. code, not cosmic)
    if all.code ~= nil then return all end
    return { code = nil, lines = unshifted(fewer.lines, #prelude), stages = fewer.stages,
      edits = edits_of(fewer, #prelude) }
  end
  if prelude == "" then return kept:check(code, not cosmic) end
  local made = kept:check(prelude .. code, not cosmic)
  if made.code ~= nil then return made end
  local alone = kept:check(code, not cosmic)
  if alone.code ~= nil then return alone end
  for _, line in ipairs(made.lines) do
    for column in line:gmatch("declared at 1:(%d+)") do
      local at = math.tointeger(tonumber(column)) or 0
      if at <= #prelude then return alone end
    end
  end
  return { code = nil, lines = unshifted(made.lines, #prelude), stages = made.stages, edits = edits_of(made, #prelude) }
end

--- What the checker made of `code` ([`snippet_check`]), and, where it refused the snippet and the checker's rewrites of
--- its errors ([`lang.rewrite`]) change it, what it made of the rewritten one and the lines that tell what they
--- changed. A rewritten snippet the checker passes runs, and one it still refuses is told with the errors the rewrites
--- leave. A rewrite adds no line, so a line of what is left is the line of the snippet as written.
local function checked_fixed(c: Check.State, code: string): Pipeline.Alone, {string}
  local rewritten = Rewrite.fixed(code, function(text: string): Pipeline.Alone
    return snippet_check(c, text)
  end, function(checked: Pipeline.Alone): {Rewrite.Edit}
    return if checked.code ~= nil then {} else checked.edits or {} end
  end, ROUNDS)
  return rewritten.checked, Rewrite.told(SNIPPET, rewritten.made)
end

function Check.may_require(c: Check.State, name: string): boolean
  if c.given.allow(name) then return true end
  if name == "cosmic" or name:sub(1, 7) == "cosmic." then return c.cosmic end
  return #c.roots > 0 and Nearby.find(c.roots, name) ~= nil
end

--- What snippets may load code from, as a refusal says it.
local function loads_of(c: Check.State): string
  local words: mut {string} = {}
  for _, w in ipairs(c.given.words.own) do
    words[#words + 1] = w
  end
  if c.cosmic then words[#words + 1] = "the standard library (cosmic.*)" end
  for _, root in ipairs(c.roots) do
    words[#words + 1] = "the modules of " .. (if root == "." then "the working directory" else root end)
  end
  return table.concat(words, ", ")
end

--- The trees snippets may load modules of, as a refusal says them.
local function loads_of_trees(c: Check.State): string
  local words: mut {string} = {}
  for _, root in ipairs(c.roots) do
    words[#words + 1] = if root == "." then "the working directory" else root end
  end
  return table.concat(words, " or ")
end

--- The lines refusing each module `code`, or a module of a tree it reaches, requires and `c` lets it load none of; {}
--- where it lets each.
local function unloadable(c: Check.State, code: string): {string}
  local told: mut {string} = {}
  local seen: mut {string: boolean} = {}
  local pending: mut {{string}} = { { SNIPPET, code } }
  while #pending > 0 do
    local item = assert(table.remove(pending))
    local file = assert(item[1])
    local required, _ = Pipeline.requires(file, assert(item[2]))
    for _, name in ipairs(required or {}) do
      if seen[file .. " " .. name] == nil then
        seen[file .. " " .. name] = true
        local tree_name = name ~= "cosmic" and name:sub(1, 7) ~= "cosmic." and not c.given.allow(name)
        local mine = if tree_name and #c.roots > 0 then Nearby.file(c.roots, name) else nil end
        local may = Check.may_require(c, name)
        if not may and mine ~= nil then
          -- In cosmic's own checkout: Nearby.find leaves a module the binary carries to the binary.
          told[#told + 1] = file .. ": require(" .. Json.quote(name) .. "): " .. mine.file .. " is in the tree, but " ..
            "this binary carries a module of that name, which a snippet may not require; " ..
            c.given.words.check(mine.file) .. " checks the tree's file"
        elseif not may and tree_name and #c.roots > 0 then
          local stem = name:gsub("%.", "/")
          told[#told + 1] = file .. ": require(" .. Json.quote(name) .. "): no module of that name: neither " .. stem ..
            ".tl nor " .. stem .. "/init.tl is in " .. loads_of_trees(c) .. "; write it first, or check the name"
        elseif not may then
          told[#told + 1] = file .. ": require(" .. Json.quote(name) .. "): a snippet here loads code only from " ..
            loads_of(c) .. " (" .. c.given.words.flag .. ")"
        elseif #c.roots > 0 then
          local near = Nearby.find(c.roots, name)
          if near ~= nil then pending[#pending + 1] = { near.file, near.text } end
        end
      end
    end
  end
  return told
end

--- A line for each `cosmic.*` module `code` requires whose file in one of `c`'s trees (cosmic's own checkout) differs
--- from the copy this binary carries, which is the one a snippet is checked against and runs: a refusal that reads the
--- binary's copy says so, so an edit of the tree's file is not taken for one the snippet saw.
local function shadowed(c: Check.State, code: string): {string}
  local told: mut {string} = {}
  if #c.roots == 0 or not c.cosmic then return told end
  local required, _ = Pipeline.requires(SNIPPET, code)
  for _, name in ipairs(required or {}) do
    if name == "cosmic" or name:sub(1, 7) == "cosmic." then
      local mine = Nearby.file(c.roots, name)
      -- The source the binary was built from, not the declarations the checker reads; a module it lacks has no copy.
      local carried = StandardText.source(name)
      if mine ~= nil and carried ~= nil and carried ~= mine.text then
        told[#told + 1] = SNIPPET .. ": require(" .. Json.quote(name) .. ") reads this binary's copy of " .. name ..
          ", not " .. mine.file .. ", which differs: a snippet runs the standard library the tool was built with; " ..
          c.given.words.check(mine.file) .. " checks a file against the tree's copy"
      end
    end
  end
  return told
end

--- Makes `c`'s checker anew where a module of its trees it read has changed on disk, or where `code` requires one it has
--- not read: a module the checker found missing before may be there now.
local function refresh(c: Check.State, code: string)
  if #c.roots == 0 then return end
  local moved = Nearby.moved(c.roots, c.found)
  if not moved then
    local required, _ = Pipeline.requires(SNIPPET, code)
    for _, name in ipairs(required or {}) do
      if c.found[name] == nil and Nearby.find(c.roots, name) ~= nil then
        moved = true
      end
    end
  end
  if moved then
    for name in pairs(c.found) do
      c.found[name] = nil
    end
    c.kept = Pipeline.kept_alone(SNIPPET, c.options)
  end
end

function Check.snippet(c: Check.State, code: string): Check.Made
  local refusals = unloadable(c, code)
  if #refusals > 0 then return { lua = nil, lines = refusals, fixed = {}, nearby = {} } end
  refresh(c, code)
  local made, fixed = checked_fixed(c, code)
  if made.code == nil then
    local lines: mut {string} = {}
    for _, said in ipairs(made.lines) do
      lines[#lines + 1] = said
    end
    for _, said in ipairs(shadowed(c, code)) do
      lines[#lines + 1] = said
    end
    return { lua = nil, lines = lines, fixed = fixed, nearby = {} }
  end
  local nearby: mut {string: standalone.Near} = {}
  for name, near_lua in pairs(made.nearby or {}) do
    local near = c.found[name]
    if near ~= nil then nearby[name] = { file = near.file, code = near_lua } end
  end
  return { lua = made.code, lines = {}, fixed = fixed, nearby = nearby }
end

function Check.file(c: Check.State, path: string, text: string): {string}
  local given = c.options
  local found: mut {string: Pipeline.Nearby} = {}
  local near = Nearby.provider(c.roots, found)
  local carried = c.carried
  local trees = #c.roots > 0
  -- The trees that are cosmic's own to this tool (it was built from them): there, as `cosmic fix` reads it, a
  -- `cosmic.*` module is read from the tree, so a file is checked against the stdlib it is beside, not the one built.
  local own = Nearby.own(c.roots, Store.meta("built_from"))
  local strict: Pipeline.Options = { globals = given.globals, types = given.types, project = given.project,
    lax = false, nearby = found, standard = function(module: string): Driver.Source?
      -- Only the stdlib's names: the tree's other modules go through `near`, which records them as found.
      local stdlib = module == "cosmic" or module:sub(1, 7) == "cosmic."
      if #own > 0 and stdlib then
        local mine = Nearby.file(own, module)
        if mine ~= nil then return Driver.source(module, mine.file, mine.text, "tl") end
      end
      -- Any other module of the trees is the tree's file, as `cosmic fix` reads it, though the binary carries one of
      -- its name (a tree module of the checkout the tool was built from), which `near` leaves to the binary.
      -- A module of the holder's own stays the holder's, as a snippet runs it.
      local holders = c.given.allow(module)
      local mine = if trees and not stdlib and not holders then Nearby.file(c.roots, module) else nil end
      if mine ~= nil then
        found[module] = mine
        return Driver.source(module, mine.file, mine.text, "tl")
      end
      return carried(module) or (if trees then near(module) else nil end)
    end }
  local made = Pipeline.checked_alone(path, text, strict, path:sub(-8) == "_test.tl")
  if made.code ~= nil then return {} end
  -- As `cosmic fix` reads a file of a tree, the findings its `-- checked:` markers hold are not findings.
  return Markers.unheld(path, text, made.lines)
end

function Check.load<M>(c: Check.State, made: Check.Made, values: {string: M}): standalone.Main?, string
  return standalone.loaded_with(SNIPPET, assert(made.lua), values, made.nearby, function(name: string): boolean
    return Check.may_require(c, name)
  end)
end

return Check
