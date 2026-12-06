--- What a new chat starts with where nothing names it: its kind (a cosmic chat, or Claude Code in bridge mode), its
--- model and its effort. They are the settings AGENT_KIND, AGENT_MODEL and AGENT_EFFORT in settings.db
--- ([`cosmic.agent.settings`]), so `cosmic agent default`, a chat's /default and the page's /model --default set the
--- same values. `cosmic agent new` starts a chat with them; herdr's new-chat key (cmd-n in the cosmic layout) runs it.
---
---     cosmic agent default                    what new chats start with
---     cosmic agent default bridge opus high   Claude Code, on Opus, at high effort
---     cosmic agent default clear              back to cosmic's own defaults
---     cosmic agent new 'fix the login test'   a new chat of the default kind, its first prompt given

local Base = require("cmd.cosmic.agent.base")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Config = require("cosmic.agent.config")
local Flags = require("cosmic.flags")
local Settings = require("cosmic.agent.settings")
local type Sqlite = require("cosmic.sqlite")

local record Defaults
  --- A chat's kind, by name ([`Kinds.BY_NAME`]): cosmic's own agent, Claude Code in bridge mode, or any other.
  type Kind = string
  --- What new chats start with; nil where cosmic's own default holds (cosmic, the agent's model, its effort).
  record Chosen
    mut kind?: Kind
    mut model?: string
    mut effort?: string
  end
  --- What a /default or `cosmic agent default` line asks: the values to set, or `clear` to let all go.
  record Change
    mut clear: boolean
    mut kind?: Kind
    mut model?: string
    mut effort?: string
  end
end

local type Run = Base.Run

--- `word` as a kind, nil where it is none.
local function kind_of(word?: string): Defaults.Kind?
  if word ~= nil and Kinds.BY_NAME[word] ~= nil then return word end
  return nil
end

-- The kinds as a person picks one: "cosmic or bridge".
local function either(): string
  local names = Kinds.names()
  if #names == 1 then return names[1] end
  return table.concat(names, ", ", 1, #names - 1) .. " or " .. names[#names]!
end

local EFFORTS <const>: {string: boolean} = { low = true, medium = true, high = true, xhigh = true, max = true }

--- What the `words` of a /default line ask: each word is a kind (cosmic, bridge), an effort (low to max), `clear`,
--- or else a model. Nil and why where a word is none of those, or two words say the same thing.
---
---     local c = assert(Defaults.parse({ "bridge", "opus", "high" }))
---     assert(c.kind == "bridge" and c.model == "opus" and c.effort == "high" and not c.clear)
function Defaults.parse(words: {string}): Defaults.Change?, string
  local c: Defaults.Change = { clear = false }
  for _, word in ipairs(words) do
    local w = word:lower()
    if w == "clear" then
      c.clear = true
    elseif kind_of(w) ~= nil then
      if c.kind ~= nil then return nil, "name one kind: " .. either() end
      c.kind = kind_of(w)
    elseif EFFORTS[w] == true then
      if c.effort ~= nil then return nil, "name one effort: low, medium, high, xhigh or max" end
      c.effort = w
    else
      local ok, why = Config.default("model", word)
      if not ok then return nil, why end
      local had = c.model
      if had ~= nil then return nil, "name one model; " .. had .. " and " .. word .. " are two" end
      c.model = word
    end
  end
  if c.clear and (c.kind ~= nil or c.model ~= nil or c.effort ~= nil) then
    return nil, "clear takes no other words"
  end
  return c, ""
end

--- `chosen` as a person reads it: "cosmic · sonnet · high effort", with "default" for what is not chosen.
---
---     assert(Defaults.said({ kind = "bridge", model = "opus" }) == "bridge · opus · default effort")
function Defaults.said(chosen: Defaults.Chosen): string
  local effort = chosen.effort
  return (chosen.kind or "cosmic") .. " · " .. (chosen.model or "default model") .. " · " ..
    (if effort ~= nil then effort .. " effort" else "default effort" end)
end

--- The command line, after the tool's own name, that starts a new chat as `chosen` says, its first prompt `words`.
--- A model named vendor/name is OpenRouter's, which a kind that takes no routed models (Claude Code) cannot use: its
--- line leaves it out.
---
---     local a = Defaults.argv({ kind = "bridge", model = "opus" }, { "hi" })
---     assert(table.concat(a, " ") == "agent bridge --model opus -- hi")
---     assert(table.concat(Defaults.argv({}, {}), " ") == "agent chat --new")
function Defaults.argv(chosen: Defaults.Chosen, words: {string}): {string}
  local kind = Kinds.BY_NAME[chosen.kind or "cosmic"] or Kinds.COSMIC
  local out: mut {string} = {}
  for _, w in ipairs(kind.start) do
    out[#out + 1] = w
  end
  local model = chosen.model
  if model ~= nil and (kind.routed_models or model:find("/", 1, true) == nil) then
    out[#out + 1] = "--model"
    out[#out + 1] = model
  end
  local effort = chosen.effort
  if effort ~= nil then
    out[#out + 1] = "--effort"
    out[#out + 1] = effort
  end
  if #words > 0 then
    out[#out + 1] = "--"
    for _, w in ipairs(words) do
      out[#out + 1] = w
    end
  end
  return out
end

--- What new chats start with, read from `env` (the environment, then settings.db: [`Base.env_of`]). A value that is
--- not one counts as none.
function Defaults.chosen(env: function(name: string): string?): Defaults.Chosen
  local kind = env("AGENT_KIND")
  local model = env("AGENT_MODEL")
  local effort = env("AGENT_EFFORT")
  local function ok(name: string, value?: string): boolean
    if value == nil or value == "" then return false end
    local good, _ = Config.default(name, value)
    return good
  end
  return {
    kind = kind_of(kind),
    model = if ok("model", model) then model else nil end,
    effort = if ok("effort", effort) then effort else nil end,
  }
end

--- Makes change `c` in settings.db: what new chats start with now, or nil and why.
function Defaults.change(r: Run, c: Defaults.Change): Defaults.Chosen?, string
  local path, why = Base.settings_path(r)
  if path == nil then return nil, why end
  local db, open_why = Settings.open(path)
  if db == nil then return nil, open_why end
  local function one(handle: Sqlite.Handle, name: string, value?: string): boolean, string
    if not c.clear and value == nil then return true, "" end
    return Settings.set(handle, name, if c.clear then nil else value end)
  end
  local function put(handle: Sqlite.Handle): boolean, string
    local kind_ok, kind_why = one(handle, "AGENT_KIND", c.kind)
    if not kind_ok then return false, kind_why end
    local model_ok, model_why = one(handle, "AGENT_MODEL", c.model)
    if not model_ok then return false, model_why end
    local effort_ok, effort_why = one(handle, "AGENT_EFFORT", c.effort)
    if not effort_ok then return false, effort_why end
    return true, ""
  end
  local ok, put_why = put(db)
  local _, _ = db:close()
  if not ok then return nil, put_why end
  return Defaults.chosen(Base.env_of(r)), ""
end

--- What a chat says for the /default `line`: with no words, what new chats start with; with words
--- ([`Defaults.parse`]), sets them first.
function Defaults.line(r: Run, line: string): string
  local words: mut {string} = {}
  for w in (line:match("^/default%s*(.-)%s*$") or ""):gmatch("%S+") do
    words[#words + 1] = w
  end
  if #words == 0 then
    return "new chats start as " .. Defaults.said(Defaults.chosen(Base.env_of(r))) ..
      ": /default " .. table.concat(Kinds.names(), "|") .. ", a model, an effort (low to max), or clear"
  end
  local c, why = Defaults.parse(words)
  if c == nil then return "/default: " .. why end
  local chosen, change_why = Defaults.change(r, c)
  if chosen == nil then return "/default: " .. change_why end
  return "new chats start as " .. Defaults.said(chosen)
end

--- Whether `line` is a /default line, which the chat answers itself.
function Defaults.is(line: string): boolean
  return line == "/default" or line:sub(1, 9) == "/default "
end

--- `cosmic agent default [words]`: 0, or 2 where the words are refused, 1 where the settings cannot be written.
function Defaults.cli(r: Run, got: Flags.Parsed): integer
  if #got.words == 0 then
    r.io.out(Defaults.said(Defaults.chosen(Base.env_of(r))))
    return Base.OK
  end
  local c, why = Defaults.parse(got.words)
  if c == nil then
    r.complain("default: " .. why)
    return Base.REFUSED
  end
  local chosen, change_why = Defaults.change(r, c)
  if chosen == nil then
    r.complain("default: " .. change_why)
    return Base.FAILED
  end
  r.io.out(Defaults.said(chosen))
  return Base.OK
end

--- The command line `cosmic agent new [--kind k] [--model m] [--effort e] [prompt...]` stands for: the flags,
--- else the defaults ([`Defaults.chosen`]). Nil and why where --kind is not one.
function Defaults.new_argv(r: Run, got: Flags.Parsed): {string}?, string
  local chosen = Defaults.chosen(Base.env_of(r))
  local kind = got.values["--kind"]
  if kind ~= nil then
    if kind_of(kind) == nil then return nil, "--kind is " .. either() end
    chosen.kind = kind_of(kind)
  end
  chosen.model = got.values["--model"] or chosen.model
  chosen.effort = got.values["--effort"] or chosen.effort
  return Defaults.argv(chosen, got.words), ""
end

return Defaults
