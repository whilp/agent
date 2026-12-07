-- The layers of a chat: the agent knows no frontend, the bridge knows no herdr, and only herdr's own modules do.
-- doc/guides/internal/chat-protocol.md is what the bridge writes; doc/guides/internal/herdr-contract.md the herdr kit's own parts.

local Fs = require("cosmic.fs")
local Test = require("cosmic.test")

Test.policy{ grants = { { path = "cmd/cosmic/agent", letters = "r" }, { path = "cosmic/agent", letters = "r" } } }

-- The modules each layer may not require, and the words its code may not hold.
local HERDR_MODULES <const> = { "cmd.cosmic.agent.herdr", "cmd.cosmic.agent.herdr_view", "cmd.cosmic.agent.herdr_schema",
  "cmd.cosmic.agent.fronts" }

local function source(path: string): string
  local text, why = Fs.read(path)
  assert(text ~= nil, path .. ": " .. tostring(why))
  return text
end

local function requires(text: string, module: string): boolean
  return text:find('require("' .. module .. '")', 1, true) ~= nil
end

-- The agent (the session and cosmic's agent library) requires no frontend's module and reads no frontend's
-- environment: its host gives it what a frontend gives (Session.Host).
local function test_the_agent_knows_no_frontend()
  local files: mut {string} = { "cmd/cosmic/agent/session.tl" }
  for _, name in ipairs(assert(Fs.list("cosmic/agent"))) do
    if name:match("%.tl$") ~= nil and name:match("_test%.tl$") == nil then
      files[#files + 1] = "cosmic/agent/" .. name
    end
  end
  for _, path in ipairs(files) do
    local text = source(path)
    for _, module in ipairs(HERDR_MODULES) do
      assert(not requires(text, module), path .. " requires " .. module)
    end
    assert(not requires(text, "cmd.cosmic.agent.chat_files"), path .. " writes a chat's files")
    assert(text:find("HC_TERMINAL_ID", 1, true) == nil, path .. " reads herdr's environment")
  end
end

-- The bridge and the chat protocol's modules name no herdr: the bridge picks its front through Fronts alone. Every
-- module that opens a front (Fronts.open: each kind's chat, a new kind's too) is the bridge's, found by that require.
local function test_the_bridge_knows_no_herdr()
  local paths: mut {string} = {}
  local listed: mut {string: boolean} = {}
  for _, name in ipairs({ "bridge", "bridge_state", "term_input", "cosmic_chat", "chat_view", "chat_entries", "chat_kinds", "chat_files", "front",
      "host_calls", "paste", "chat_schema" }) do
    local path = "cmd/cosmic/agent/" .. name .. ".tl"
    paths[#paths + 1] = path
    listed[path] = true
  end
  for _, name in ipairs(assert(Fs.list("cmd/cosmic/agent"))) do
    local path = "cmd/cosmic/agent/" .. name
    if name:match("%.tl$") ~= nil and name:match("_test%.tl$") == nil and name ~= "init.tl" and listed[path] == nil and
        requires(source(path), "cmd.cosmic.agent.fronts") then
      paths[#paths + 1] = path
    end
  end
  for _, path in ipairs(paths) do
    local text = source(path)
    assert(not requires(text, "cmd.cosmic.agent.herdr"), path .. " requires herdr")
    assert(not requires(text, "cmd.cosmic.agent.herdr_view"), path .. " requires herdr's view")
    assert(text:find("HC_TERMINAL_ID", 1, true) == nil, path .. " reads herdr's environment")
  end
end
