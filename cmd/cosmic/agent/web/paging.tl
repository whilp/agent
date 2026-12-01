--- A session's log as a page is drawn it, a part at a time: only its end at first, and above it `#older`, which fetches
--- the parts before it a page at a time (/ui/older); and the bodies of its shut code and output boxes left out, each
--- fetched as the reader opens its box (/ui/fold). So a session of any length opens with about [`Paging.TAIL`] bytes.
---
--- A log's parts are its top-level elements, top first, as [`cmd.cosmic.agent.web.lanes`] `history` gives them (a live
--- session's) or [`cmd.cosmic.agent.web.view.log`] `history_parts` (a kept one's). A page names a part by its place.

local record Paging
  --- The most of a log's end a page is drawn first.
  TAIL: integer
  --- The most of a log's earlier parts one fetch of /ui/older gives: about a screenful or two on a phone.
  PAGE: integer
  --- The least of a shut box's body that is left out: smaller ones stay.
  LAZY_MIN: integer
end

Paging.TAIL = 32 * 1024
Paging.PAGE = 32 * 1024
Paging.LAZY_MIN = 512

--- Where the last of `parts` that fits `limit` bytes starts (at least the last part); 1 for none.
function Paging.tail_start(parts: {string}, limit: integer): integer
  if #parts == 0 then return 1 end
  local first, size = #parts, #parts[#parts]!
  while first > 1 and size + #parts[first - 1]! <= limit do
    first = first - 1
    size = size + #parts[first]!
  end
  return first
end

--- `html` with the bodies of its shut code and output boxes left out, each fetched from /ui/fold (with `extra`, more of
--- its query, "&amp;kept=12" for a kept session's) as the reader opens it. About four fifths of a long session's bytes
--- are what its calls ran and printed, which the reader sees only in those boxes. A box the reader opened (` open`)
--- keeps its body.
function Paging.lazy(html: string, extra: string): string
  local out: mut {string} = {}
  local i = 1
  while true do
    local at, stop, kind, key = html:find('<details class="(%a+)" data%-key="(t%-[%w_%-]+:%a+)">', i)
    if at == nil or stop == nil then break end
    local summary_end = html:find("</summary>", stop, true)
    local close = html:find("</details>", stop, true)
    out[#out + 1] = html:sub(i, at - 1)
    if key ~= nil and (kind == "code" or kind == "output") and summary_end ~= nil and close ~= nil and summary_end < close and
        close - summary_end - 10 >= Paging.LAZY_MIN then
      out[#out + 1] = '<details class="' .. kind .. '" data-key="' .. key .. '" hx-get="/ui/fold?key=' .. key .. extra ..
        '" hx-trigger="toggle once" hx-swap="beforeend">' .. html:sub(stop + 1, summary_end + 9) .. "</details>"
    else
      out[#out + 1] = if close ~= nil then html:sub(at, close + 9) else html:sub(at, stop) end
    end
    i = if close ~= nil then close + 10 else stop + 1 end
  end
  out[#out + 1] = html:sub(i)
  return table.concat(out)
end

--- Each of `parts` [`Paging.lazy`].
function Paging.slim(parts: {string}, extra: string): {string}
  local out: mut {string} = {}
  for k, part in ipairs(parts) do
    out[k] = Paging.lazy(part, extra)
  end
  return out
end

--- The body of the box `key` in `parts` (as they are, not slim), or nil.
function Paging.fold_body(parts: {string}, key: string): string?
  local needle = ' data-key="' .. key .. '"'
  for k = #parts, 1, -1 do
    local part = parts[k]!
    local at = part:find(needle, 1, true)
    if at ~= nil then
      local summary_end = part:find("</summary>", at, true)
      local close = part:find("</details>", at, true)
      if summary_end ~= nil and close ~= nil and summary_end < close then
        return part:sub(summary_end + 10, close - 1)
      end
    end
  end
  return nil
end

--- What names a live session's log for /ui/older: its session and its cut ("painted=4.0"). A log drawn afresh (a
--- context cleared, a log past its limits) has another cut, so a page drawn before is told so.
function Paging.live(session: integer, cut: integer): string
  return "painted=" .. tostring(session) .. "." .. tostring(cut)
end

--- What names a kept session's log for /ui/older ("kept=12").
function Paging.kept(id: integer): string
  return "kept=" .. tostring(id)
end

--- `#older`: what fetches the parts before part `before` of the log `named` ([`Paging.live`], [`Paging.kept`]; "" where
--- not known). The first fetches at once (`load`: the page has some of what came before before the reader scrolls);
--- each after that when it nears the view (`near`, which app.js sends). It names its log and its place
--- (`data-log`, `data-before`) where they are known, also with nothing before, so the page can let go of its top
--- parts and fetch them again. Out of band where `oob`.
function Paging.older(named: string, before: integer, first: boolean, oob: boolean): string
  local swap = if oob then ' hx-swap-oob="true"' else "" end
  local data = if named ~= "" then ' data-log="' .. named .. '" data-before="' .. tostring(math.max(before, 0)) .. '"' else "" end
  if before <= 0 or named == "" then return '<div id="older"' .. swap .. data .. "></div>" end
  return '<div id="older"' .. swap .. data .. ' hx-get="/ui/older?' .. named .. "&amp;before=" .. tostring(before) ..
    '" hx-trigger="' .. (if first then "load" else "near" end) .. '" hx-swap="none"></div>'
end

--- The parts of `parts` (slim) before part `before` that fit [`Paging.PAGE`] (at least one), each passed through `link`,
--- to go above what the page has (`into` "log": the top of #log; "past": right after `#older`, in a kept session's
--- view), then the `#older` that fetches those before them.
function Paging.page(parts: {string}, before: integer, named: string, into: string, link: function(string): string, max: integer): string
  local last = math.min(before, #parts)
  if last <= 0 then return Paging.older(named, 0, false, true) end
  local first = last
  local size = #parts[last]!
  while first > 1 and size + #parts[first - 1]! <= Paging.PAGE do
    first = first - 1
    size = size + #parts[first]!
  end
  local data = link(table.concat(parts, "", first, last))
  if #data > max then
    data = '<div class="note">(a part of ' .. tostring(#data // 1024) .. " KiB was too long to show)</div>"
  end
  local open = if into == "past" then '<div hx-swap-oob="afterend:#older">' else '<div id="log" hx-swap-oob="afterbegin">' end
  return open .. data .. "</div>" .. Paging.older(named, first - 1, false, true)
end

return Paging
