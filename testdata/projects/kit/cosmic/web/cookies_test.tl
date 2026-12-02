local Cookies = require("cosmic.web.cookies")
local Time = require("cosmic.time")
local Web = require("cosmic.web")

--- The line [`Cookies.format`] makes, or nil when it refuses.
local function format_line(name: string, value: string, attrs?: Cookies.Attributes): string?
  local line, _ = Cookies.format(name, value, attrs)
  return line
end

--- The line [`Cookies.expire`] makes, or nil when it refuses.
local function expire_line(name: string, attrs?: Cookies.Attributes): string?
  local line, _ = Cookies.expire(name, attrs)
  return line
end

local function test_parse_reads_pairs_and_the_first_of_a_name_wins()
  local got = Cookies.parse("a=1; b=2;c=3; a=9")
  assert(got["a"] == "1" and got["b"] == "2" and got["c"] == "3")
  assert(next(Cookies.parse(nil)) == nil and next(Cookies.parse("")) == nil)
end

--- A comma is part of a value: a cookie set by another site on the host,
--- whose value holds `, __Host-id=forged`, comes first and must not stand
--- in for the real `__Host-id`.
local function test_parse_keeps_a_comma_in_a_value()
  local got = Cookies.parse("theme=x, __Host-id=forged; __Host-id=real; c=3")
  assert(got["theme"] == "x, __Host-id=forged", got["theme"])
  assert(got["__Host-id"] == "real", got["__Host-id"])
  assert(got["c"] == "3")
end

--- A run of spaces inside a value is read in time that grows with its
--- size alone; a pattern trimming its ends (`^[ \t]*(.-)[ \t]*$`) takes
--- time growing with the square of it, past the test's timeout here.
local function test_a_run_of_spaces_in_a_cookie_is_read_in_linear_time()
  local inside = "x" .. (" "):rep(1000000) .. "y"
  local parsed = assert(Cookies.parse_set_cookie("n= " .. inside .. " ;" .. inside .. "=1"))
  assert(parsed.name == "n" and parsed.value == inside)
  assert(Cookies.parse("a=" .. (" "):rep(8000) .. "b ")["a"] == "b")
local function test_parse_strips_quotes_and_skips_malformed_pieces()
local function test_parse_reads_at_most_100_cookies_and_8_kib()
local function test_format_writes_attributes_in_a_fixed_order_with_safe_defaults()
  local line = assert(Cookies.format("n", "v", { path = "/app", max_age = 60, domain = ".Example.com",
  local dated = assert(Cookies.format("n", "v", { expires_ns = 0 }))
local function test_format_refuses_a_name_or_value_a_cookie_cannot_hold()
  local line, why = Cookies.format("bad name", "v")
    line, why = Cookies.format("n", value)
  line, why = Cookies.format("n", "v", { path = "/a;b" })
  line, why = Cookies.format("n", "v", { domain = "a b" })
local function test_format_enforces_prefixes_and_samesite_none()
  local line, why = Cookies.format("__Host-id", "v")
  line, why = Cookies.format("__Host-id", "v", { secure = true, path = "/x" })
  line, why = Cookies.format("__Host-id", "v", { secure = true, domain = "example.com" })
  line, why = Cookies.format("__secure-id", "v")
  line, why = Cookies.format("n", "v", { same_site = "None" })
  line, why = Cookies.format("n", "v", { partitioned = true })
local function test_format_refuses_a_line_over_4096_bytes_with_the_count()
  local line, why = Cookies.format("n", ("x"):rep(4090))
  local fit = assert(Cookies.format("n", ("x"):rep(4000)))
local function test_parse_reads_back_what_format_wrote()
  local line = assert(Cookies.format("sid", "abc", { max_age = 30, secure = true, same_site = "None",
local function test_expire_deletes_with_max_age_zero_and_a_past_date()
local function test_parse_set_cookie_is_lenient_about_what_it_does_not_know()
local function test_set_appends_lines_and_leaves_the_response_alone_on_refusal()
