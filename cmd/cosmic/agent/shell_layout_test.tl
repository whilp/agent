--- cmd.cosmic.agent.shell_layout: Claude Code's Bash commands laid out to be read, with the same shell words.

local ShellLayout = require("cmd.cosmic.agent.shell_layout")

-- Real commands from Claude Code sessions (2026-12-06), as the model wrote them.
local CORPUS <const> = {
  "cd /home/user/agent && git fetch -q origin cosmic-agent/main && git checkout -q -B claude/project-thread-6qkzzn FETCH_HEAD && git log --oneline -3 && ls cmd/cosmic/agent/ && find . -path ./node_modules -prune -o -name main.js -print | grep -i herdr",
  "export DISPLAY=:99; W=$(xdotool search --name herdr | head -1); xdotool windowsize $W 1400 900 windowmove $W 0 0; sleep 1; import -window root /tmp/s0.png",
  "ANTHROPIC_BASE_URL=http://127.0.0.1:8787 ANTHROPIC_API_KEY=sk-mock timeout 200 claude -p \"fix the bug\" --model haiku --output-format stream-json --verbose --allowedTools \"Bash\" < /dev/null > /tmp/cc/run2.jsonl 2>/tmp/cc/err2; echo exit $?",
  "git add app.py && git commit -m \"$(cat <<'EOF'\nFix add: it subtracted\n\nThe test expected 5.\nEOF\n)\" && git log --oneline -1",
  "for f in *.py; do echo \"== $f\"; python3 -m py_compile \"$f\" || echo \"bad: $f\"; done",
  "curl -s localhost:8765/api/items | python3 -c \"import json,sys; d=json.load(sys.stdin); print(len(d), sorted(d)[:3])\"",
  "cat > report.sh <<'EOF'\n#!/bin/sh\n# Print recent history and file sizes.\necho \"== log ==\"\ngit log --oneline -5\necho \"== sizes ==\"\ndu -h *.py | sort -h\nEOF\nchmod +x report.sh && ./report.sh",
  "python3 - <<'EOF'\nimport json, pathlib\nfiles = sorted(p.name for p in pathlib.Path('.').glob('*.py'))\nprint(json.dumps({'files': files, 'count': len(files)}, indent=2))\nEOF",
  "python3 -m pytest -q 2>&1 | tail -15",
  "sleep 1; curl -s localhost:8765 | head -5",
  "for i in $(seq 1 60); do echo \"line $i: $(date +%s%N | cut -c1-13)\"; done",
  "cd /home/user/agent/cmd/cosmic/agent && wc -l chat_entries.tl chat_kinds.tl chat_view.tl bridge.tl ../static/herdr/main.js && grep -n \"Bash\\|summar\" chat_kinds.tl chat_entries.tl bridge.tl | head -60",
  "if [ -f package.json ]; then npm ci && npm test; else echo \"no package.json\"; fi",
  "test -n \"$EVAL_ANTHROPIC_API_KEY\" && echo key ok; cat /mnt/project-files/herdr/cloud-herdr-as-user.sh | head -60",
  "(cd web && npm run build) 2>&1 | tail -20",
  "gh api repos/whilp/agent/pulls -f title='Fix add' -f head=fix-add -f base=main -f body=\"$(cat <<'EOF'\n## Summary\n- Fix add\nEOF\n)\"",
  "jq -r '.items[] | select(.status == \"failed\") | [.id, .name, .reason] | @tsv' results.json | sort | uniq -c",
  "ls -la ~/.claude/projects/ 2>/dev/null | head; which claude; claude --version 2>/dev/null; id hu",
  "while ! curl -sf localhost:8080/health >/dev/null; do sleep 0.5; done; echo up",
  "{ echo a; echo b; } > out.txt && cat out.txt",
  "time (for i in $(seq 1 5); do curl -s -o /dev/null -w '%{http_code} %{time_total}\\n' http://localhost:8080/; done)",
  "docker run --rm -it -v \"$PWD\":/work -w /work -e HOME=/tmp -e NODE_ENV=production --network host node:22-alpine sh -c 'npm ci && npm run build'",
  "tar -czf /tmp/backup-$(date +%Y%m%d).tar.gz --exclude=node_modules --exclude=.git -C /home/user project && ls -lh /tmp/backup-*.tar.gz",
}

local function test_each_command_keeps_its_shell_words()
  for _, command in ipairs(CORPUS) do
    local l = ShellLayout.layout(command)
    assert(l.read, "not read: " .. command)
    assert(#l.parts >= 1 and l.first ~= "")
    for _, part in ipairs(l.parts) do
      if part.label:match("^in ") == nil and part.label ~= "command" then
        assert(part.text ~= "")
      end
    end
  end
end

local function test_a_long_chain_breaks_one_step_a_line_and_lifts_cd()
  local l = ShellLayout.layout(CORPUS[1]!)
  assert(l.dir == "/home/user/agent" and l.parts[1]!.label == "in /home/user/agent")
  assert(l.parts[1]!.text == table.concat({
    "git fetch -q origin cosmic-agent/main &&",
    "  git checkout -q -B claude/project-thread-6qkzzn FETCH_HEAD &&",
    "  git log --oneline -3 &&",
    "  ls cmd/cosmic/agent/ &&",
    "  find . -path ./node_modules -prune -o -name main.js -print |",
    "    grep -i herdr",
  }, "\n"), l.parts[1]!.text)
  assert(l.first == "git fetch -q origin cosmic-agent/main")
end

local function test_a_command_with_many_paths_breaks_between_them_not_inside_one()
  local l = ShellLayout.layout("bin/cosmic test cmd/cosmic/agent/herdr_test.tl cmd/cosmic/agent/bridge_test.tl " ..
      "cmd/cosmic/agent/chat_view_test.tl 2>&1 | tail -1")
  assert(l.parts[1]!.text == table.concat({
    "bin/cosmic test cmd/cosmic/agent/herdr_test.tl \\",
    "    cmd/cosmic/agent/bridge_test.tl \\",
    "    cmd/cosmic/agent/chat_view_test.tl \\",
    "    2>&1 |",
    "  tail -1",
  }, "\n"), l.parts[1]!.text)
end

local function test_a_broken_chain_breaks_its_pipes_too()
  local l = ShellLayout.layout("ls -la && git log --oneline -3 && git status --short --branch && " ..
      "find . -name '*.py' | sort")
  assert(l.parts[1]!.text == table.concat({
    "ls -la &&",
    "  git log --oneline -3 &&",
    "  git status --short --branch &&",
    "  find . -name '*.py' |",
    "    sort",
  }, "\n"), l.parts[1]!.text)
  -- A pipe alone that fits stays on its line.
  assert(ShellLayout.layout("find . -name '*.py' | sort").parts[1]!.text == "find . -name '*.py' | sort")
end

local function test_a_long_semicolon_list_is_a_script()
  local l = ShellLayout.layout(CORPUS[2]!)
  assert(l.parts[1]!.text == table.concat({
    "export DISPLAY=:99",
    "W=$(xdotool search --name herdr | head -1)",
    "xdotool windowsize $W 1400 900 windowmove $W 0 0",
    "sleep 1",
    "import -window root /tmp/s0.png",
  }, "\n"), l.parts[1]!.text)
end

local function test_settings_and_flags_of_a_long_command_break()
  local l = ShellLayout.layout(CORPUS[3]!)
  assert(l.parts[1]!.text == table.concat({
    "ANTHROPIC_BASE_URL=http://127.0.0.1:8787 \\",
    "ANTHROPIC_API_KEY=sk-mock \\",
    "timeout 200 claude -p \"fix the bug\" \\",
    "    --model haiku \\",
    "    --output-format stream-json \\",
    "    --verbose \\",
    "    --allowedTools \"Bash\" \\",
    "    < /dev/null \\",
    "    > /tmp/cc/run2.jsonl \\",
    "    2> /tmp/cc/err2",
    "echo exit $?",
  }, "\n"), l.parts[1]!.text)
end

local function test_a_commit_message_heredoc_is_its_own_part()
  local l = ShellLayout.layout(CORPUS[4]!)
  assert(#l.parts == 2 and l.parts[2]!.label == "commit message")
  assert(l.parts[2]!.text == "Fix add: it subtracted\n\nThe test expected 5.")
  assert(l.parts[1]!.text == "git add app.py &&\n  git commit -m \"$(cat <<'EOF' …)\" &&\n  git log --oneline -1", l.parts[1]!.text)
end

local function test_a_loop_with_two_steps_opens_up()
  local l = ShellLayout.layout(CORPUS[5]!)
  assert(l.parts[1]!.text == table.concat({
    "for f in *.py; do",
    "  echo \"== $f\"",
    "  python3 -m py_compile \"$f\" || echo \"bad: $f\"",
    "done",
  }, "\n"), l.parts[1]!.text)
end

local function test_a_long_quoted_program_is_its_own_part()
  local l = ShellLayout.layout(CORPUS[6]!)
  assert(l.parts[1]!.text == "curl -s localhost:8765/api/items | python3 -c \"…\"", l.parts[1]!.text)
  assert(l.parts[2]!.label == "python3 -c" and l.parts[2]!.lang == "python")
  assert(l.parts[2]!.text == "import json,sys; d=json.load(sys.stdin); print(len(d), sorted(d)[:3])")
end

local function test_heredocs_are_named_by_what_they_feed()
  local file = ShellLayout.layout(CORPUS[7]!)
  assert(file.parts[1]!.text == "cat > report.sh <<'EOF' …\nchmod +x report.sh && ./report.sh", file.parts[1]!.text)
  assert(file.parts[2]!.label == "report.sh" and file.parts[2]!.lang == "sh")
  assert(file.parts[2]!.text:match("^#!/bin/sh\n") and file.parts[2]!.text:match("sort %-h$"))
  local py = ShellLayout.layout(CORPUS[8]!)
  assert(py.parts[1]!.text == "python3 - <<'EOF' …" and py.parts[2]!.label == "python3 input" and py.parts[2]!.lang == "python")
  local gh = ShellLayout.layout(CORPUS[16]!)
  assert(gh.parts[2]!.label == "body" and gh.parts[2]!.text == "## Summary\n- Fix add")
end

local function test_short_commands_stay_as_written()
  for _, k in ipairs({ 9, 10, 15, 20 }) do
    local l = ShellLayout.layout(CORPUS[k]!)
    assert(l.parts[1]!.text == CORPUS[k]!, l.parts[1]!.text)
  end
end

local function test_a_list_too_wide_keeps_a_loop_on_its_line()
  local l = ShellLayout.layout(CORPUS[19]!)
  assert(l.parts[1]!.text == "while ! curl -sf localhost:8080/health > /dev/null; do sleep 0.5; done\necho up", l.parts[1]!.text)
end

local function test_what_the_reader_does_not_know_shows_as_written()
  for _, command in ipairs({ "echo 'open", "case $x in a) echo a;; esac", "f() { echo hi; }; f", "cat <<EOF\nno end" }) do
    local l = ShellLayout.layout(command)
    assert(not l.read and #l.parts == 1 and l.parts[1]!.text == command and l.parts[1]!.label == "command")
  end
end

local function test_words_see_through_layout()
  local a = ShellLayout.words("a && b | c; d")
  local b = ShellLayout.words("a &&\n  b |\n    c\nd")
  assert(a ~= nil and b ~= nil and table.concat(a, " ") == table.concat(b, " "))
  assert(table.concat(ShellLayout.words("echo a  b")!, " ") ~= table.concat(ShellLayout.words("echo 'a  b'")!, " "))
end

local function test_flags_with_no_value_stay_on_the_line_before()
  local l = ShellLayout.layout(CORPUS[22]!)
  assert(l.parts[1]!.text:match("^docker run %-%-rm %-it \\\n    %-v ") ~= nil, l.parts[1]!.text)
  local tar = ShellLayout.layout(CORPUS[23]!)
  assert(tar.parts[1]!.text:match("^tar %-czf /tmp/backup%-%$%(date %+%%Y%%m%%d%)%.tar%.gz \\\n    %-%-exclude=node_modules \\\n") ~= nil, tar.parts[1]!.text)
end
