--- The command lines `serve` starts its sessions with: one function each, so `serve`, its pool of children and
--- `cosmic eval` (which runs a task as serve would) start a session the same way. Each takes and gives whole argv
--- lists, `{program, "agent", "rpc", ...}`, and reads no state.
---
---     local got = Lines.from_serve("/bin/cosmic", { "agent", "serve", "--port", "1", "--commands" })
---     assert(table.concat(got.root, " ") == "/bin/cosmic agent rpc --commands")
---     assert(table.concat(got.child, " ") == "/bin/cosmic agent rpc --commands --new")
--- @public

local Config = require("cosmic.agent.config")

local record Lines
  --- What serve's own command line makes: the rpc line of its root, and the line each child starts from.
  record Made
    root: {string}
    child: {string}
  end
  --- The options of `serve` alone, which its rpc child is not given.
  SERVE_ONLY: {string: boolean}
  --- Of [`Lines.SERVE_ONLY`], the options that take no value.
  SERVE_BARE: {string: boolean}
  --- The role of a project's meta session.
  META_ROLE: string
  --- How serve starts one child session ([`cmd.cosmic.agent.web.children`]).
  record Start
    --- The session to go on with; nil for a new one.
    id?: integer
    --- Its config, which holds in place of the child line's flags.
    config: Config.Settings
    --- For a meta session: the project a new one is made in.
    project?: integer
    --- For any other session: the meta session it is a sibling of (0 or nil: none).
    under?: integer
  end
end

Lines.SERVE_ONLY = { ["--port"] = true, ["--origin"] = true, ["--socket"] = true, ["--login"] = true, ["--open"] = true,
  ["--bind"] = true, ["--assets"] = true, ["--restart-file"] = true, ["--releases"] = true, ["--manager"] = true,
  ["--reach"] = true, ["--url"] = true, ["--new-token"] = true, ["--supervise"] = true, ["--tailscaled"] = true,
  ["--user"] = true, ["--lines"] = true }

Lines.SERVE_BARE = { ["--open"] = true, ["--manager"] = true, ["--url"] = true, ["--new-token"] = true,
  ["--supervise"] = true, ["--lines"] = true }

Lines.META_ROLE = "meta"

--- The name of an option word: `--x` of `--x=v`, or the word itself.
local function option(word: string): string
  return word:match("^(%-%-[%w-]+)=") or word
end

--- `words` less each option `drop` names (with its value, where `valued` says it takes one).
local function without(words: {string}, drop: {string: boolean}, valued: {string: boolean}): {string}
  local out: mut {string} = {}
  local i = 1
  while i <= #words do
    local word = words[i] or ""
    i = i + 1
    local name = option(word)
    if name == word and drop[word] == true then
      if valued[word] == true then i = i + 1 end
    elseif drop[name] ~= true then
      out[#out + 1] = word
    end
  end
  return out
end

--- Serve's words, `{"agent", "serve", ...}`, run as `program`: the root's rpc line (serve's options dropped) and a
--- child's (the root's, less what names the session it goes on with, and `--new`).
function Lines.from_serve(program: string, argv: {string}): Lines.Made
  local root: mut {string} = { program, "agent", "rpc" }
  local i = 3
  while i <= #argv do
    local word = argv[i] or ""
    i = i + 1
    local name = option(word)
    if name == word and Lines.SERVE_ONLY[word] == true then
      if Lines.SERVE_BARE[word] ~= true then i = i + 1 end
    elseif Lines.SERVE_ONLY[name] ~= true then
      root[#root + 1] = word
    end
  end
  local child: mut {string} = {}
  for _, word in ipairs(without(root, { ["--session"] = true, ["--parent"] = true, ["--continue"] = true,
      ["--fork"] = true, ["--new"] = true }, { ["--session"] = true, ["--parent"] = true })) do
    child[#child + 1] = word
  end
  child[#child + 1] = "--new"
  return { root = root, child = child }
end

--- The first session's line, the directory's meta session: `root` less what names a session or a role, then the
--- meta session `meta` (nil: a new one), its role, and `--children`.
function Lines.meta(root: {string}, meta?: integer): {string}
  local first: mut {string} = {}
  for _, word in ipairs(without(root, { ["--session"] = true, ["--continue"] = true, ["--fork"] = true,
      ["--new"] = true, ["--role"] = true }, { ["--session"] = true, ["--role"] = true })) do
    first[#first + 1] = word
  end
  if meta ~= nil then
    first[#first + 1] = "--session"
    first[#first + 1] = tostring(meta)
  else
    first[#first + 1] = "--new"
  end
  first[#first + 1] = "--role"
  first[#first + 1] = Lines.META_ROLE
  first[#first + 1] = "--children"
  return first
end

--- A child's line: `child` with the config `s.config` applied, the session `s.id` (else `--new`), and either the
--- meta session's `--children` (and `--project`) or the `--root` it is a sibling of.
function Lines.start(child: {string}, s: Lines.Start): {string}
  local words: mut {string} = {}
  for _, word in ipairs(child) do
    if s.id == nil or word ~= "--new" then words[#words + 1] = word end
  end
  local argv: mut {string} = {}
  for _, word in ipairs(Config.apply(words, s.config)) do
    argv[#argv + 1] = word
  end
  if s.id ~= nil then
    argv[#argv + 1] = "--session"
    argv[#argv + 1] = tostring(s.id)
  end
  if s.config.role == Lines.META_ROLE then
    argv[#argv + 1] = "--children"
    if s.id == nil and s.project ~= nil then
      argv[#argv + 1] = "--project"
      argv[#argv + 1] = tostring(s.project)
    end
  else
    local under = s.under
    if under ~= nil and under ~= 0 then
      argv[#argv + 1] = "--root"
      argv[#argv + 1] = tostring(under)
    end
  end
  return argv
end

return Lines
