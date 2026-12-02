--- The `htmx` dialect (`{{use htmx}}`): what a slot in an attribute of htmx,
--- or of its SSE, WebSocket and response-targets extensions, may be. The
--- table was read against htmx 2.0.11 (dist/htmx.js), htmx-ext-sse 2.2.4,
--- htmx-ext-ws 2.0.2 and htmx-ext-response-targets 2.0.2; every
--- `hx-*` attribute that source reads is either here or in `plain`, which
--- `template_dialect_test` pins. Private to [`cosmic.template`].
---
--- htmx reads each attribute as `hx-x` or `data-hx-x` (getAttributeValue),
--- so the families below also match with a `data-` prefix.
--- @public

local types = require("cosmic.template.types")

--- A request or history URL. htmx fetches it and swaps the response into the
--- page, so a cross-origin URL is a stored-XSS channel of its own (the
--- client's `selfRequestsOnly` is configuration an app may turn off): a
--- plain string must be a same-origin reference, and a deliberate other URL
--- is a `SafeUrl`.
local URL <const>: types.Rule = { class = "url_local", why = "" }

--- The value is JSON that htmx parses; with a `js:` or `javascript:` prefix
--- (after a trim) it evaluates it (getValuesForElement). A `SafeJson` is JSON
--- text and cannot begin with `j`, so a slot cannot make it code.
local JSON <const>: types.Rule = { class = "json", why = "" }

--- A CSS selector, or htmx's extension of one (`closest`, `find`, `next`,
--- `previous`, `this`, `global`, a comma list: querySelectorAllExt). No code
--- runs, but a selector chosen by data retargets where a response lands.
-- TODO: a slot in an attribute selector (`[data-id='{{.id}}']`) or a whole
-- selector from trusted code is refused; once cosmic.html has a CSS string
-- escaper (the JS and CSS escapers on doc/roadmap.md) the class takes the
-- first, and a typed selector value the second.
local SELECTOR <const>: types.Rule = { class = "selector", why = "" }

local def: types.Def = {
  name = "htmx",
  targets = "2.0.11",
  exact = {
    -- Request URLs (processVerbs reads them as the path of an XHR).
    ["hx-get"] = URL,
