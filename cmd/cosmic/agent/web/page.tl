--- The page itself: its files (index.html, the scripts, the styles, the icons and fonts) and how they are served,
--- index.html filled in for a request (htmx, the files by their content, the kept session's view, the reader's
--- choices), and those choices as the cookies keep them.

local Assets = require("cosmic.web.assets")
local Cookies = require("cosmic.web.cookies")
local Hash = require("cosmic.hash")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local Line = require("cmd.cosmic.agent.web.line")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local Web = require("cosmic.web")

local record Page
  --- What a page tells the server of its reader, from its cookies and headers: each a choice the reader made, or the
  --- browser's, that the server renders with.
  record Prefs
    --- The theme's name ([`ListView.theme`]).
    theme: string
    --- "off" where replies show in whole blocks, else "words" (one by one).
    reveal: string
    --- "on" where every message shows its time, else "off".
    times: string
    --- "12" or "24" for the clock, "" for the locale's own.
    clock: string
    --- "reduce" where the device asks for less motion, else "".
    motion: string
    --- The reader's language, the first of Accept-Language ("en-US"), "en" where it names none.
    lang: string
    --- The device's time zone name ("America/Los_Angeles"), "" where it is not known.
    tz: string
  end
  --- A live session's page as it first paints ([`Page.render`]): its log so far, and the mark its event stream opens
  --- with, so the stream does not send that log again.
  record Painted
    log: string
    mark: string
    --- The element above the log that fetches its earlier parts (in place of index.html's empty `#older`).
    older: string
    --- A kept session's id, where the page is one's: it has no event stream, since nothing comes.
    kept?: integer
    --- A kept session's bar, above its log, with its composer buttons ([`LogView.kept_bar`]).
    bar?: string
    --- A kept session's context and cache meters ([`View.meter`]), in place of index.html's empty ones.
    meter?: string
    --- The header's session ([`View.session_head`]), in place of index.html's empty one, so the header does not move
    --- as the stream fills it.
    head?: string
  end
  --- A choice of the reader's that a cookie keeps (/theme, /reveal, /clock, /times): the cookie's value for what was
  --- given (nil and why where it is none; "" lets the cookie go), and the detail of the event the page applies it on.
  record Pref
    cookie: string
    value: function(given: string): string?, string
    detail: function(value: string): Json.Value
  end
  --- The page's files: the path each is served at, its name in the page's directory, and its type.
  FILES: {{string}}
  --- The choices a cookie keeps, by the call that sets each (/theme, /reveal, /clock, /times).
  PREFS: {string: Page.Pref}
end

--- The page's files, by the path each is served at: their name under the
--- page's directory, `cmd/cosmic/static/agent/` (the tool carries them, as
--- [`Assets.embedded`] reads them), and the type each is served with.
--- The service worker, `sw.js`, keeps the page's shell, so the installed app
--- opens (and says the server is gone) when the server is not running. It
--- asks the network first, so a page never runs an old script while the
--- server is up. Events, commands and sessions always go to the network.
Page.FILES = {
  { "/", "index.html", "text/html; charset=utf-8" },
  { "/boot.js", "boot.js", "text/javascript; charset=utf-8" },
  { "/end.js", "end.js", "text/javascript; charset=utf-8" },
  { "/app.js", "app.js", "text/javascript; charset=utf-8" },
  { "/composer.js", "composer.js", "text/javascript; charset=utf-8" },
  { "/line.js", "line.js", "text/javascript; charset=utf-8" },
  { "/cells.js", "cells.js", "text/javascript; charset=utf-8" },
  { "/events.js", "events.js", "text/javascript; charset=utf-8" },
  { "/reveal.js", "reveal.js", "text/javascript; charset=utf-8" },
  { "/times.js", "times.js", "text/javascript; charset=utf-8" },
  { "/app.css", "app.css", "text/css; charset=utf-8" },
  { "/sw.js", "sw.js", "text/javascript; charset=utf-8" },
  { "/manifest.webmanifest", "manifest.webmanifest", "application/manifest+json" },
  { "/icon.svg", "icon.svg", "image/svg+xml" },
  { "/icon-192.png", "icon-192.png", "image/png" },
  { "/icon-512.png", "icon-512.png", "image/png" },
  { "/icon-maskable.png", "icon-maskable.png", "image/png" },
  { "/apple-touch-icon.png", "apple-touch-icon.png", "image/png" },
  { "/plex-sans-400.woff2", "plex-sans-400.woff2", "font/woff2" },
  { "/plex-sans-400i.woff2", "plex-sans-400i.woff2", "font/woff2" },
  { "/plex-sans-600.woff2", "plex-sans-600.woff2", "font/woff2" },
  { "/plex-mono-400.woff2", "plex-mono-400.woff2", "font/woff2" },
  { "/plex-mono-600.woff2", "plex-mono-600.woff2", "font/woff2" },
}

--- The directory of the page's files in a checkout.
local DIRECTORY <const> = "cmd/cosmic/static/agent"
--- Where the tool carries them: cosmic's static files are `cmd/cosmic/static/`, so these are under "agent/".
local CARRIED <const> = "agent/"

--- The page's files: `dir` where given, else what the tool carries (`held`, the tool's embedded files where not
--- given, for a test), else the checkout's directory against the working directory.
function Page.assets(dir?: string, held?: Assets.Source): Assets.Source
  if dir ~= nil then return Assets.directory(dir) end
  -- The tool carries cmd/cosmic/static/agent/ as cosmic's static files, under "agent/".
  local carried = Assets.under(held or Assets.embedded(), CARRIED)
  local found, _ = carried:get("index.html")
  if found ~= nil then return carried end
  return Assets.directory(DIRECTORY)
end

--- The first language of an Accept-Language header, as a tag safe to write in an attribute, "en" where none is.
local function lang_of(header?: string): string
  local first = (header or ""):match("^%s*([%a%d%-]+)")
  if first == nil or #first < 2 or #first > 20 or first == "*" then return "en" end
  return first
end

--- The reader's [`Prefs`], from the request's cookies (agent_theme, agent_reveal, agent_times, agent_clock,
--- agent_motion, agent_tz) and its Accept-Language.
function Page.prefs_of(req: Web.Request): Page.Prefs
  local jar = Cookies.parse(req:header("cookie"))
  local function one(name: string, allowed: {string: boolean}): string
    local v = jar[name]
    return if v ~= nil and allowed[v] == true then v else "" end
  end
  local tz = jar["agent_tz"] or ""
  if #tz > 64 or tz:match("^[%w_+%-/]*$") == nil then tz = "" end
  local motion = one("agent_motion", { reduce = true })
  return {
    theme = ListView.theme(jar["agent_theme"]),
    -- Less motion asked for: replies show whole, as reveal.js would show them.
    reveal = if jar["agent_reveal"] == "off" or motion == "reduce" then "off" else "words" end,
    times = if jar["agent_times"] == "on" then "on" else "off" end,
    clock = one("agent_clock", { ["12"] = true, ["24"] = true }),
    motion = motion,
    lang = lang_of(req:header("accept-language")),
    tz = tz,
  }
end

Page.PREFS = {
  theme = { cookie = "agent_theme",
    value = function(given: string): string?, string
      if ListView.theme(given) ~= given then return nil, "not a theme: " .. given end
      return given, ""
    end,
    detail = function(value: string): Json.Value return { name = value } end },
  -- A reply's words one by one ("on"), or whole blocks ("off"); reveal.js reads the cookie as the page loads.
  reveal = { cookie = "agent_reveal",
    value = function(given: string): string?, string
      if given ~= "on" and given ~= "off" then return nil, "reveal is on or off, not " .. given end
      return given, ""
    end,
    detail = function(value: string): Json.Value
      return { mode = if value == "on" then "words" else "off" end }
    end },
  -- How times are written: "12", "24", or "auto" (the locale's own); times.js reads <html data-clock>.
  clock = { cookie = "agent_clock",
    value = function(given: string): string?, string
      if given ~= "12" and given ~= "24" and given ~= "auto" then
        return nil, "clock is 12, 24 or auto, not " .. given
      end
      return if given == "auto" then "" else given end, ""
    end,
    detail = function(value: string): Json.Value return { clock = value } end },
  -- Every message's time shown ("on"), or only on hover and on the marked prompt ("off"); times.js reads the cookie.
  times = { cookie = "agent_times",
    value = function(given: string): string?, string
      if given ~= "on" and given ~= "off" then return nil, "times is on or off, not " .. given end
      return given, ""
    end,
    detail = function(value: string): Json.Value return { on = value == "on" } end },
}

--- The page's files index.html names by their content ([`Page.render`]).
local VERSIONED <const>: {string} = { "boot.js", "end.js", "events.js", "app.js", "composer.js", "line.js", "cells.js", "reveal.js", "times.js", "app.css" }

--- A file of the page, as a response of its own type and a cache of none. The page itself,
--- index.html, gets the htmx the binary carries (with its integrity values) where it says
--- `<!--htmx-->`, and `past` (a kept session's view, or nothing) where it says `<!--past-->`.
function Page.render(source: Assets.Source, name: string, content_type: string, past?: Html.SafeHtml, live?: integer, prefs?: Page.Prefs, status?: integer,
                     want?: string, painted?: Page.Painted, head?: string): Web.Response
  local file, why = source:get(name)
  if file == nil then
    return Web.text("the page's file " .. name .. ": " .. why .. "\n", { status = 500 })
  end
  local data = file.data
  if name == "index.html" then
    local function put(mark: string, with: string): boolean
      local at, stop = data:find(mark, 1, true)
      if at == nil or stop == nil then return false end
      data = data:sub(1, at - 1) .. with .. data:sub(stop + 1)
      return true
    end
    local _ = put("<!--htmx-->", Html.raw(Htmx.head{ sse = true }))
    -- The scripts and the styles by their content ("/app.js?v=<hash>"): a URL names one version of its file,
    -- so the browser and the service worker keep it for good and never run an old one.
    for _, one in ipairs(VERSIONED) do
      local got, _ = source:get(one)
      if got ~= nil then
        local attr = if one:match("%.css$") ~= nil then 'href="/' else 'src="/' end
        local _ = put(attr .. one .. '"', attr .. one .. "?v=" .. got.sha256:sub(1, 16) .. '"')
      end
    end
    -- A kept session's own composer buttons come in its view out of band (View.chips), for htmx to move; a whole page
    -- has them in their place in the bar already.
    local shown = if past ~= nil then Html.raw(past) else "" end
    local from = shown:find('<span id="kept-chips"', 1, true)
    local _, to = shown:find("</svg></button></span>", from or 1, true)
    if from ~= nil and to ~= nil then
      local chips = shown:sub(from, to):gsub(' hx%-swap%-oob="true"', "", 1)
      shown = shown:sub(1, from - 1) .. shown:sub(to + 1)
      local _ = put('<span id="kept-chips" class="set"></span>', chips)
    end
    local _ = put("<!--past-->", shown)
    if painted ~= nil and painted.head ~= nil then head = painted.head end
    if head ~= nil and head ~= "" then
      local _ = put('<span id="session"></span>', (head:gsub(' hx%-swap%-oob="true"', "", 1)))
    end
    -- The services /connect takes a secret for (Line.SERVICES), for the line's lock: each one's name and what its
    -- secret is called.
    local services: mut {string: Json.Value} = {}
    for _, one in ipairs(Line.SERVICES) do
      services[one.name] = { one.label, one.secret }
    end
    local encoded, _ = Json.encode(services)
    local _ = put('data-services="{}"', 'data-services="' .. Html.raw_attr(Html.escape_attr(encoded or "{}")) .. '"')
    -- The reader's choices from the page's cookies, so the first paint has them: its colors (ListView.theme names only
    -- known ones), its language, whether replies show word by word, whether times show, its clock, less motion.
    local p = prefs or { theme = ListView.theme(nil), reveal = "words", times = "off", clock = "", motion = "", lang = "en", tz = "" }
    local _ = put('lang="en"', 'lang="' .. Html.raw_attr(Html.escape_attr(p.lang)) .. '"')
    local _ = put('data-theme="github-dark-colorblind"', 'data-theme="' .. p.theme .. '"')
    local _ = put('data-reveal="words"', 'data-reveal="' .. p.reveal .. '" data-times="' .. p.times .. '" data-clock="' .. p.clock ..
        '" data-motion="' .. p.motion .. '"')
    -- A live session's log so far, in the page as it loads: the page shows it at once, not once the stream opens.
    -- An index.html without its #log or its stream is left as it is: the stream then sends the log.
    local log = '<div id="log" sse-swap="log" hx-swap="beforeend"></div>'
    local drawn = painted ~= nil and data:find(log, 1, true) ~= nil and data:find('sse-connect="/ui/events"', 1, true) ~= nil
    if painted ~= nil and drawn then
      local _ = put(log, log:sub(1, -7) .. painted.log .. "</div>")
      local bar = painted.bar or ""
      local at = bar:find('<span id="kept-chips"', 1, true)
      if at ~= nil then
        local chips = bar:sub(at):gsub(' hx%-swap%-oob="true"', "", 1)
        bar = bar:sub(1, at - 1)
        local _ = put('<span id="kept-chips" class="set"></span>', chips)
      end
      local _ = put('<div id="older"></div>', bar .. painted.older)
      local meter = painted.meter
      local m_from, m_to = data:find('<span id="st-ctx"', 1, true), data:find('<span id="st-budget"', 1, true)
      if meter ~= nil and m_from ~= nil and m_to ~= nil and m_to > m_from then
        data = data:sub(1, m_from - 1) .. meter:gsub(' hx%-swap%-oob="true"', "") .. data:sub(m_to)
      end
      if painted.kept ~= nil then
        -- A kept session's page: no event stream (data-kept says whose it is).
        local _ = put('sse-connect="/ui/events"', 'data-kept="' .. tostring(painted.kept) .. '"')
      else
        local _ = put('sse-connect="/ui/events"', 'sse-connect="/ui/events?painted=' .. Html.raw_attr(Html.escape_attr(painted.mark)) .. '"')
      end
    end
    if live ~= nil then
      -- A child session's own page: its events and its commands name it, so they reach its child.
      local n = tostring(live)
      -- Without both, the child's page would show and steer the root: an edit of index.html that drops either
      -- text is an error here, not a page that quietly talks to the wrong session.
      -- The child's events name it, and so does its view (data-session): its other requests name it by the page's
      -- address (HX-Current-URL). An edit of index.html that drops either text is an error here, not a page that
      -- quietly shows the root.
      local connected = if drawn then put('sse-connect="/ui/events?painted=', 'sse-connect="/ui/events?s=' .. n .. '&amp;painted=')
        else put('sse-connect="/ui/events"', 'sse-connect="/ui/events?s=' .. n .. '"') end
      local viewed = put('id="view"', 'id="view" data-session="' .. n .. '"')
      if not connected or not viewed then
        return Web.text("index.html has lost sse-connect=\"/ui/events\" or id=\"view\", " ..
            "which a child session's page needs\n", { status = 500 })
      end
    end
  end
  -- Asked for by its content's hash ("?v="), and this is that content: it never changes, so it is kept for good.
  local cache = if want ~= nil and want ~= "" and file.sha256:sub(1, #want) == want and #want >= 8 then
    "public, max-age=31536000, immutable" else "no-store" end
  return Web.text(data, { status = status, headers = { ["content-type"] = content_type, ["cache-control"] = cache } })
end

--- What the page's files are now, as one text, so a page open in a browser knows an edit was
--- made: "" where the source is no directory, which no edit changes.
function Page.version(source: Assets.Source): string
  if not source:dynamic() then return "" end
  local parts: mut {string} = {}
  for _, one in ipairs(Page.FILES) do
    local file, _ = source:get(one[2] or "")
    parts[#parts + 1] = if file ~= nil then file.sha256 else "-" end
  end
  return Hash.hex_sha256(table.concat(parts, ","))
end

return Page
