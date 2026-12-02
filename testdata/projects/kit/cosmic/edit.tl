--- @public
--- Replacements of exact text in a file's body, as [`Edit.file`] and cosmic agent's edit tool make them: each old text must be in
--- the body once, as it was before any replacement, and no two may overlap. The body is matched with LF line ends, as a model writes them, and a body of CRLF line ends keeps them.
---
---     local body = assert(Edit.apply("one teh two\n", { { old = "teh", new = "the" } }, "notes.txt", "old"))

local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")

local record Edit
  --- One replacement: `old`, which the body holds once, becomes `new`.
  record Replacement
    --- The text to replace.
    old: string
    --- What takes its place.
    new: string
  end
end

--- `text` with LF line ends.
local function lf(text: string): string
  local out = text:gsub("\r\n", "\n")
  return out
end

--- `raw` with each of `edits` made, and how many were; or nil and why not, naming `path` and the replacements'
--- field `field` (as `oldText` for the tool), and each replacement by its index from `first` (0 where nil, as a JSON
--- list counts; 1 for a snippet's list).
function Edit.apply(raw: string, edits: {Edit.Replacement}, path: string, field: string, first?: integer):
    (string, integer) | (nil, string)
  if #edits == 0 then return nil, "edits must hold at least one replacement" end
  local crlf = raw:find("\r\n", 1, true) ~= nil
  local body = lf(raw)
  local order: mut {integer} = {}
  local starts: mut {integer: integer} = {}
  for i, e in ipairs(edits) do
    local name = string.format("edits[%d]", i - 1 + (first or 0))
    local old = lf(e.old)
    if old == "" then return nil, name .. "." .. field .. " must not be empty" end
    local at = body:find(old, 1, true)
