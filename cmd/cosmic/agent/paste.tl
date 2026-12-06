--- A prompt a frontend pastes into a chat's terminal: the lines of a bracketed paste joined into one prompt
--- ([`Paste.joined`]), without the terminal controls a paste may carry ([`Paste.plain`]), and its echo rewritten
--- ([`Paste.reecho`]). Any frontend that types into a terminal pastes so (herdr's `hc send` does).
---
---     local held = {}
---     assert(Paste.joined(held, "\27[200~a") == nil and Paste.joined(held, "b\27[201~") == "a\nb")

local record Paste
end

--- What rewrites the echo of a pasted prompt: the terminal echoed its `lines` lines with the paste's marks
--- (`^[[200~`), so this moves up over them, clears to the end of the screen and writes `prompt` after `mark`. A line
--- wider than the terminal took two rows, which this does not count.
---
---     assert(Paste.reecho(2, "> ", "a\nb") == "\27[2A\r\27[J> a\nb\n")
function Paste.reecho(lines: integer, mark: string, prompt: string): string
  return "\27[" .. tostring(lines) .. "A\r\27[J" .. mark .. prompt .. "\n"
end

--- The prompt of `line`, a line read from the terminal, where it ends one: a line as it is, or the lines of a
--- bracketed paste (`ESC[200~` ... `ESC[201~`, as `hc send` and the cosmic mod paste a prompt) joined by newlines.
--- `held` keeps the lines of a paste not yet ended, between calls; nil until it ends.
---
---     local held = {}
---     assert(Paste.joined(held, "\27[200~one") == nil and Paste.joined(held, "two\27[201~") == "one\ntwo")
function Paste.joined(held: mut {string}, line: string): string?
  local rest = line
  if #held == 0 then
    -- Keys before the paste (a stray Esc) are no part of the prompt.
    local lead, body = line:match("^(.-)\27%[200~(.*)$")
    -- A line that is no paste stays as typed: a key's sequence (Esc O A) is the reader's to take.
    if body == nil or lead == nil or lead:find("[^%c]") ~= nil then return line end
    rest = body
  end
  local before = rest:match("^(.-)\27%[201~")
  if before == nil then
    held[#held + 1] = rest
    return nil
  end
  held[#held + 1] = before
  local text = table.concat(held, "\n")
  for i = #held, 1, -1 do
    table.remove(held, i)
  end
  return Paste.plain(text)
end

--- `text` with no terminal controls: escape sequences and control characters go, tabs and line ends stay.
---
---     assert(Paste.plain("\27\27hi\27[201~\tthere\7") == "hi\tthere")
function Paste.plain(text: string): string
  local out = text:gsub("\27%[[%d;?]*[%a~]", ""):gsub("[%z\1-\8\11-\31\127]", "")
  return out
end

return Paste
