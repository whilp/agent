local Lines = require("cmd.cosmic.agent.lines")

local function joined(words: {string}): string
  return table.concat(words, " ")
end

local function test_from_serve_drops_serve_options_and_keeps_the_rest()
  local got = Lines.from_serve("/t/cosmic", { "agent", "serve", "--port", "9", "--open", "--commands", "--sandbox=write",
    "--restart-file", "/r", "--session", "4", "--manager" })
  assert(joined(got.root) == "/t/cosmic agent rpc --commands --sandbox=write --session 4", joined(got.root))
  assert(joined(got.child) == "/t/cosmic agent rpc --commands --sandbox=write --new", joined(got.child))
end

local function test_meta_names_the_session_or_a_new_one()
  local root = { "c", "agent", "rpc", "--commands", "--session", "4", "--role", "tutorial" }
  assert(joined(Lines.meta(root, 7)) == "c agent rpc --commands --session 7 --role meta --children")
  assert(joined(Lines.meta(root, nil)) == "c agent rpc --commands --new --role meta --children")
end

local function test_start_a_sibling_names_its_root()
  local child = { "c", "agent", "rpc", "--commands", "--new" }
  assert(joined(Lines.start(child, { config = {}, under = 3 })) == "c agent rpc --commands --new --root 3")
  assert(joined(Lines.start(child, { id = 8, config = {}, under = 3 })) == "c agent rpc --commands --session 8 --root 3")
  assert(joined(Lines.start(child, { config = {}, under = 0 })) == "c agent rpc --commands --new")
end

local function test_start_a_meta_session_lists_its_children()
  local child = { "c", "agent", "rpc", "--new" }
  local got = joined(Lines.start(child, { config = { role = "meta" }, project = 2, under = 5 }))
  assert(got:find("--children --project 2", 1, true) ~= nil and got:find("--root", 1, true) == nil, got)
end

local function test_start_applies_the_config_over_the_flags()
  local child = { "c", "agent", "rpc", "--model", "a", "--new" }
  local got = joined(Lines.start(child, { config = { model = "b" } }))
  assert(got:find("--model b", 1, true) ~= nil and got:find("--model a", 1, true) == nil, got)
end
