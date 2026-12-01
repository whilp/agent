--- The lists of the page of `cosmic agent serve`, as HTML: the palette and its search, the themes, the sessions and
--- a session's info, the projects, a function's list, the GitHub sign-in and the connections. The types and the
--- parts they share are the view module's.
--- @public

local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Time = require("cosmic.time")
local String = require("cosmic.string")
local human = require("cmd.cosmic.agent.web.human")
local View = require("cmd.cosmic.agent.web.view")

local esc = View.escape
local model_name = View.model_name
local started_at = View.started_at

local record ListView
  --- The page's themes; the first is the main one.
  THEMES: {View.Theme}
  --- A palette row's detail columns, as small spans that line up from row to row.
  cols: function(cols?: {string}): string
  --- What /connect prints: one line a service, and, where given, what to do next.
  connections: function(rows: {View.Connection}, said?: string): string
  --- `/projects`'s list: each project, a link to its meta session (`/p/<id>`).
  fn_projects: function(projects: {View.Project}): string
  fn_sessions: function(rows: {View.Row}, now?: integer, zone?: Time.Zone): string
  github: function(st: View.GithubState, said?: string): string
  --- One session's detail view, with what may be done with it.
  info: function(row: View.Row): string
  --- The palette's rows that fit `query`, best first, under their groups' titles (at most 40).
  palette: function(items: {View.Item}, query: string): string
  --- The group a query's first word names, and the rest of the query.
  scope: function(items: {View.Item}, query: string): View.Scope
  --- A project's view: a bar naming `project`, over its sessions grouped.
  sessions: function(rows: {View.Row}, project: string, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): string
  --- The sessions grouped: the meta session on top, then Working, Idle and Archived (shut).
  --- `folds`: which groups the reader left open (true) or shut (false), by lower-case name, from the page's
  --- agent_folds cookie ([`ListView.folds`]); a group not named is open, but Archived, which is shut.
  grouped: function(rows: {View.Row}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): string
  --- The groups' folds an agent_folds cookie holds ("working:1.archived:0").
  folds: function(cookie?: string): {string: boolean}
  --- A group's head, the summary of its details: its name, its count, and a post to /ui/fold of what a tap makes it
  --- (`open` is what it is now); "" for a group the list has not.
  fold_head: function(name: string, count: integer, open: boolean): string
  --- `folds` as the agent_folds cookie holds them.
  folds_cookie: function(folds: {string: boolean}): string
  --- `given` where it names a theme, else the main theme's name.
  theme: function(given?: string): string
  --- The palette's Theme rows, `current` marked.
  theme_items: function(current: string): {View.Item}
end

--- Where one word of a search is in `hay` (lower case): as a whole, or else its letters in order
--- within a short span, the tightest such (a fuzzy match). The positions of its letters, and how well
--- it fits: 4 at the start of a word, 3 inside one, between 1 and 2 for letters apart; 0 where it is not.
local record Spot
  at: {integer}
  fit: number
end

local function spot(hay: string, word: string): Spot
  local at = hay:find(word, 1, true)
  if at ~= nil then
    local all: mut {integer} = {}
    for i = at, at + #word - 1 do
      all[#all + 1] = i
    end
    return { at = all, fit = if at == 1 or hay:sub(at - 1, at - 1):match("[%w]") == nil then 4 else 3 end }
  end
  local none: Spot = { at = {}, fit = 0 }
  if #word < 2 then return none end
  local best = none
  local from = hay:find(word:sub(1, 1), 1, true)
  while from ~= nil do
    local found: mut {integer} = { from }
    local pos = from
    for i = 2, #word do
      local next_at = hay:find(word:sub(i, i), pos + 1, true)
      if next_at == nil then return best end
      found[#found + 1] = next_at
      pos = next_at
    end
    local span = pos - from + 1
    if span <= #word * 3 and 1 + #word / span > best.fit then
      best = { at = found, fit = 1 + #word / span }
    end
    from = hay:find(word:sub(1, 1), from + 1, true)
  end
  return best
end

--- How well `query` fits a row: the sum of its words' fits, 0 where any word does not fit, 1 for no words.
--- A word found in the label counts in full; one found only in the group or the row's other words, half.
local function score(label: string, other: string, query: string): number
  local shown, rest = label:lower(), other:lower()
  local total = 0.0
  local any = false
  for word in query:lower():gmatch("%S+") do
    any = true
    local f = spot(shown, word).fit
    if f == 0 then f = spot(rest, word).fit / 2 end
    if f == 0 then return 0 end
    total = total + f
  end
  return if any then total else 1 end
end

--- `label` escaped, with the letters the search found in it bold.
local function marked(label: string, query: string): string
  local low = label:lower()
  local hit: mut {integer: boolean} = {}
  for word in query:lower():gmatch("%S+") do
    for _, i in ipairs(spot(low, word).at) do
      hit[i] = true
    end
  end
  local out: mut {string} = {}
  local i = 1
  while i <= #label do
    local j = i
    local on = hit[i] == true
    while j + 1 <= #label and (hit[j + 1] == true) == on do j = j + 1 end
    local piece = esc(label:sub(i, j))
    out[#out + 1] = if on then "<b>" .. piece .. "</b>" else piece end
    i = j + 1
  end
  return table.concat(out)
end

local PALETTE_MAX <const> = 40

--- The page's themes (app.css has a block of colors for each); the first is the main one.
ListView.THEMES = {
  { name = "github-dark-colorblind", label = "GitHub Dark Colorblind" },
  { name = "github-light-colorblind", label = "GitHub Light Colorblind" },
  { name = "system", label = "Same as the system" },
}

--- `given` where it names a theme, else the main theme's name: safe in an attribute either way.
function ListView.theme(given?: string): string
  for _, t in ipairs(ListView.THEMES) do
    if t.name == given then return t.name end
  end
  return ListView.THEMES[1]!.name
end

--- The palette's Theme rows, the current one marked.
function ListView.theme_items(current: string): {View.Item}
  local items: mut {View.Item} = {}
  for _, t in ipairs(ListView.THEMES) do
    items[#items + 1] = { group = "Theme", label = "Theme: " .. t.label, hint = if t.name == current then "current" else nil end,
      words = "color colour dark light appearance", method = "post", cmd = "theme", arg = t.name }
  end
  return items
end

--- The group a query's first word names, and the rest of the query: "session flaky" or "ses: flaky"
--- searches only sessions; no scope is "". The word is a group's name, its plural, or the start of one name only
--- (two letters or more); it scopes once a space follows it, so a word still being typed searches all.
function ListView.scope(items: {View.Item}, query: string): View.Scope
  local word, rest = query:match("^%s*(%a+):?%s+(.*)$")
  if word == nil or rest == nil then return { group = "", words = query } end
  local w = word:lower()
  local names: mut {string} = {}
  local seen: mut {string: boolean} = {}
  for _, item in ipairs(items) do
    if seen[item.group] == nil then
      seen[item.group] = true
      names[#names + 1] = item.group
    end
  end
  local found = ""
  for _, g in ipairs(names) do
    local low = g:lower()
    if low == w or low .. "s" == w then return { group = g, words = rest } end
    if #w >= 2 and low:sub(1, #w) == w then
      if found ~= "" then return { group = "", words = query } end
      found = g
    end
  end
  if found == "" then return { group = "", words = query } end
  return { group = found, words = rest }
end

--- The detail columns of a palette row, as small spans that line up from row to row.
function ListView.cols(cols?: {string}): string
  if cols == nil then return "" end
  local out: mut {string} = {}
  for _, c in ipairs(cols) do
    out[#out + 1] = '<span class="col">' .. esc(c) .. "</span>"
  end
  return '<span class="cols">' .. table.concat(out) .. "</span>"
end

--- The palette's rows that fit `query`, best first, grouped, the letters found in bold.
function ListView.palette(items: {View.Item}, query: string): string
  local out: mut {string} = {}
  local group = ""
  local shown = 0
  local split = ListView.scope(items, query)
  local scope, wanted = split.group, split.words
  if scope ~= "" then
    out[#out + 1] = '<div class="scope" data-scope="' .. Html.raw_attr(Html.escape_attr(scope)) .. '">' .. esc(scope) ..
      " <small>backspace for all</small></div>"
  end
  -- The rows that fit, best first: each group goes where its best row is, its rows by how well they
  -- fit, and ties keep the order they were given in. The "New" group (a row that makes something
  -- from the search itself) fits any search, so it stays last.
  local record Hit
    item: View.Item
    score: number
    index: integer
  end
  local hits: mut {Hit} = {}
  local best: mut {string: number} = {}
  local first: mut {string: integer} = {}
  for i, item in ipairs(items) do
    if scope == "" or item.group == scope then
      local sc = score(item.label, item.group .. " " .. (item.words or ""), wanted)
      if sc > 0 then
        hits[#hits + 1] = { item = item, score = sc, index = i }
        if (best[item.group] or 0) < sc then best[item.group] = sc end
        if first[item.group] == nil then first[item.group] = i end
      end
    end
  end
  local function rank(h: Hit): number
    if h.item.group == "New" then return -1 end
    return best[h.item.group] or 0
  end
  table.sort(hits, function(a: Hit, b: Hit): boolean
    if a.item.group ~= b.item.group then
      local ra, rb = rank(a), rank(b)
      if ra ~= rb then return ra > rb end
      return (first[a.item.group] or 0) < (first[b.item.group] or 0)
    end
    if a.score ~= b.score then return a.score > b.score end
    return a.index < b.index
  end)
  for _, hit in ipairs(hits) do
    local item = hit.item
    if shown >= PALETTE_MAX then break end
    do
      shown = shown + 1
      if item.group ~= group then
        group = item.group
        out[#out + 1] = '<div class="group" role="presentation">' .. esc(group) .. "</div>"
      end
      local attrs: mut {string} = { 'type="button" class="item' .. (if item.fn == true then " fn" else "" end) .. '" role="option"' }
      if item.disabled == true then attrs[#attrs + 1] = "disabled" end
      local complete = item.complete
      if complete ~= nil then
        attrs[#attrs + 1] = 'data-complete="' .. Html.raw_attr(Html.escape_attr(complete)) .. '"'
      end
      if item.fill ~= nil then
        attrs[#attrs + 1] = 'data-fill="' .. Html.raw_attr(Html.escape_attr(item.fill)) .. '"'
      elseif item.method == "get" then
        attrs[#attrs + 1] = 'hx-get="' .. Html.raw_attr(Html.escape_attr(item.url or "")) .. '" hx-target="' ..
          Html.raw_attr(Html.escape_attr(item.target or "")) .. '" hx-swap="' .. Html.raw_attr(Html.escape_attr(item.swap or "innerHTML")) .. '"'
        if item.push ~= nil then
          attrs[#attrs + 1] = 'hx-push-url="' .. Html.raw_attr(Html.escape_attr(item.push)) .. '"'
        end
      else
        local vals = Json.encode({ cmd = item.cmd or "", arg = item.arg or "" }) or "{}"
        attrs[#attrs + 1] = 'hx-post="/ui/do" hx-swap="none" hx-vals="' .. Html.raw_attr(Html.escape_attr(vals)) .. '"'
      end
      out[#out + 1] = "<button " .. table.concat(attrs, " ") .. ">" .. "<span class=\"label\">" .. marked(item.label, wanted) .. "</span>" ..
        (if item.hint ~= nil and item.hint ~= "" then " <small>" .. esc(item.hint) .. "</small>" else "" end) ..
        ListView.cols(item.cols) .. "</button>"
    end
  end
  if shown == 0 then out[#out + 1] = '<div class="empty">nothing matches</div>' end
  return table.concat(out)
end

--- The button back from a kept session's view to the live one.
local BACK = '<button type="button" class="flat" hx-get="/ui/past/0" hx-target="#past" hx-swap="innerHTML" hx-push-url="/">Back to live</button>'

--- What a row of the session list says under its title: its state, how long ago it last moved, its context, cost
--- and model.
local function list_meta(r: View.Row, now: integer, zone?: Time.Zone): string
  local bits: mut {string} = {}
  if r.meta == true then bits[#bits + 1] = "meta" end
  if r.kind == "live" then
    bits[#bits + 1] = r.state
  elseif r.kind == "asleep" then
    bits[#bits + 1] = "asleep"
  elseif r.kind == "" and r.meta ~= true then
    bits[#bits + 1] = "saved"
  end
  if r.unread == true then bits[#bits + 1] = "new" end
  local last = r.last
  if last ~= nil and last > 0 and now > 0 then
    bits[#bits + 1] = View.ago_at(last, now, zone)
  elseif r.started ~= "" then
    bits[#bits + 1] = View.ago(r.started, now, zone)
  end
  if r.context > 0 then bits[#bits + 1] = human.number(r.context) .. " ctx" end
  if r.cost > 0 then bits[#bits + 1] = string.format("$%.2f", r.cost) end
  if r.model ~= "" then bits[#bits + 1] = model_name(r.model) end
  return table.concat(bits, " · ")
end

--- The group of the session list a row goes under.
local function group_of(r: View.Row): string
  if r.meta == true then return "Meta" end
  if r.kind == "archived" then return "Archived" end
  if r.kind == "live" and (r.state == "working" or r.state == "starting") then return "Working" end
  return "Idle"
end

--- When a row last moved, for the order within a group: its last message, else its start.
local function moved(r: View.Row): integer
  return r.last or started_at(r.started) or 0
end

--- The sessions grouped as a thumb reads them: the project's meta session on top, then Working, Idle and Archived
--- (shut), each newest first; each row its ref and title (wrapped, not cut) over a line of facts, a link to it.
function ListView.folds(cookie?: string): {string: boolean}
  local out: mut {string: boolean} = {}
  for name, open in (cookie or ""):sub(1, 200):gmatch("(%a+):([01])") do
    out[name:lower()] = open == "1"
  end
  return out
end

--- The groups the list draws, in order.
local GROUPS <const> = { "Meta", "Working", "Idle", "Archived" }

function ListView.fold_head(name: string, count: integer, open: boolean): string
  local known = false
  for _, g in ipairs(GROUPS) do
    if g == name then known = true end
  end
  if not known then return "" end
  -- A tap folds or opens it there and then (the browser's own details), and tells the server, which keeps it in the
  -- agent_folds cookie and answers with this head again, saying what the next tap will be.
  local vals = Json.encode({ group = name, count = tostring(count), open = if open then "0" else "1" end }) or "{}"
  return '<summary class="sgroup" hx-post="/ui/fold" hx-vals="' .. Html.raw_attr(Html.escape_attr(vals)) ..
    '" hx-target="this" hx-swap="outerHTML"><span class="gname">' .. name .. "</span>" ..
    (if name ~= "Meta" then ' <span class="gcount">' .. tostring(count) .. "</span>" else "" end) .. "</summary>"
end

function ListView.folds_cookie(folds: {string: boolean}): string
  local out: mut {string} = {}
  for _, g in ipairs(GROUPS) do
    local open = folds[g:lower()]
    if open ~= nil then out[#out + 1] = g:lower() .. ":" .. (if open then "1" else "0" end) end
  end
  -- A cookie's value holds no comma: "." between groups.
  return table.concat(out, ".")
end

function ListView.grouped(rows: {View.Row}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): string
  local at = now or 0
  local groups: mut {string: mut {View.Row}} = { Meta = {}, Working = {}, Idle = {}, Archived = {} }
  for _, r in ipairs(rows) do
    local g = groups[group_of(r)]!
    g[#g + 1] = r
  end
  local out: mut {string} = { '<div class="flist slist">' }
  for _, name in ipairs(GROUPS) do
    local list = groups[name]!
    table.sort(list, function(x: View.Row, y: View.Row): boolean
      local a, b = moved(x), moved(y)
      if a ~= b then return a > b end
      return x.id > y.id
    end)
    if #list > 0 then
      local key = name:lower()
      local left = if folds ~= nil then folds[key] else nil end
      local open = if left ~= nil then left else name ~= "Archived" end
      table.insert(out, '<details class="sfold" data-group="' .. key .. '"' .. (if open then " open" else "" end) .. ">" ..
          ListView.fold_head(name, #list, open))
      for _, r in ipairs(list) do
        local url = r.url or "/s/" .. tostring(r.id)
        table.insert(out, '<a class="srow ' .. r.kind .. (if r.kind == "live" then " " .. r.state else "" end) ..
            (if r.meta == true then " meta" else "" end) .. (if r.here then " here" else "" end) .. '" href="' .. url ..
            -- htmx goes in place: the session's page's #view swaps in (its own event stream), and the address follows.
            '" hx-get="' .. url .. '" hx-target="#view" hx-select="#view" hx-swap="outerHTML" hx-push-url="true"' ..
            ' data-id="' .. tostring(r.id) .. '"><span class="stitle"><b>' .. esc(View.ref_of(r)) .. "</b> " ..
            esc(if r.title ~= "" then r.title else "(no prompt)" end) .. '</span><span class="smeta">' .. esc(list_meta(r, at, zone)) .. "</span></a>")
      end
      table.insert(out, "</details>")
    end
  end
  if #rows == 0 then table.insert(out, '<div class="dim">no sessions yet</div>') end
  table.insert(out, "</div>")
  return table.concat(out)
end

--- A project's own view, what its page opens on: a bar naming it, and its sessions grouped ([`ListView.grouped`]).
function ListView.sessions(rows: {View.Row}, project: string, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): string
  local live = 0
  for _, r in ipairs(rows) do
    if r.kind ~= "archived" then live = live + 1 end
  end
  return '<div class="note" id="pastbar" data-list="1"><span class="where">' .. esc(project) .. '</span> <span class="dim">' ..
    esc(String.counted(live, "session")) .. "</span></div>" ..
    -- It asks for itself again every few seconds, so a session that starts or stops working moves group.
    '<div class="plist" hx-get="/ui/sessions" hx-trigger="every 5s" hx-select=".plist" hx-swap="outerHTML" hx-disinherit="*">' ..
    ListView.grouped(rows, now, zone, folds) .. "</div>"
end

--- One session's detail: everything about it, whole, and what can be done with it.
function ListView.info(r: View.Row): string
  local out: mut {string} = {}
  table.insert(out, '<div class="note" id="pastbar"><span class="where">' .. View.sid(r) .. '</span> <button type="button" class="flat" hx-get="/ui/sessions" hx-target="#past" hx-swap="innerHTML" hx-push-url="/list">All sessions</button></div>')
  table.insert(out, '<div class="sinfo"><h2>' .. esc(View.ref_of(r)) .. " " .. esc(if r.title ~= "" then r.title else "(no prompt)" end) .. "</h2><dl>")
  local function fact(k: string, val: string, exact?: string)
    if val ~= "" then
      table.insert(out, "<dt>" .. k .. "</dt><dd" .. (if exact ~= nil then ' title="' .. esc(exact) .. '"' else "" end) .. ">" .. esc(val) .. "</dd>")
    end
  end
  fact("state", if r.kind == "live" then "live · " .. r.state elseif r.kind == "" then "saved" else r.kind end)
  fact("model", if r.model ~= "" and model_name(r.model) ~= r.model then model_name(r.model) .. " (" .. r.model .. ")" else r.model end)
  fact("started", r.started)
  fact("messages", human.number(r.messages), tostring(r.messages))
  fact("cost", if r.cost > 0 then string.format("$%.2f", r.cost) else "" end)
  fact("context", if r.context > 0 then human.count(r.context, "token") else "" end, String.counted(r.context, "token"))
  fact("under", if r.parent ~= nil then "#" .. tostring(r.parent) else "" end)
  table.insert(out, "</dl>")
  if r.first ~= "" then table.insert(out, '<div class="sfirst">' .. esc(r.first) .. "</div>") end
  table.insert(out, '<div class="sacts">')
  if r.kind == "live" then
    table.insert(out, '<button type="button" hx-get="/ui/go/' .. tostring(r.id) .. '" hx-target="#past" hx-swap="innerHTML">' .. (if r.here then "Back to it" else "Go to it" end) .. "</button>")
  else
    table.insert(out, '<button type="button" hx-get="/ui/past/' .. tostring(r.id) .. '" hx-target="#past" hx-swap="innerHTML" hx-push-url="/s/' .. tostring(r.id) .. '">Read it</button>')
  end
  if r.can_continue then
    table.insert(out, '<button type="button" hx-post="/ui/do" hx-swap="none" hx-vals=\'{"cmd":"continue","arg":"' .. tostring(r.id) .. '"}\'>Continue</button>')
  end
  if r.can_archive then
    local cmd = if r.kind == "archived" then "unarchive" else "archive" end
    table.insert(out, '<button type="button" class="quiet" hx-post="/ui/do" hx-swap="none" hx-vals=\'{"cmd":"' .. cmd .. '","arg":"' .. tostring(r.id) .. '"}\'>' ..
        (if r.kind == "archived" then "Unarchive" else "Archive" end) .. "</button>")
  end
  table.insert(out, "</div></div>")
  return table.concat(out)
end

--- A session's page whose session is not there (an old link, a store made afresh): the bar with the way back, why,
--- and the sessions there are now (`list`, [`ListView.fn_sessions`]'s), so the page keeps its line and its keys.
function ListView.missing(given: string, why: string, list: string): string
  local bar = '<div class="note" id="pastbar"><span class="where">No session <span class="sid">' .. esc(given) .. "</span></span> " ..
    BACK .. "</div>"
  -- The store's own "no session N" says nothing more; another why (a store that cannot be read) is shown.
  local more = why ~= "" and why ~= "no session " .. given
  local said = "Session " .. given .. " is not here" .. (if more then ": " .. why else "" end) ..
    ". Go back to live, press Ctrl+1 for session 1, or open one of these."
  return bar .. View.notice(said) .. list
end

--- The GitHub sign-in, as /connect github prints it: who is signed in and whether the App reaches the checkout's
--- repository, the code to enter while a sign-in waits, or a button to start one. `said` is a note over it.
function ListView.github(st: View.GithubState, said?: string): string
  -- Laid out as /connect's rows are: "GitHub: state", then quieter lines, then the buttons in a row.
  local out: mut {string} = { '<div class="github connections">' }
  local function link(url: string, text: string): string
    return '<a href="' .. Html.raw_attr(Html.escape_attr(url)) .. '" target="_blank" rel="noopener">' .. esc(text) .. "</a>"
  end
  local function head(on: boolean, text: string)
    local line = '<p class="' .. (if on then "on" else "off" end) .. '"><strong>GitHub</strong>: ' .. text .. "</p>"
    out[#out + 1] = line
  end
  local function sub(text: string) out[#out + 1] = '<p class="sub">' .. text .. "</p>" end
  local function buttons(...: string)
    local row = '<div class="acts">' .. table.concat({ ... }) .. "</div>"
    out[#out + 1] = row
  end
  local function button(path: string, text: string): string
    return '<button type="button" hx-post="' .. path .. '" hx-target="closest .github" hx-swap="outerHTML">' .. text .. "</button>"
  end
  local check = button("/ui/github/check", "Check again")
  local signout = button("/ui/github/logout", "Sign out")
  if st.state == "in" then
    head(true, "signed in as <code>" .. esc(st.login or "?") .. "</code>. The agent pushes and opens pull requests as you.")
    local repo, reach, install = st.repo, st.reach, st.install
    if repo ~= nil and reach ~= nil then
      if reach == "yes" then
        sub("The App reaches <code>" .. esc(repo) .. "</code>.")
        buttons(signout)
      elseif reach == "added" then
        sub("Added <code>" .. esc(repo) .. "</code> to the App's repositories.")
        buttons(signout)
      elseif reach == "none" or reach == "account" then
        local fix = st.fix or install or "https://github.com/settings/installations"
        sub("The App does not reach <code>" .. esc(repo) .. "</code> yet. " ..
            link(fix, if reach == "none" then "Install it" else "Add the repository" end) .. ", then check again.")
        buttons(check, signout)
      else
        sub("Could not check <code>" .. esc(repo) .. "</code>: " .. esc(st.why or "unknown") .. ".")
        buttons(check, signout)
      end
    else
      if install ~= nil then
        sub("It reaches only the repositories you " .. link(install, "install the App on") .. ".")
      end
      buttons(signout)
    end
  elseif st.state == "waiting" then
    local uri = st.uri or "https://github.com/login/device"
    -- The copy button selects the code and puts it on the clipboard (app.js), so it is one click to paste on GitHub.
    head(false, 'enter <code class="devcode">' .. esc(st.code or "") .. '</code> at ' .. link(uri, (uri:gsub("^https://", ""))) .. ".")
    local every = tostring(st.interval or 5)
    out[#out + 1] = '<span hx-post="/ui/github/poll" hx-trigger="every ' .. every ..
      's" hx-target="closest .github" hx-swap="outerHTML"></span>'
    buttons('<button type="button" class="copy" data-copy="' .. esc(st.code or "") .. '">Copy code</button>', button("/ui/github/logout", "Cancel"))
  elseif st.state == "out" then
    head(false, "not signed in.")
    sub("Sign in so the agent can push and open pull requests as you.")
    buttons(button("/ui/github/start", "Sign in to GitHub"))
  else
    head(false, "not connected.")
    sub("Set <code>GITHUB_CLIENT_ID</code> (a GitHub App with device flow on) to sign in, or run <code>/connect github &lt;token&gt;</code>.")
  end
  -- Signed out, `why` is why the last sign-in ended.
  local shown_note = if said ~= nil and said ~= "" then said elseif st.state == "out" then st.why else nil end
  if shown_note ~= nil and shown_note ~= "" then
    local said_line = '<p class="note">' .. esc(shown_note) .. "</p>"
    out[#out + 1] = said_line
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end

--- What /connect prints: each service, whether it is connected, and what connects it.
function ListView.connections(rows: {View.Connection}, said?: string): string
  local out: mut {string} = { '<div class="connections">' }
  if said ~= nil and said ~= "" then out[#out + 1] = '<p class="note">' .. esc(said) .. "</p>" end
  for _, one in ipairs(rows) do
    local action = one.action
    out[#out + 1] = '<p class="' .. (if one.connected then "on" else "off" end) .. '"><strong>' .. esc(one.name) .. "</strong>: " ..
      esc(one.state) .. "." .. (if action ~= nil then " " .. action else "" end) .. "</p>"
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end

--- The sessions as `/sessions` prints them into the log: grouped as the project's view shows them.
function ListView.fn_sessions(rows: {View.Row}, now?: integer, zone?: Time.Zone): string
  return ListView.grouped(rows, now, zone)
end

--- The projects as `/projects` prints them into the log: one line each, a link to its page.
function ListView.fn_projects(projects: {View.Project}): string
  local out: mut {string} = { '<div class="flist">' }
  for _, p in ipairs(projects) do
    local meta = String.counted(p.sessions, "session") .. (if p.here then " · here" else "" end)
    table.insert(out, '<a class="frow" href="/p/' .. tostring(p.id) .. '"><span class="sid ref">' .. esc(p.key or tostring(p.id)) ..
        '</span><span class="ft">' .. esc(p.name) .. '</span><span class="fm">' .. esc(meta) .. "</span></a>")
  end
  table.insert(out, '<span class="dim">/project name goes to a project, and makes it where there is none.</span>')
  table.insert(out, "</div>")
  return table.concat(out)
end

return ListView
