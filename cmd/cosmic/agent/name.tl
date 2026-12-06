--- A session's name, as the page shows it: what the namer said, where it is a short title, else the first
--- words of the first prompt. A namer that asks for more context, or answers in sentences, names nothing.

local record Name
  --- Whether `said`, the namer's answer, is a short title: 2 to 4 words, at most 48 bytes, one line, no
  --- question, and not the model speaking of itself ("I need more context").
  ok: function(said: string): boolean
  --- A name from `prompt`, a session's first prompt: its first words, without the page's own lines ("[you ran
  --- ...]", "[begin]" first, "[sent ...]" last); nil where it has none.
  from_prompt: function(prompt: string): string?
end

--- The most words and bytes of a name.
local WORDS <const> = 4
local BYTES <const> = 48

function Name.ok(said: string): boolean
  local text = said:match("^%s*(.-)%s*$") or ""
  if text == "" or #text > BYTES or text:find("[\n?]") ~= nil then return false end
  local n = 0
  for _ in text:gmatch("%S+") do
    n = n + 1
  end
  if n < 2 or n > WORDS then return false end
  local first = (text:match("^(%S+)") or ""):lower()
  if first == "i" or first:match("^i'") ~= nil or first == "sorry" or first == "please" then
    return false
  end
  return true
end

function Name.from_prompt(prompt: string): string?
  local left = prompt
  while true do
    local after = left:match("^%[[^\n]*%]\n(.*)$")
    if after == nil then break end
    left = after
  end
  -- And the last ones ("[sent Tue 2026-12-01 ...]", the reader's local time, which the page adds).
  while true do
    local before = left:match("^(.-)%s*\n%[[^\n]*%]%s*$")
    if before == nil then break end
    left = before
  end
  if left:match("^%[[^\n]*%]$") ~= nil then return nil end
  local words: mut {string} = {}
  for word in left:gmatch("%S+") do
    if #words >= WORDS then break end
    words[#words + 1] = word
  end
  if #words == 0 then return nil end
  -- Words cut from a sentence end without its marks: "List the files here," is "List the files here".
  local last = (table.remove(words) or ""):gsub("[,:;%-]+$", "")
  if last ~= "" then words[#words + 1] = last end
  if #words == 0 then return nil end
  local name = table.concat(words, " ")
  if #name > BYTES then
    name = name:sub(1, BYTES)
    -- Cut at a character's edge.
    while #name > 0 do
      local byte = name:byte(#name) or 0
      if byte < 128 then break end
      name = name:sub(1, #name - 1)
    end
  end
  return name
end

return Name
