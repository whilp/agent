local ChatTerm = require("cmd.cosmic.agent.chat_term")
local DocThreads = require("cmd.cosmic.agent.doc_threads")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Term = require("cmd.cosmic.agent.term")

--- A bridge chat on a fake terminal a phone's width across: what it wrote, and the bytes to give it.
local record Fake
  written: mut {string}
  typed: mut {string}
  mut clock: integer
  mut columns: integer
end

local function chat(): ChatTerm.Chat, Fake
  local f: Fake = { written = {}, typed = {}, clock = 0, columns = 46 }
  local io: Term.Io = {
    write = function(text: string) f.written[#f.written + 1] = text end,
    read = function(_: integer): string? return table.remove(f.typed, 1) or "" end,
    size = function(): integer, integer return f.columns, 30 end,
    now = function(): integer return f.clock end,
    color = false,
  }
  return ChatTerm.new(Term.new(io, {}), Kinds.BRIDGE), f
end

--- How often `text` shows in all `f` wrote.
local function count(f: Fake, text: string): integer
  local all = table.concat(f.written)
  local n, at = 0, 1
  while true do
    local found = all:find(text, at, true)
    if found == nil then return n end
    n, at = n + 1, found + #text
  end
end

local PROMPT: Json.Value = { role = "user", content = "list the files" }
local CALL: Json.Value = { role = "assistant", content = { { type = "tool_use", id = "u1", name = "Bash",
  input = { command = "ls -la" } } } }
local RESULT: Json.Value = { role = "user", content = { { type = "tool_result", tool_use_id = "u1",
  content = "a.txt\nb.txt" } } }
local REPLY: Json.Value = { role = "assistant", content = { { type = "text", text = "Two **files**." } } }

local function test_each_entry_prints_once_and_a_run_waits_for_its_result()
  local c, f = chat()
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "working", messages = { PROMPT } })
  -- The first view prints the prompt, as no one typed it here.
  assert(count(f, "> list the files") == 1)
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "working", messages = { PROMPT, CALL } })
  assert(count(f, "▸ ") == 0, "a run prints once it ended")
  assert(count(f, "running ") >= 1, "the live area says what runs")
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "working", messages = { PROMPT, CALL, RESULT } })
  assert(count(f, "▸ ") == 1)
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "idle", messages = { PROMPT, CALL, RESULT, REPLY } })
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "idle", messages = { PROMPT, CALL, RESULT, REPLY } })
  assert(count(f, "▸ ") == 1 and count(f, "Two **files**.") == 1, table.concat(f.written))
  assert(count(f, "> list the files") == 1, "a prompt prints once")
end

local function test_a_number_answers_the_ask_on_screen()
  local c, f = chat()
  local ask: Json.Value = { n = 1, tool = "Bash", summary = "rm -rf build", code = { lang = "sh", text = "rm -rf build" },
    choices = { { label = "Allow", call = "/allow 1" }, { label = "Always", call = "/always 1" },
      { label = "Deny", call = "/deny 1" } }, typing = "Or type what to do instead" }
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "blocked", messages = { PROMPT, CALL }, ask = ask })
  assert(count(f, "1 Allow · 2 Always · 3 Deny") >= 1, table.concat(f.written))
  assert(ChatTerm.typed(c, "2") == "/always 1")
  assert(ChatTerm.typed(c, "keep it") == "keep it")
  -- The answer echoes as its label, typed here as a number or by another view as the call.
  local echo = c.term.echo
  assert(echo ~= nil and echo("2") == "Always" and echo("/deny 1") == "Deny" and echo("/deny 9") == "/deny 9")
  assert(echo("/deny 1 ") == "Deny", "a call with spaces around it is the call")
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "working", messages = { PROMPT, CALL } })
  assert(ChatTerm.typed(c, "2") == "2", "with no ask a number is a prompt")
end

local function test_a_turn_ends_with_its_line_and_an_error_says_why_once()
  local c, f = chat()
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "working", messages = { PROMPT } })
  f.clock = 3 * 1000000000
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "idle", messages = { PROMPT, REPLY }, model = "claude-opus-5-5" })
  assert(count(f, "Opus 5.5 · 3s") == 1, table.concat(f.written))
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "error", messages = { PROMPT, REPLY }, error = "boom" })
  ChatTerm.show(c, { terminal = "t7", cwd = "/", state = "error", messages = { PROMPT, REPLY }, error = "boom" })
  assert(count(f, "✗ ") == 1)
end

local function test_the_lines_typed_go_through_the_line_editor()
  local c, f = chat()
  f.typed[1] = "hi\127\127yo\r"
  local sent = Term.read(c.term, 0)
  assert(sent ~= nil and sent[1] == "yo", "backspace edits the line, as a phone's keyboard sends it")
end

local function test_a_doc_draws_in_place_of_the_log_and_lines_become_comments()
  local c, f = chat()
  local text = "# Plan\n\nShip the cache first.\n\nWhich store?\n"
  local d = DocThreads.new("/p/plan.md")
  local _ = DocThreads.prompt(d, "add a rollback section", text, 1)
  local _ = DocThreads.replied(d, "[re 1] Where should it go?", 2)
  ChatTerm.show(c, { terminal = "t1", cwd = "/p", state = "idle", messages = { PROMPT,
    { role = "assistant", content = { { type = "text", text = "log words" } } } } }, d)
  assert(count(f, "¶2  Ship the cache first.") == 1 and count(f, "¶3  Which store?") == 1)
  assert(count(f, "agent: Where should it go?") == 1 and count(f, "log words") == 0, "the doc, not the log")
  -- A thread's number replies, pN comments on a paragraph, and an empty Enter sends both as one prompt.
  assert(ChatTerm.typed(c, "1 after the plan") == "")
  assert(ChatTerm.typed(c, "p3 sqlite") == "")
  assert(count(f, "not sent: reply 1: after the plan") == 2, "drawn after each comment")
  local sent = ChatTerm.typed(c, "")
  local at = text:find("Which", 1, true)! - 1
  assert(sent == "[re 1] after the plan\n[note /p/plan.md " .. tostring(at) .. " " .. tostring((at + 12)) .. ' "Which store?"] sqlite', sent)
  assert(ChatTerm.typed(c, "") == "" and ChatTerm.typed(c, "/stop") == "/stop")
  assert(ChatTerm.typed(c, "[key k1]\n[re 1] ok") == "[key k1]\n[re 1] ok", "a frontend's lines go as they are")
end

--- The widest line in what `f` wrote since `from`, in characters.
local function widest(f: Fake, from: integer): integer
  local most = 0
  for i = from, #f.written do
    local text = (f.written[i]!:gsub("\27%[[%d;?]*%a", ""))
    for line in text:gmatch("[^\r\n]+") do
      most = math.max(most, utf8.len(line) or #line)
    end
  end
  return most
end

local function test_a_doc_fits_a_phone_and_draws_again_when_it_narrows()
  local c, f = chat()
  local text = "# Plan\n\nShould enterprise keys get a higher limit at launch, and how much higher?\n"
  local d = DocThreads.new("/p/plan.md")
  local _ = DocThreads.prompt(d, "[note /p/plan.md 8 20 \"Should enter\"] Propose an answer and ask me for the numbers.",
    text, 1)
  local _ = DocThreads.replied(d, "[re 1] I added a proposal. To set the numbers I need the contract limits. Can you send those?", 2)
  d.threads[1]!.moved = true
  ChatTerm.show(c, { terminal = "t1", cwd = "/p", state = "idle", messages = {} }, d)
  local _ = ChatTerm.typed(c, "1 Contracts say 2,000 a minute and the top key peaks at 1,400.")
  assert(widest(f, 1) <= 46, "every line fits 46 columns: " .. tostring(widest(f, 1)))
  local before = #f.written
  ChatTerm.resized(c)
  assert(#f.written == before, "the same size draws nothing")
  f.columns = 30
  ChatTerm.resized(c)
  assert(#f.written > before and widest(f, before + 1) <= 30, "narrower, drawn again to fit")
end
