--- Syntax highlighting for the page of `cosmic agent serve` ([`cmd.cosmic.agent.web.highlight`]).

local Html = require("cosmic.html")
local Markup = require("cmd.cosmic.agent.web.highlight")

--- The module's functions, each giving the markup's text.
local Highlight = {
  code = function(lang: string, text: string): string return Html.raw(Markup.code(lang, text)) end,
  diff_line = function(line: string, lang?: string): string
    return Html.raw(Markup.diff_line(line, lang))
  end,
  markdown = function(html: string): string return Html.raw(Markup.markdown(Html.trust(html))) end,
  lang_of = Markup.lang_of,
}

local function test_teal_is_colored_by_the_lexer_and_escaped()
  local html = Highlight.code("teal", 'local s = "<a>" -- a note\nprint(#s, true, Host.read(1.5))')
  assert(html == '<span class="k">local</span> s = <span class="s">&quot;&lt;a&gt;&quot;</span> <span class="c">-- a note</span>\n' ..
      '<span class="f">print</span>(#s, <span class="n">true</span>, <span class="t">Host</span>.<span class="f">read</span>(' ..
      '<span class="n">1.5</span>))', html)
  -- A source the lexer cannot read whole is shown whole all the same.
  assert(Highlight.code("lua", 'x = "open'):find("open", 1, true) ~= nil)
end

local function test_a_diff_json_and_shell_and_any_other_language()
  assert(Highlight.code("diff", "@@ -1 +1 @@\n-a\n+b\n c") ==
      '<span class="rows"><span class="row hunk">@@ -1 +1 @@\n</span><span class="row del"><span class="mk">-</span>a\n</span>' ..
      '<span class="row add"><span class="mk">+</span>b\n</span><span class="row"><span class="mk"> </span>c\n</span></span>')
  assert(Highlight.code("json", '{"a": [1, true, "x"]}') ==
      '{<span class="p">&quot;a&quot;</span>: [<span class="n">1</span>, <span class="n">true</span>, <span class="s">&quot;x&quot;</span>]}')
  assert(Highlight.code("sh", "$ echo 'hi' # say") ==
      '<span class="c">$ </span>echo <span class="s">&#39;hi&#39;</span> <span class="c"># say</span>', Highlight.code("sh", "$ echo 'hi' # say"))
  assert(Highlight.code("cobol", "<x>") == "&lt;x&gt;")
end

local function test_a_diff_of_a_known_language_colors_each_lines_code()
  assert(Highlight.lang_of("src/a.TL") == "teal" and Highlight.lang_of("x.json") == "json" and Highlight.lang_of("README") == nil)
  local added = Highlight.diff_line("+local n = 5", "teal")
  assert(added == '<span class="row add"><span class="mk">+</span><span class="k">local</span> n = <span class="n">5</span>\n</span>', added)
  local same = Highlight.diff_line(" end", "teal")
  assert(same == '<span class="row"><span class="mk"> </span><span class="k">end</span>\n</span>', same)
  assert(Highlight.diff_line("@@", "teal") == '<span class="row hunk">@@\n</span>')
  assert(Highlight.diff_line("-x <y>") == '<span class="row del"><span class="mk">-</span>x &lt;y&gt;\n</span>')
  assert(Highlight.diff_line("diff --git a b") == '<span class="row">diff --git a b\n</span>')
end

local function test_raw_markdown_is_colored_and_its_fences_by_their_language()
  local html = Highlight.code("md", "# Title <x>\n- a `b` **c** [d](e)\n> q\n```lua\nlocal x\n```\nplain *em*")
  local want = '<span class="h"># Title &lt;x&gt;</span>\n' ..
    '<span class="k">- </span>a <span class="s">`b`</span> <span class="b">**c**</span> <span class="p">[d]</span><span class="u">(e)</span>\n' ..
    '<span class="c">&gt; q</span>\n<span class="c">```lua</span>\n<span class="k">local</span> x\n<span class="c">```</span>\n' ..
    'plain <span class="i">*em*</span>'
  assert(html == want, html)
  assert(Highlight.lang_of("README.md") == "markdown")
  assert(Highlight.diff_line("+## New", "markdown") == '<span class="row add"><span class="mk">+</span><span class="h">## New</span>\n</span>')
end

local function test_markdowns_blocks_of_a_known_language_are_colored()
  local html = Highlight.markdown('<pre><code class="language-lua">local x = &quot;&amp;&lt;&quot;\n</code></pre>' ..
      '<pre><code class="language-cobol">MOVE</code></pre>')
  assert(html:find('<code class="language-lua hl"><span class="k">local</span> x = <span class="s">&quot;&amp;&lt;&quot;</span>', 1, true) ~= nil, html)
  assert(html:find('<code class="language-cobol">MOVE</code>', 1, true) ~= nil, html)
end
