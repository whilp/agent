--- The shapes [`cosmic.template`]'s stages hand one another: tokens, the
--- items the lexer cuts a template into, and the tree the parser makes of
--- them. They are all data with no behavior, in a module of their own so
--- that the stages stay apart (`lex`, `parse`, `context`, `codegen`) and
--- none imports another's internals. [`cosmic.template`] names the ones a
--- caller gives it.
--- @public

local record Types
  --- The two kinds of output a template makes. `html` escapes by the
  --- markup around each slot and returns an HTML value; `text` escapes
  --- nothing and returns a string.
  enum Mode
    "html"
    "text"
  end

  --- What an interpolation's value is made into where it lands.
  --- `plain` is any slot of a `text` template: it is spliced as it is.
  --- `text`, `rtext` (the text of `<title>` and `<textarea>`, which
  --- takes no markup), `ftext` (text inside `<svg>`, `<math>` or
  --- `<select>`, which takes no markup either), `attr`, `url` (a whole URL),
  --- `url_local` (a whole URL that must be a same-origin reference, in an
  --- attribute a dialect says so of), `urlpart` (a piece of one, after
  --- literal text), `json` (the whole value, a `SafeJson`), `selector`
  --- (an identifier after `#` or `.` in a CSS selector) and `url_trusted`
  --- (the whole `src` of a `<script>` or `href` of a `<link>`, a `SafeResourceUrl`
  --- alone) are the places a
  --- slot can stand in an `html` template (see `markup`).
  enum Slot
    "plain"
    "text"
    "rtext"
    "ftext"
    "attr"
    "url"
    "url_local"
    "urlpart"
    "json"
    "selector"
