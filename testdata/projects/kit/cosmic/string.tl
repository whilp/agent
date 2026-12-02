--- Small text operations a program otherwise writes by hand: splitting
--- on a separator, iterating over lines, trimming, testing a prefix, a
--- suffix or a part, reading a byte that must be there, cutting UTF-8
--- text to a length in bytes, making any bytes UTF-8, and counting a noun. Every separator, prefix and suffix is plain
--- text, never a Lua pattern, so a `.` or `%` in one means itself.
---
---     for line in String.lines("a\n\nb") do print(line) end -- a, "", b

local record String
end

--- Every piece of `text` between occurrences of `separator`, in order,
--- empty pieces included: n separators make n + 1 pieces, so
--- `split("a,", ",")` is `{ "a", "" }` and `split("", ",")` is `{ "" }`.
--- An empty separator raises.
--- @param text string The text to split
--- @param separator string The plain text between pieces
--- @return {string} The pieces
function String.split(text: string, separator: string): {string}
  if separator == "" then
    error("string: split's separator is empty", 2)
  end
  local pieces: mut {string} = {}
  local from = 1
  while true do
    local at, stop = text:find(separator, from, true)
    if at == nil or stop == nil then break end
    pieces[#pieces + 1] = text:sub(from, at - 1)
    from = stop + 1
  end
  pieces[#pieces + 1] = text:sub(from)
  return pieces
end

--- An iterator over the lines of `text`: exactly the pieces
--- `split(text, "\n")` returns, so text ending in "\n" has an empty last
--- line, as "a\n" gives "a" and then "", and "" has one empty line. A "\r"
--- before the "\n" stays on its line.
--- @param text string The text to read
--- @return function(): string? The next line, or nil after the last
      error(("string: byte_at(%d) reads an empty text"):format(index), 2)
    error(("string: byte_at(%d) is outside the text of %s (1 to %d)"):format(
  if most < 0 then error(("string: cut(%d) keeps a negative count of bytes"):format(most), 2) end
