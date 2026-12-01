--- A session's log as a page is drawn it, a part at a time: only its end at first, and above it `#older`, which fetches
--- the parts before it a page at a time (/ui/older). The bodies of its shut code and output boxes are left out where
--- they are drawn ([`cmd.cosmic.agent.web.view.log`] `draw`), each fetched as the reader opens its box (/ui/fold). So a
--- session of any length opens with about [`Paging.TAIL`] bytes.
---
--- A log's parts are its cells drawn, top first: a live session's ([`cmd.cosmic.agent.web.lanes`] `history`) or a kept
--- one's ([`cmd.cosmic.agent.web.view.log`] `history_cells`). A page names a part by its place.

local record Paging
  --- The most of a log's end a page is drawn first.
  TAIL: integer
  --- The most of a log's earlier parts one fetch of /ui/older gives: about a screenful or two on a phone.
  PAGE: integer
end

Paging.TAIL = 32 * 1024
Paging.PAGE = 32 * 1024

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
