--- Typed templates, compiled to Teal. `compile` turns a template into the
--- source of a module that exports `render(d: Type): Result`; there is no
--- engine at run time, and everything a template promises is the type
--- checker's, about that source.
---
---     local Template = require("cosmic.template")
---     local source = assert(Template.compile("{{type Page from site.page}}\n<p>{{.title}}</p>\n", "page.tmpl"))
---     -- Teal source: `render(d: page.Page): html.SafeHtml`, with line 2 of
---     -- the module being line 2 of the template
---
--- A template (every action is `{{ ... }}`, all else is literal text):
---
---     {{type Page from site.page}}      the record the template is given,
---                                       exported as `Page` by `site.page`
---     {{mode text}}                     optional, next: `html` is the default
---     {{use htmx}}                      optional, beside `mode`: read the attributes of htmx
---     <h1>{{.title}}</h1>               a value: fields from dot, `.` for dot
---     {{$.title}}  {{$}}                fields from `$`, the record itself
---     {{.when | site.fmt.date}}         then each stage `| module.path.func`
---     {{.when | site.fmt.date "%Y" .tz}}  a stage's arguments, after the piped value
---     {{if .admin}}..{{else if .user}}..{{else}}..{{end}}
---     {{range .items}}<li>{{.name}}</li>{{end}}   dot is each element
---     {{range .items}}..{{else}}none{{end}}       `none` when there is no element
---     {{range $x := .items}}{{$x.name}}{{end}}    `$x` is each element, as dot is
---     {{range $i, $x := .items}}{{$i}}{{end}}     `$i` its index: 1, 2, ...
---     {{with .owner}}{{.name}}{{else}}nobody{{end}}  dot is the value, if filled
---     {{"{{"}}                          literal text: writes {{
---     {{.row | row}}                    a stage of one name: the {{define}} below
---     {{define row Row}}<li>{{.name}}</li>{{end}}  after the body: a template of
---                                       `Row`, from the same module, of its own
---
--- A name in a field path is a field of the record: a typo is a type
--- error, not an empty hole. The record's module is required for its types
--- alone, so a declaration file (`.d.tl`) may export it and its body does
--- not run, unless a stage reads it too. It must return the record type
--- itself, as a `.d.tl` or `local record M ... end return M` does: one that
--- returns a value is refused on the `{{type}}`'s line, saying so.
---
--- A stage is a function by import path, whose module the generated
--- source requires; composing one template in another is a stage naming
local Failure = require("cosmic.failure")
local codegen = require("cosmic.template.codegen")
local context = require("cosmic.template.context")
local dialect = require("cosmic.template.dialect")
local parse = require("cosmic.template.parse")
