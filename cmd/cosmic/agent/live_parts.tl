--- The components of `cosmic agent live`'s view: templates the agent keeps in a directory (`components/` beside the
--- view) and uses in view.html as tags, so a view is short to write and keeps one look. Each `<name>.html` begins
--- with a comment that says what it is and names its slots, then the markup, where `{{slot}}` takes the tag's
--- attribute of that name (as written, already escaped) and `{{body}}` what the tag holds:
---
---     <!-- a big number and what it counts; slots: value, label -->
---     <div class="card"><div class="big">{{value}}</div><div class="muted">{{label}}</div></div>
---
--- `<c-stat value="17k" label="users"></c-stat>` (or `<c-stat value="17k" label="users"/>`) in the view is that
--- markup. A `<name>.css` beside it is the component's style, put once at the head of the expanded view.

local Fs = require("cosmic.fs")

local record LiveParts
  --- One component: what it is (the first comment's words), its markup, and its style.
  record Part
    about: string
    markup: string
    css: string
  end

  --- The components by name.
  type Library = {string: Part}
end

--- The longest a view's components nest: past it a tag stays as it is.
local DEPTH <const> = 4

--- The component of the files `html` and `css` (nil for none).
function LiveParts.part(html: string, css?: string): LiveParts.Part
  local about, rest = html:match("^%s*<!%-%-%s*(.-)%s*%-%->%s*(.*)$")
  if about == nil or rest == nil then return { about = "", markup = html, css = css or "" } end
  return { about = about, markup = rest, css = css or "" }
end

--- The components in `dir`, by name; an empty library where there is none.
function LiveParts.load(dir: string): LiveParts.Library
  local lib: mut {string: LiveParts.Part} = {}
  local names, _ = Fs.list(dir)
  for _, file in ipairs(names or {}) do
    local name = file:match("^([%w%-]+)%.html$")
    if name ~= nil then
      local html, _ = Fs.read(dir .. "/" .. file)
      local css, _ = Fs.read(dir .. "/" .. name .. ".css")
      if html ~= nil then lib[name] = LiveParts.part(html, css) end
    end
  end
  return lib
end

--- The library as the prompt names it: a line per component, `c-name: what it is`, sorted.
function LiveParts.index(lib: LiveParts.Library): string
  local names: mut {string} = {}
  for name, _ in pairs(lib) do
    names[#names + 1] = name
  end
  table.sort(names)
  local lines: mut {string} = {}
  for _, name in ipairs(names) do
    local about = lib[name]!.about
    lines[#lines + 1] = "c-" .. name .. (if about ~= "" then ": " .. about else "" end)
  end
  return table.concat(lines, "\n")
end

--- The attributes of a tag's text, by name.
local function attributes(text: string): {string: string}
  local out: mut {string: string} = {}
  for name, value in text:gmatch('([%w_%-]+)%s*=%s*"([^"]*)"') do
    out[name] = value
  end
  for name, value in text:gmatch("([%w_%-]+)%s*=%s*'([^']*)'") do
    out[name] = value
  end
  return out
end

--- One component's markup, its slots filled from `attrs` and `body`; an unknown slot is empty.
local function fill(part: LiveParts.Part, attrs: {string: string}, body: string): string
  return (part.markup:gsub("{{%s*([%w_%-]+)%s*}}", function(slot: string): string
    if slot == "body" then return body end
    return attrs[slot] or ""
  end))
end

--- One pass over `html`: each component tag whose name `lib` knows becomes its markup; an unknown one says so.
--- Returns the html and whether anything changed.
local function pass(html: string, lib: LiveParts.Library, used: mut {string: boolean}): (string, boolean)
  local out: mut {string} = {}
  local at, changed = 1, false
  while true do
    local s, e, name, attrs = html:find("<c%-([%w%-]+)([^>]*)>", at)
    if s == nil or e == nil or name == nil or attrs == nil then break end
    local self_closing = attrs:match("/%s*$") ~= nil
    out[#out + 1] = html:sub(at, s - 1)
    local body = ""
    local finish = e
    if not self_closing then
      local escaped = (name:gsub("%-", "%%-"))
      local cs, ce = html:find("</c%-" .. escaped .. "%s*>", e + 1)
      if cs ~= nil and ce ~= nil then
        body = html:sub(e + 1, cs - 1)
        finish = ce
      end
    end
    local part = lib[name]
    if part == nil then
      out[#out + 1] = '<div class="bad">no component c-' .. name .. "</div>"
    else
      out[#out + 1] = fill(part, attributes(attrs), body)
      used[name] = true
    end
    changed = true
    at = finish + 1
  end
  out[#out + 1] = html:sub(at)
  return table.concat(out), changed
end

--- `html` with its component tags expanded (nested ones too, to [`DEPTH`]), and the styles of the components it
--- used put once at its head.
function LiveParts.expand(html: string, lib: LiveParts.Library): string
  local used: mut {string: boolean} = {}
  local out = html
  for _ = 1, DEPTH do
    local changed: boolean
    out, changed = pass(out, lib, used)
    if not changed then break end
  end
  local styles: mut {string} = {}
  local names: mut {string} = {}
  for name, _ in pairs(used) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local css = lib[name]!.css
    if css ~= "" then styles[#styles + 1] = css end
  end
  if #styles == 0 then return out end
  return "<style>" .. table.concat(styles, "\n") .. "</style>" .. out
end

return LiveParts
