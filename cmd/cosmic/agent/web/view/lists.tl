--- The lists of the page of `cosmic agent serve`, as HTML: the palette and its search, the themes, the sessions and
--- a session's info, the projects, a function's list, the GitHub sign-in and the connections. The types and the
--- parts they share are the view module's.
--- @public

local Html = require("cosmic.html")
local Markup = require("cosmic.template.html")
local Time = require("cosmic.time")
local String = require("cosmic.string")
local human = require("cmd.cosmic.agent.web.human")
local View = require("cmd.cosmic.agent.web.view")

local model_name = View.model_name
local started_at = View.started_at

local type SafeHtml = Html.SafeHtml

--- Markup of `parts`, one after another.
local concat = Html.concat

local record ListView
  --- The page's themes; the first is the main one.
  THEMES: {View.Theme}
  --- A palette row's detail columns, as small spans that line up from row to row.
  cols: function(cols?: {string}): SafeHtml
  --- What /connect prints: one line a service, and, where given, what to do next.
  connections: function(rows: {View.Connection}, said?: string): SafeHtml
  --- `/projects`'s list: each project, a link to its meta session (`/p/<id>`).
  fn_projects: function(projects: {View.Project}): SafeHtml
  fn_sessions: function(rows: {View.Row}, now?: integer, zone?: Time.Zone): SafeHtml
  github: function(st: View.GithubState, said?: string): SafeHtml
  --- One session's detail view, with what may be done with it.
  info: function(row: View.Row): SafeHtml
  --- The palette's rows that fit `query`, best first, under their groups' titles (at most 40).
  palette: function(items: {View.Item}, query: string): SafeHtml
  --- The group a query's first word names, and the rest of the query.
  scope: function(items: {View.Item}, query: string): View.Scope
  --- The landing page's view: the projects, grouped Working, Idle and Archived (shut) as the sessions are, each a
  --- link to its own view (`/p/<id>`).
  projects: function(projects: {View.Project}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  --- A project's view: a bar naming `project`, over its sessions grouped.
  sessions: function(rows: {View.Row}, project: string, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  --- The sessions grouped: the meta session on top, then Working, Idle and Archived (shut).
  --- `folds`: which groups the reader left open (true) or shut (false), by lower-case name, from the page's
  --- agent_folds cookie ([`ListView.folds`]); a group not named is open, but Archived, which is shut.
  grouped: function(rows: {View.Row}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  --- The groups' folds an agent_folds cookie holds ("working:1.archived:0").
  folds: function(cookie?: string): {string: boolean}
  --- A group's head, the summary of its details: its name, its count, and a post to /ui/fold of what a tap makes it
  --- (`open` is what it is now); "" for a group the list has not.
  fold_head: function(name: string, count: integer, open: boolean): SafeHtml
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
local function marked(label: string, query: string): SafeHtml
  local low = label:lower()
  local hit: mut {integer: boolean} = {}
  for word in query:lower():gmatch("%S+") do
    for _, i in ipairs(spot(low, word).at) do
      hit[i] = true
    end
  end
  local out: mut {SafeHtml} = {}
  local i = 1
  while i <= #label do
    local j = i
    local on = hit[i] == true
    while j + 1 <= #label and (hit[j + 1] == true) == on do j = j + 1 end
    local piece = label:sub(i, j)
    out[#out + 1] = if on then Markup.html("<b>{{.}}</b>", piece) else Html.escape(piece) end
    i = j + 1
  end
  return concat(out)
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

--- The detail columns of a palette row: see [`ListView.cols`].
local function cols_html(cols?: {string}): SafeHtml
  if cols == nil then return Html.escape("") end
  return Markup.html('<span class="cols">{{range .}}<span class="col">{{.}}</span>{{end}}</span>', cols)
end

--- The detail columns of a palette row, as small spans that line up from row to row.
function ListView.cols(cols?: {string}): SafeHtml
  return cols_html(cols)
end

--- One palette row: a button that fills the line, loads a fragment into its target (an element's id: `#past`), or
--- runs a command. A "get" row swaps `innerHTML` (the default) or `beforeend`.
local function palette_row(item: View.Item, wanted: string): SafeHtml
  local get = item.fill == nil and item.method == "get"
  local target = if item.target ~= nil then item.target:match("^#([%w_%-]+)$") else nil end
  if get and item.target ~= nil and target == nil then
    error("cmd.cosmic.agent.web.view.lists: a palette row's target is an element's id, as #past: " .. item.target)
  end
  local swap = item.swap or "innerHTML"
  if get and swap ~= "innerHTML" and swap ~= "beforeend" then
    error("cmd.cosmic.agent.web.view.lists: a palette row swaps innerHTML or beforeend, not " .. swap)
  end
  return Markup.html('<button type="button" class="item{{if .fn}} fn{{end}}" role="option"{{if .disabled}} disabled{{end}}\z
    {{with .complete}} data-complete="{{.}}"{{end}}{{if .fills}} data-fill="{{.fill}}"\z
    {{else if .get}} hx-get="{{.url}}"{{with .target}} hx-target="#{{.}}"{{else}} hx-target=""{{end}} \z
    hx-swap="{{if .append}}beforeend{{else}}innerHTML{{end}}"{{with .push}} hx-push-url="{{.}}"{{end}}\z
    {{else}} hx-post="/ui/do" hx-swap="none" hx-vals="{{.vals}}"{{end}}><span class="label">{{.label}}</span>\z
    {{with .hint}} <small>{{.}}</small>{{end}}{{.cols}}</button>',
    { fn = item.fn == true, disabled = item.disabled == true, complete = item.complete, fills = item.fill ~= nil,
      fill = item.fill or "", get = get, url = item.url or "", target = target, append = swap == "beforeend", push = item.push,
      vals = (assert(Html.json({ cmd = item.cmd or "", arg = item.arg or "" }))), label = marked(item.label, wanted),
      hint = item.hint, cols = cols_html(item.cols) })
end

--- The palette's rows that fit `query`, best first, grouped, the letters found in bold.
function ListView.palette(items: {View.Item}, query: string): SafeHtml
  local out: mut {SafeHtml} = {}
  local group = ""
  local shown = 0
  local split = ListView.scope(items, query)
  local scope, wanted = split.group, split.words
  if scope ~= "" then
    out[#out + 1] = Markup.html('<div class="scope" data-scope="{{.}}">{{.}} <small>backspace for all</small></div>', scope)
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
    shown = shown + 1
    if item.group ~= group then
      group = item.group
      out[#out + 1] = Markup.html('<div class="group" role="presentation">{{.}}</div>', group)
    end
    out[#out + 1] = palette_row(item, wanted)
  end
  if shown == 0 then out[#out + 1] = Markup.html('<div class="empty">nothing matches</div>') end
  return concat(out)
end

--- The button back from a kept session's view to the live one.
local function back(): SafeHtml
  return Markup.html('<button type="button" class="flat" hx-get="/ui/past/0" hx-target="#past" hx-swap="innerHTML" \z
    hx-push-url="/">Back to live</button>')
end

--- What a row of the session list says under its title: its state, how long ago it last moved, its context, cost
--- and model.
local function list_meta(r: View.Row, now: integer, zone?: Time.Zone): string
  local bits: mut {string} = {}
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

--- The group of the session list a row goes under: "Pinned" for the rows on top, which have no head.
local function group_of(r: View.Row): string
  if r.pinned == true or r.meta == true then return "Pinned" end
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
local GROUPS <const> = { "Working", "Idle", "Archived" }

--- A group's head: see [`ListView.fold_head`]; none for a group the list does not draw.
local function fold_head(name: string, count: integer, open: boolean): SafeHtml
  local known = false
  for _, g in ipairs(GROUPS) do
    if g == name then known = true end
  end
  if not known then return Html.escape("") end
  -- A tap folds or opens it there and then (the browser's own details), and tells the server, which keeps it in the
  -- agent_folds cookie and answers with this head again, saying what the next tap will be.
  local vals = (assert(Html.json({ group = name, count = tostring(count), open = if open then "0" else "1" end })))
  return Markup.html('<summary class="sgroup" hx-post="/ui/fold" hx-vals="{{.vals}}" hx-target="this" hx-swap="outerHTML">\z
    <span class="gname">{{.name}}</span>{{if .counted}} <span class="gcount">{{.count}}</span>{{end}}</summary>',
    { vals = vals, name = name, counted = name ~= "Meta", count = count })
end

--- The head of a group of the session list, which a tap folds or opens.
function ListView.fold_head(name: string, count: integer, open: boolean): SafeHtml
  return fold_head(name, count, open)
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

--- The session list grouped: see [`ListView.grouped`].
local function grouped(rows: {View.Row}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  local at = now or 0
  local groups: mut {string: mut {View.Row}} = { Pinned = {}, Working = {}, Idle = {}, Archived = {} }
  for _, r in ipairs(rows) do
    local g = groups[group_of(r)]!
    g[#g + 1] = r
  end
  local out: mut {SafeHtml} = {}
  for _, name in ipairs({ "Pinned", "Working", "Idle", "Archived" }) do
    local list = groups[name]!
    table.sort(list, function(x: View.Row, y: View.Row): boolean
      -- The meta session first among the pinned.
      if (x.meta == true) ~= (y.meta == true) then return x.meta == true end
      local a, b = moved(x), moved(y)
      if a ~= b then return a > b end
      return x.id > y.id
    end)
    if #list > 0 then
      local key = name:lower()
      local left = if folds ~= nil then folds[key] else nil end
      local open = if left ~= nil then left else name ~= "Archived" end
      local links: mut {SafeHtml} = {}
      for _, r in ipairs(list) do
        -- htmx goes in place: the session's page's #view swaps in (its own event stream), and the address follows.
        links[#links + 1] = Markup.html('<a class="srow {{.kind}}{{with .state}} {{.}}{{end}}{{if .meta}} meta{{end}}\z
          {{if .here}} here{{end}}" href="{{.url}}" hx-get="{{.url}}" hx-target="#view" hx-select="#view" hx-swap="outerHTML" \z
          hx-push-url="true" data-id="{{.id}}"><span class="stitle"><b>{{.ref}}</b> {{.title}}</span>\z
          <span class="smeta">{{.facts}}</span></a>',
          { kind = r.kind, state = if r.kind == "live" then r.state else "" end, meta = r.meta == true, here = r.here,
            url = r.url or "/s/" .. tostring(r.id), id = r.id,
            -- Its number alone: the list is of one project already ("2", not "web/2").
            ref = if r.number ~= nil then tostring(r.number) else (View.ref_of(r):match("/(%d+)$") or View.ref_of(r)) end,
            title = if r.meta == true then "meta" elseif r.title ~= "" then r.title else "(no prompt)" end,
            facts = list_meta(r, at, zone) })
      end
      -- The pinned rows are the top of the list: no group, no head.
      if name == "Pinned" then
        out[#out + 1] = Markup.html('<div class="spinned">{{.}}</div>', concat(links))
      else
        out[#out + 1] = Markup.html('<details class="sfold" data-group="{{.key}}"{{if .open}} open{{end}}>{{.head}}{{.links}}</details>',
          { key = key, open = open, head = fold_head(name, #list, open), links = concat(links) })
      end
    end
  end
  return Markup.html('<div class="flist slist">{{.groups}}{{if .none}}<div class="dim">no sessions yet</div>{{end}}</div>',
    { groups = concat(out), none = #rows == 0 })
end

--- The sessions grouped as a thumb reads them: the project's meta session on top, then Working, Idle and Archived
--- (shut unless the reader opened it), each newest first; each row its ref and title over a line of facts, a link to it.
function ListView.grouped(rows: {View.Row}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  return grouped(rows, now, zone, folds)
end

--- A project's own view, what its page opens on: a bar naming it, and its sessions grouped ([`ListView.grouped`]).
function ListView.sessions(rows: {View.Row}, project: string, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  local live = 0
  for _, r in ipairs(rows) do
    if r.kind ~= "archived" then live = live + 1 end
  end
  -- It asks for itself again every few seconds, so a session that starts or stops working moves group.
  return Markup.html('<div class="note" id="pastbar" data-list="1"><span class="where">{{.project}}</span> \z
    <span class="dim">{{.count}}</span></div><div class="plist" hx-get="/ui/sessions" hx-trigger="every 5s" hx-select=".plist" \z
    hx-swap="outerHTML" hx-disinherit="*">{{.list}}</div>',
    { project = project, count = String.counted(live, "session"), list = grouped(rows, now, zone, folds) })
end

--- What a row of the project list says under its name: how many sessions, how many work, when one last moved.
local function project_facts(proj: View.Project, now: integer, zone?: Time.Zone): string
  local bits: mut {string} = { String.counted(proj.sessions, "session") }
  if (proj.working or 0) > 0 then bits[#bits + 1] = tostring(proj.working) .. " working" end
  if proj.here then bits[#bits + 1] = "here" end
  local last = proj.last
  if last ~= nil and last > 0 and now > 0 then bits[#bits + 1] = View.ago_at(last, now, zone) end
  return table.concat(bits, " · ")
end

function ListView.projects(projects: {View.Project}, now?: integer, zone?: Time.Zone, folds?: {string: boolean}): SafeHtml
  local at = now or 0
  local groups: mut {string: mut {View.Project}} = { Working = {}, Idle = {}, Archived = {} }
  for _, proj in ipairs(projects) do
    local name = if proj.archived == true then "Archived" elseif (proj.working or 0) > 0 then "Working" else "Idle" end
    local g = groups[name]!
    g[#g + 1] = proj
  end
  local out: mut {SafeHtml} = {}
  local live = 0
  for _, name in ipairs({ "Working", "Idle", "Archived" }) do
    local list = groups[name]!
    if name ~= "Archived" then live = live + #list end
    table.sort(list, function(x: View.Project, y: View.Project): boolean
      local a, b = x.last or 0, y.last or 0
      if a ~= b then return a > b end
      return x.id < y.id
    end)
    if #list > 0 then
      local key = name:lower()
      local left = if folds ~= nil then folds[key] else nil end
      local open = if left ~= nil then left else name ~= "Archived" end
      local links: mut {SafeHtml} = {}
      for _, proj in ipairs(list) do
        -- A plain link: the project's page is its meta session's, with its own event stream.
        links[#links + 1] = Markup.html('<a class="srow prow{{if .here}} here{{end}}" href="/p/{{.id}}" data-project="{{.id}}">\z
          <span class="stitle"><b>{{.name}}</b></span><span class="smeta">{{.facts}}</span></a>',
          { here = proj.here, id = proj.id, name = proj.name, facts = project_facts(proj, at, zone) })
      end
      out[#out + 1] = Markup.html('<details class="sfold" data-group="{{.key}}"{{if .open}} open{{end}}>{{.head}}{{.links}}</details>',
        { key = key, open = open, head = fold_head(name, #list, open), links = concat(links) })
    end
  end
  -- It asks for itself again every few seconds, so a project whose session starts or stops working moves group.
  return Markup.html('<div class="note" id="pastbar" data-list="projects"><span class="where">Projects</span> \z
    <span class="dim">{{.count}}</span></div><div class="plist" hx-get="/ui/projects" hx-trigger="every 5s" hx-select=".plist" \z
    hx-swap="outerHTML" hx-disinherit="*"><div class="flist slist">{{.groups}}{{if .none}}<div class="dim">no projects yet</div>\z
    {{end}}</div></div>',
    { count = String.counted(live, "project"), groups = concat(out), none = #projects == 0 })
end

--- A fact of a session's detail: its name, its words, and its exact value where the words round it.
local record Fact
  k: string
  val: string
  exact?: string
end

--- One session's detail: everything about it, whole, and what can be done with it.
function ListView.info(r: View.Row): SafeHtml
  local facts: mut {Fact} = {}
  local function fact(k: string, val: string, exact?: string)
    if val ~= "" then facts[#facts + 1] = { k = k, val = val, exact = exact } end
  end
  fact("state", if r.kind == "live" then "live · " .. r.state elseif r.kind == "" then "saved" else r.kind end)
  fact("model", if r.model ~= "" and model_name(r.model) ~= r.model then model_name(r.model) .. " (" .. r.model .. ")" else r.model end)
  fact("started", r.started)
  fact("messages", human.number(r.messages), tostring(r.messages))
  fact("cost", if r.cost > 0 then string.format("$%.2f", r.cost) else "" end)
  fact("context", if r.context > 0 then human.count(r.context, "token") else "" end, String.counted(r.context, "token"))
  fact("under", if r.parent ~= nil then "#" .. tostring(r.parent) else "" end)
  local archived = r.kind == "archived"
  return Markup.html('<div class="note" id="pastbar"><span class="where">{{.sid}}</span> <button type="button" \z
    class="flat" hx-get="/ui/sessions" hx-target="#past" hx-swap="innerHTML" hx-push-url="/list">All sessions</button></div>\z
    <div class="sinfo"><h2>{{.ref}} {{.title}}</h2><dl>\z
    {{range .facts}}<dt>{{.k}}</dt><dd{{with .exact}} title="{{.}}"{{end}}>{{.val}}</dd>{{end}}</dl>\z
    {{with .first}}<div class="sfirst">{{.}}</div>{{end}}<div class="sacts">\z
    {{if .live}}<button type="button" hx-get="/ui/go/{{.id}}" hx-target="#past" hx-swap="innerHTML">{{.go}}</button>\z
    {{else}}<button type="button" hx-get="/ui/past/{{.id}}" hx-target="#past" hx-swap="innerHTML" hx-push-url="/s/{{.id}}">\z
    Read it</button>{{end}}\z
    {{if .can_continue}}<button type="button" hx-post="/ui/do" hx-swap="none" hx-vals="{{.resume}}">Continue</button>{{end}}\z
    {{if .can_archive}}<button type="button" class="quiet" hx-post="/ui/do" hx-swap="none" hx-vals="{{.archive}}">\z
    {{.archive_label}}</button>{{end}}</div></div>',
    { sid = (View.sid(r)), ref = View.ref_of(r), title = if r.title ~= "" then r.title else "(no prompt)" end,
      facts = facts, first = r.first, live = r.kind == "live", id = r.id, go = if r.here then "Back to it" else "Go to it" end,
      can_continue = r.can_continue, resume = (assert(Html.json({ cmd = "continue", arg = tostring(r.id) }))),
      can_archive = r.can_archive,
      archive = (assert(Html.json({ cmd = if archived then "unarchive" else "archive" end, arg = tostring(r.id) }))),
      archive_label = if archived then "Unarchive" else "Archive" end })
end

--- A session's page whose session is not there (an old link, a store made afresh): the bar with the way back, why,
--- and the sessions there are now (`list`, [`ListView.fn_sessions`]'s), so the page keeps its line and its keys.
function ListView.missing(given: string, why: string, list: SafeHtml): SafeHtml
  -- The store's own "no session N" says nothing more; another why (a store that cannot be read) is shown.
  local more = why ~= "" and why ~= "no session " .. given
  local said = "Session " .. given .. " is not here" .. (if more then ": " .. why else "" end) ..
    ". Go back to live, press Ctrl+1 for session 1, or open one of these."
  return Markup.html('<div class="note" id="pastbar"><span class="where">No session <span class="sid">{{.given}}</span>\z
    </span> {{.back}}</div>{{.notice}}{{.list}}',
    { given = given, back = back(), notice = (View.notice(said)), list = list })
end

--- The GitHub sign-in, as /connect github prints it: who is signed in and whether the App reaches the checkout's
--- repository, the code to enter while a sign-in waits, or a button to start one. `said` is a note over it.
function ListView.github(st: View.GithubState, said?: string): SafeHtml
  -- Laid out as /connect's rows are: "GitHub: state", then quieter lines, then the buttons in a row.
  local out: mut {SafeHtml} = {}
  local function link(url: string, text: string): SafeHtml
    return Markup.html('<a href="{{.url}}" target="_blank" rel="noopener">{{.text}}</a>', { url = url, text = text })
  end
  local function head(on: boolean, text: SafeHtml)
    local line = Markup.html('<p class="{{.class}}"><strong>GitHub</strong>: {{.text}}</p>',
      { class = if on then "on" else "off" end, text = text })
    out[#out + 1] = line
  end
  local function sub(text: SafeHtml)
    local line = Markup.html('<p class="sub">{{.}}</p>', text)
    out[#out + 1] = line
  end
  local function buttons(...: SafeHtml)
    local row = Markup.html('<div class="acts">{{.}}</div>', concat({ ... }))
    out[#out + 1] = row
  end
  local function button(path: string, text: string): SafeHtml
    return Markup.html('<button type="button" hx-post="{{.path}}" hx-target="closest .github" hx-swap="outerHTML">{{.text}}</button>',
      { path = path, text = text })
  end
  local check = button("/ui/github/check", "Check again")
  local signout = button("/ui/github/logout", "Sign out")
  if st.state == "in" then
    head(true, Markup.html("signed in as <code>{{.}}</code>. The agent pushes and opens pull requests as you.", st.login or "?"))
    local repo, reach, install = st.repo, st.reach, st.install
    if repo ~= nil and reach ~= nil then
      if reach == "yes" then
        sub(Markup.html("The App reaches <code>{{.}}</code>.", repo))
        buttons(signout)
      elseif reach == "added" then
        sub(Markup.html("Added <code>{{.}}</code> to the App's repositories.", repo))
        buttons(signout)
      elseif reach == "none" or reach == "account" then
        local fix = st.fix or install or "https://github.com/settings/installations"
        sub(Markup.html("The App does not reach <code>{{.repo}}</code> yet. {{.link}}, then check again.",
          { repo = repo, link = link(fix, if reach == "none" then "Install it" else "Add the repository" end) }))
        buttons(check, signout)
      else
        sub(Markup.html("Could not check <code>{{.repo}}</code>: {{.why}}.", { repo = repo, why = st.why or "unknown" }))
        buttons(check, signout)
      end
    else
      if install ~= nil then
        sub(Markup.html("It reaches only the repositories you {{.}}.", link(install, "install the App on")))
      end
      buttons(signout)
    end
  elseif st.state == "waiting" then
    local uri = st.uri or "https://github.com/login/device"
    -- The copy button selects the code and puts it on the clipboard (app.js), so it is one click to paste on GitHub.
    head(false, Markup.html('enter <code class="devcode">{{.code}}</code> at {{.link}}.',
      { code = st.code or "", link = link(uri, (uri:gsub("^https://", ""))) }))
    -- hx-trigger takes no slot in a template (a filter in it is script): the interval is a whole number this program
    -- read, written as digits.
    local every = tostring(math.tointeger(st.interval or 5) or 5)
    local poll = Html.trust('<span hx-post="/ui/github/poll" hx-trigger="every ' .. every ..
        's" hx-target="closest .github" hx-swap="outerHTML"></span>')
    out[#out + 1] = poll
    buttons(Markup.html('<button type="button" class="copy" data-copy="{{.}}">Copy code</button>', st.code or ""),
      button("/ui/github/logout", "Cancel"))
  elseif st.state == "out" then
    head(false, Html.escape("not signed in."))
    sub(Html.escape("Sign in so the agent can push and open pull requests as you."))
    buttons(button("/ui/github/start", "Sign in to GitHub"))
  else
    head(false, Html.escape("not connected."))
    sub(Markup.html("Set <code>GITHUB_CLIENT_ID</code> (a GitHub App with device flow on) to sign in, or run \z
      <code>/connect github &lt;token&gt;</code>."))
  end
  -- Signed out, `why` is why the last sign-in ended.
  local shown_note = if said ~= nil and said ~= "" then said elseif st.state == "out" then st.why else nil end
  return Markup.html('<div class="github connections">{{.rows}}{{with .note}}<p class="note">{{.}}</p>{{end}}</div>',
    { rows = concat(out), note = shown_note })
end

--- What /connect prints: each service, whether it is connected, and what connects it (`action`, markup).
function ListView.connections(rows: {View.Connection}, said?: string): SafeHtml
  local out: mut {SafeHtml} = {}
  for _, one in ipairs(rows) do
    local action = one.action
    out[#out + 1] = Markup.html('<p class="{{.class}}"><strong>{{.name}}</strong>: {{.state}}.{{if .acts}} {{.action}}{{end}}</p>',
      { class = if one.connected then "on" else "off" end, name = one.name, state = one.state, acts = action ~= nil,
        action = action or Html.escape("") })
  end
  return Markup.html('<div class="connections">{{with .said}}<p class="note">{{.}}</p>{{end}}{{.rows}}</div>',
    { said = said, rows = concat(out) })
end

--- The sessions as `/sessions` prints them into the log: grouped as the project's view shows them.
function ListView.fn_sessions(rows: {View.Row}, now?: integer, zone?: Time.Zone): SafeHtml
  return ListView.grouped(rows, now, zone)
end

--- The projects as `/projects` prints them into the log: one line each, a link to its page.
function ListView.fn_projects(projects: {View.Project}): SafeHtml
  local out: mut {SafeHtml} = {}
  for _, proj in ipairs(projects) do
    out[#out + 1] = Markup.html('<a class="frow" href="/p/{{.id}}"><span class="sid ref">{{.key}}</span><span class="ft">{{.name}}\z
      </span><span class="fm">{{.meta}}</span></a>',
      { id = proj.id, key = proj.key or tostring(proj.id), name = proj.name,
        meta = String.counted(proj.sessions, "session") .. (if proj.here then " · here" else "" end) })
  end
  return Markup.html('<div class="flist">{{.}}<span class="dim">/project name goes to a project, and makes it where \z
    there is none.</span></div>', concat(out))
end

return ListView
