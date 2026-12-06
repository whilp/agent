--- `cosmic pack`: shows the launcher and cores a binary carries, or writes
--- a copy that carries other parts ([`cmd.cosmic.help.pack`]).
---
--- The layouts are [`build.artifact`]'s: a portable program (launcher,
--- stored cores, manifest, database, trailer) and a host program (one raw
--- core at offset 0, then the database). A host program `pack` writes keeps
--- the portable prefix too, less its own core's stored range
--- ([`artifact.host_of`]), so `--with launcher` can lay the portable
--- program out again ([`artifact.portable_of`]). Choosing cores goes
--- through the same two steps: the cores left out become placeholders
--- ([`artifact.placeholder`]).

local Verb = require("cmd.cosmic.help.pack")
local Clock = require("cosmic.clock")
local Compress = require("cosmic.compress")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local artifact = require("build.artifact")
local type raw_store = require("cosmic.internal.store")
local clock = require("build.clock")
local plural = require("build.plural")
local logger = require("build.logger")
local log = logger.log
local verb_spec = require("cmd.cosmic.verb_spec")

local record pack
  --- The verb's registration: see cmd/cosmic/verb_spec.tl.
  mut spec: verb_spec.Spec

  --- What [`pack.repack`] wrote.
  record Written
    --- The new binary.
    bytes: string
    --- A line for a person: what changed.
    said: string
  end
end

local usage <const> = Flags.usage(Verb, "cosmic pack")

local function decode(frame: string, length: integer): string?, string
  local bytes, why = Compress.decode("zstd", frame, { max_bytes = length })
  if bytes == nil then return nil, tostring(why) end
  return bytes, ""
end

local function compress(core: string): string?, string
  local frame, why = Compress.encode("zstd", core, { level = artifact.zstd_level() })
  if frame == nil then return nil, tostring(why) end
  return frame, ""
end

--- `n` bytes for a person: 16 KiB, 3.2 MiB.
local function size(n: integer): string
  if n < 1024 * 1024 then return string.format("%d KiB", (n + 1023) // 1024) end
  return string.format("%.1f MiB", n / (1024 * 1024))
end

--- The lines `cosmic pack <file>` prints for `bytes`.
function pack.describe(bytes: string): {string}?, string
  local parts, trouble = artifact.parts(bytes)
  if parts == nil then return nil, trouble end
  local lines: mut {string} = {}
  for _, part in ipairs(parts) do
    lines[#lines + 1] = string.format("%-14s %-12s %s", part.name, part.state, size(part.size))
  end
  return lines, ""
end

--- The words of a comma list.
local function split_list(text?: string): {string}
  local out: mut {string} = {}
  if text == nil then return out end
  for word in text:gmatch("[^,%s]+") do
    out[#out + 1] = word
  end
  return out
end

--- `bytes` with the parts of `with` added and those of `without` left out
--- ([`cmd.cosmic.help.pack`]). `here` is the system a host program is
--- written for where `arch` names none.
function pack.repack(bytes: string, with: {string}, without: {string}, here: string?,
                     arch?: string): pack.Written?, string
  local parts, trouble = artifact.parts(bytes)
  if parts == nil then return nil, trouble end
  -- What the file carries now, by name, and what it can carry.
  local known: mut {string:boolean} = {}
  local present: mut {string:boolean} = {}
  local systems: mut {string} = {}
  local portable = false
  for _, part in ipairs(parts) do
    known[part.name] = true
    if part.name == "launcher" then
      portable = part.state == "runs"
    else
      systems[#systems + 1] = part.name
      if part.state ~= "placeholder" then present[part.name] = true end
    end
  end
  if known["launcher"] ~= true then
    return nil, "it is a host program that keeps no launcher (as `cosmic build --host` writes), so it has no parts to change"
  end
  local want: mut {string:boolean} = {}
  for name in pairs(present) do
    want[name] = true
  end
  want["launcher"] = portable
  for _, name in ipairs(with) do
    if known[name] ~= true then
      return nil, "no part " .. name .. "; it has launcher, " .. table.concat(systems, ", ")
    end
    if name ~= "launcher" and present[name] ~= true then
      return nil, "it carries no core for " .. name .. " to add"
    end
    want[name] = true
  end
  for _, name in ipairs(without) do
    if known[name] ~= true then
      return nil, "no part " .. name .. "; it has launcher, " .. table.concat(systems, ", ")
    end
    want[name] = false
  end
  local cores: mut {string} = {}
  local same = true
  for _, name in ipairs(systems) do
    if want[name] == true then cores[#cores + 1] = name end
    if (want[name] == true) ~= (present[name] == true) then same = false end
  end
  if #cores == 0 then return nil, "it would carry no core" end

  -- The portable program, with the cores chosen.
  local program = bytes
  local identical = false
  if not portable or not same then
    local source = bytes
    if portable then
      -- Through a host program of the first core kept: portable_of chooses cores.
      local host, host_trouble = artifact.host_of(bytes, cores[1], decode)
      if host == nil then return nil, host_trouble end
      source = host
    end
    local made, made_trouble = artifact.portable_of(source, compress, if same then nil else cores end)
    if made == nil then return nil, made_trouble end
    program = made.bytes
    identical = made.identical
  end
  if want["launcher"] == true then
    local said: string
    if portable then
      said = "a portable program with " .. table.concat(cores, ", ")
    elseif identical then
      said = "the portable program it was made from, byte for byte"
    elseif same then
      said = "a portable program of the same cores; this cosmic compressed the host core to other bytes"
    else
      said = "a portable program with " .. table.concat(cores, ", ")
    end
    return { bytes = program, said = said }, ""
  end
  local system = arch or here
  if system == nil then
    return nil, "cannot tell which system this is; name one with --arch"
  end
  if want[system] ~= true then
    return nil, "the host program's core would be " .. system .. ", which it leaves out; name another with --arch"
  end
  local host, host_trouble = artifact.host_of(program, system, decode)
  if host == nil then return nil, host_trouble end
  local more = if #cores > 1 then " and " .. plural.count(#cores - 1, "more core") else "" end
  return { bytes = host, said = "a host program for " .. system .. " that keeps the launcher" .. more }, ""
end

--- The system this cosmic runs on, by its own core's identity, as
--- [`artifact.system_of`] names it in `bytes`' launcher; nil where it has none.
local function here_in(bytes: string): string?
  local core, _ = artifact.trusted_core()
  if core == nil then return nil end
  local split, _ = artifact.split(bytes)
  if split == nil then return nil end
  if not split.host then
    return artifact.system_of(split.head, core.target_id, core.configuration_id)
  end
  local host, _ = artifact.host_parts(bytes)
  local kept = if host ~= nil then host.kept else nil end
  if kept == nil then return nil end
  return artifact.system_of(kept, core.target_id, core.configuration_id)
end

local function same_file(a: string, b: string): boolean
  local sa, _ = Fs.stat(a)
  local sb, _ = Fs.stat(b)
  return sa ~= nil and sb ~= nil and sa.dev == sb.dev and sa.ino == sb.ino
end

--- `cosmic pack`'s command line.
local function run(argv: {string}): integer
  local started = Clock.monotonic_ns()
  local function refuse(why: string): integer
    log:complain("pack: " .. why .. "; " .. usage)
    return 2
  end
  local parsed, parse_trouble = Flags.parse(argv, 2, assert(Verb.spec))
  if parsed == nil then return refuse(parse_trouble) end
  if #parsed.words > 1 then return refuse("it takes one file") end
  local out = parsed.values["-o"]
  local with = split_list(parsed.values["--with"])
  local without = split_list(parsed.values["--without"])
  local arch = parsed.values["--arch"]
  if out == nil and (#with > 0 or #without > 0 or arch ~= nil) then
    return refuse("--with, --without and --arch change a copy, which -o names")
  end
  -- The running binary is the file startup retained a descriptor on, where one is.
  local path = parsed.words[1]
  local bytes: string?
  local held: raw_store.ArtifactFile? = nil
  if path == nil then
    local running, trouble = Proc.executable()
    if running == nil then
      log:complain("pack: " .. tostring(trouble))
      return 1
    end
    path = running
    local file, _ = artifact.trusted_file(true)
    held = file
  end
  if held ~= nil then
    bytes = held.bytes
  else
    local read, read_trouble = Flags.read(path)
    if read == nil then
      log:complain("pack: " .. read_trouble)
      return 1
    end
    bytes = read
  end
  if out == nil then
    local lines, trouble = pack.describe(bytes)
    if lines == nil then
      log:complain("pack: " .. path .. ": " .. trouble)
      return 1
    end
    for _, line in ipairs(lines) do
      log:say(line)
    end
    local _, _ = logger.summary("pack", plural.count(#lines, "part") .. " of " .. path .. ", " .. clock.took(started))
    return 0
  end
  if out ~= "-" and path ~= "-" and same_file(path, out) then
    log:complain("pack: " .. out .. " is the file it reads, which is never written")
    return 1
  end
  local written, trouble = pack.repack(bytes, with, without, here_in(bytes), arch)
  if written == nil then
    log:complain("pack: " .. path .. ": " .. trouble)
    return 1
  end
  local ok, write_trouble = Flags.write(out, written.bytes, 0x1ed)
  if not ok then
    log:complain("pack: " .. write_trouble)
    return 1
  end
  if out ~= "-" then log:say(out) end
  local _, _ = logger.summary("pack", "wrote " .. written.said .. ", " .. clock.took(started))
  return 0
end

pack.spec = {
  name = "pack",
  guide = "none: changes the form of a built binary, which `cosmic help pack` describes",
  tests = { "cmd.cosmic.pack_test" },
  run = function(argv: {string}): integer return run(argv) end,
  bare = false,
  takes = "a file",
}

return pack
