--- A live session's log as the server holds it: the cells of the page's #log, top first, and the latest of each part
--- of the page around it (#session, #meta, #ask, #actions, #resume, #status, the composer's figures), each by its id.
---
--- The view's events are HTML that htmx swaps into the page: a part with no `hx-swap-oob` goes at the end of #log, and
--- one with it swaps the element it names (its own id, or `outerHTML:#id`, `beforeend:#id`, `delete:#id`; `innerHTML`
--- on #log starts it over). [`Log.apply`] does the same to the cells, so a page that loads afresh is drawn the log as
--- it is now (its cells, and [`Log.around`]), not sent each event again. The HTML is the view's own: well formed, its
--- text escaped.

local record Log
  --- The cells of #log, top first: each a top-level element (or text) as it is now, no `hx-swap-oob` left in it.
  mut cells: mut {string}
  --- Their bytes.
  mut total: integer
  --- The parts of the page around the log, by id, as the view last sent each (with its `hx-swap-oob`), in the order
  --- each was first sent.
  chrome: mut {string: string}
  order: mut {string}
  --- The swaps into what no cell holds (the saved history drawn above the cells): sent after them, as they came.
  loose: mut {string}
  --- How many events it took.
  mut applied: integer
end

--- The elements that have no end tag.
local VOID <const>: {string: boolean} = { area = true, base = true, br = true, col = true, embed = true, hr = true,
  img = true, input = true, link = true, meta = true, source = true, track = true, wbr = true }

--- An empty log.
function Log.new(): Log
  return { cells = {}, total = 0, chrome = {}, order = {}, loose = {}, applied = 0 }
end

--- The tag at `i` (a `<`) in `s`: its name in lower case, whether it ends an element, whether it ends itself, and where
--- it ends (its `>`). A comment's name is "!--".
local function tag_at(s: string, i: integer): string, boolean, boolean, integer
  if s:sub(i, i + 3) == "<!--" then
    local e = s:find("-->", i + 4, true)
    return "!--", false, true, if e ~= nil then e + 2 else #s end
  end
  local closing = s:sub(i + 1, i + 1) == "/"
  local name = s:match("^</?([%w%-]+)", i) or ""
  -- To the `>` outside quotes.
  local j = i + 1
  local quote: string? = nil
  while j <= #s do
    local c = s:sub(j, j)
    if quote ~= nil then
      if c == quote then quote = nil end
    elseif c == '"' or c == "'" then
      quote = c
    elseif c == ">" then
      break
    end
    j = j + 1
  end
  local selfish = s:sub(j - 1, j - 1) == "/" or VOID[name:lower()] == true or name:sub(1, 1) == "!"
  return name:lower(), closing, selfish, j
end

--- Where the next tag starts in `s` from `i`: a `<` before a letter, a `/` and a letter, or a `!`, as a browser reads
--- one ("<1s" is text). Nil for none.
local function next_tag(s: string, i: integer): integer?
  local j = i
  while true do
    local at = s:find("<", j, true)
    if at == nil then return nil end
    if s:find("^</?%a", at) ~= nil or s:sub(at + 1, at + 1) == "!" then return at end
    j = at + 1
  end
end

--- Where the element that starts at `i` (a `<`) ends: the last byte of its end tag.
local function element_end(s: string, i: integer): integer
  local name, closing, selfish, e = tag_at(s, i)
  if closing or selfish then return e end
  if name == "script" or name == "style" then
    local at = s:find("</" .. name, e + 1, true)
    if at == nil then return #s end
    local _, _, _, ce = tag_at(s, at)
    return ce
  end
  local depth = 1
  local j = e + 1
  while j <= #s do
    local at = next_tag(s, j)
    if at == nil then return #s end
    local _, c, sc, te = tag_at(s, at)
    if c then
      depth = depth - 1
      if depth == 0 then return te end
    elseif not sc then
      depth = depth + 1
    end
    j = te + 1
  end
  return #s
end

--- The top-level parts of the fragment `s`: its elements, and the text between them where there is any.
function Log.parts(s: string): mut {string}
  local out: mut {string} = {}
  local i = 1
  while i <= #s do
    local at = next_tag(s, i)
    if at == nil then
      out[#out + 1] = s:sub(i)
      break
    end
    if at > i then
      local text = s:sub(i, at - 1)
      if text:match("%S") ~= nil then out[#out + 1] = text end
    end
    local e = element_end(s, at)
    out[#out + 1] = s:sub(at, e)
    i = e + 1
  end
  return out
end

--- The start tag of the element `el` (from its `<` to its `>`).
local function start_tag(el: string): string
  local _, _, _, e = tag_at(el, 1)
  return el:sub(1, e)
end

--- The value of attribute `name` in the start tag of `el`, or nil.
local function attr(el: string, name: string): string?
  if el:sub(1, 1) ~= "<" then return nil end
  local tag = start_tag(el)
  return tag:match("%s" .. name:gsub("%-", "%%-") .. '="([^"]*)"')
end

--- `el` without its `hx-swap-oob`.
local function plain(el: string): string
  if el:sub(1, 1) ~= "<" then return el end
  local tag = start_tag(el)
  local bare = tag:gsub('%shx%-swap%-oob="[^"]*"', "", 1)
  return bare .. el:sub(#tag + 1)
end

--- What lies between the start and the end tag of the element `el`.
local function inner(el: string): string
  local tag = start_tag(el)
  local close = el:match("()</[%w%-]+%s*>$")
  if close == nil or close <= #tag then return "" end
  return el:sub(#tag + 1, close - 1)
end

--- Where the element with id `id` starts in `s`, or nil.
local function find_id(s: string, id: string): integer?
  local needle = 'id="' .. id .. '"'
  local from = 1
  while true do
    local at = s:find(needle, from, true)
    if at == nil then return nil end
    -- The tag it is in starts at the nearest tag start before it.
    local lt: integer? = nil
    local k = at - 1
    while k >= 1 do
      if s:byte(k) == 60 and (s:find("^</?%a", k) ~= nil or s:sub(k + 1, k + 1) == "!") then
        lt = k
        break
      end
      k = k - 1
    end
    local before = s:sub(at - 1, at - 1)
    local gt = 0
    if lt ~= nil then
      local _, _, _, e = tag_at(s, lt)
      gt = e
    end
    if lt ~= nil and gt > at and (before == " " or before == "\t" or before == "\n") then
      return lt
    end
    from = at + #needle
  end
end

local function count(log: Log)
  local n = 0
  for _, c in ipairs(log.cells) do
    n = n + #c
  end
  for _, part in ipairs(log.loose) do
    n = n + #part
  end
  log.total = n
end

--- Applies `f` to the element with id `id`, in whichever cell holds it, the newest first: `f` takes the element and
--- gives what goes in its place. False where no cell holds it.
local function edit(log: Log, id: string, f: function(el: string): string): boolean
  local cells = log.cells
  for k = #cells, 1, -1 do
    local cell = cells[k]!
    local a = find_id(cell, id)
    if a ~= nil then
      local b = element_end(cell, a)
      local now = cell:sub(1, a - 1) .. f(cell:sub(a, b)) .. cell:sub(b + 1)
      table.remove(cells, k)
      if now ~= "" then table.insert(cells, k, now) end
      return true
    end
  end
  return false
end

local function keep_chrome(log: Log, id: string, el: string)
  local chrome = log.chrome
  if chrome[id] == nil then
    local order = log.order
    order[#order + 1] = id
  end
  chrome[id] = el
end

--- Takes one log event's HTML, as htmx swaps it into the page.
function Log.apply(log: Log, html: string)
  local cells = log.cells
  for _, part in ipairs(Log.parts(html)) do
    local oob = attr(part, "hx-swap-oob")
    local id = attr(part, "id")
    if oob == nil then
      cells[#cells + 1] = part
    else
      local how, target = oob:match("^(%a+):#([%w%-_]+)$")
      if how == nil then how, target = oob, id end
      if how == "true" then how = "outerHTML" end
      if target == "log" and how == "innerHTML" then
        log.cells, log.total = Log.parts(inner(part)), 0
        cells = log.cells
      elseif target == "log" and how == "afterbegin" then
        local top = Log.parts(inner(part))
        for k = #top, 1, -1 do
          table.insert(cells, 1, top[k]!)
        end
      elseif target ~= nil and how == "delete" then
        if not edit(log, target, function(_el: string): string return "" end) then
          log.loose[#log.loose + 1] = part
        end
      elseif target ~= nil and how == "beforeend" then
        local add = inner(part)
        if not edit(log, target, function(el: string): string
          local close = el:match("()</[%w%-]+%s*>$") or (#el + 1)
          return el:sub(1, close - 1) .. add .. el:sub(close)
        end) then
          log.loose[#log.loose + 1] = part
        end
      elseif target ~= nil and how == "outerHTML" then
        local now = plain(part)
        if not edit(log, target, function(_el: string): string return now end) then
          keep_chrome(log, target, part)
        end
      elseif target ~= nil then
        -- innerHTML and the rest, of a part of the page around the log (#live): its latest.
        keep_chrome(log, target, part)
      end
    end
  end
  log.applied = log.applied + 1
  count(log)
end

--- The parts of the page around the log as they are now, and the swaps into what no cell holds, to send out of band
--- after the cells.
function Log.around(log: Log): string
  local out: mut {string} = {}
  for _, id in ipairs(log.order) do
    out[#out + 1] = log.chrome[id] or ""
  end
  for _, part in ipairs(log.loose) do
    out[#out + 1] = part
  end
  return table.concat(out)
end

return Log
