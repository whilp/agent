--- doc/guides/herdr-contract.md holds to its schema what cosmic makes for the herdr kit: views of a chat and of a
--- bridge, the live file, the layout's props, and what `wait` and `attach` print. The page's own doctest holds its
--- examples to it. Each object of the schema is closed, so a field cosmic adds and the page lacks fails here.

local Assets = require("cosmic.web.assets")
local Attach = require("cmd.cosmic.agent.attach")
local Bridge = require("cmd.cosmic.agent.bridge")
local Fs = require("cosmic.fs")
local Herdr = require("cmd.cosmic.agent.herdr")
local Json = require("cosmic.json")
local JsonSchema = require("cosmic.jsonschema")
local Test = require("cosmic.test")

local PAGE <const> = "doc/guides/herdr-contract.md"
local KIT <const> = "cmd/cosmic/static/herdr"

Test.policy{ grants = { { path = "doc/guides/herdr-contract.md", letters = "r" },
  { path = "cmd/cosmic/static/herdr", letters = "r" } } }

--- The page's schema: the doctest's file block contract/schema.json.
local function defs_of(): {string: Json.Value}
  local text = assert(assert(Fs.read(PAGE)):match("\n```teal file=contract/schema%.json\n(.-)\n```"),
    PAGE .. " has no contract/schema.json block")
  local schema = Json.decode_object(text)!
  assert(JsonSchema.compile(schema))
  return assert(Json.object_of(schema["$defs"]))
end

local DEFS <const> = defs_of()

--- Holds `value` (JSON text, a null kept as one, or a value) to part `name`, or fails naming where it breaks.
local function holds(name: string, value: Json.Value, what: string)
  assert(DEFS[name] ~= nil, PAGE .. " defines no part " .. name)
  local part = assert(JsonSchema.compile({ ["$ref"] = "#/$defs/" .. name, ["$defs"] = DEFS }))
  local checked = value
  if value is string then
    local decoded, bad = Json.decode(value, { null_value = Json.null })
    assert(decoded ~= nil, what .. " is no JSON: " .. tostring(bad))
    checked = decoded
  end
  local ok, why = part:check(checked)
  assert(ok, what .. " is no " .. name .. ": " .. tostring(why and why.path) .. " " .. tostring(why and why.message))
end

local COPY <const> = "/home/me/.local/share/cosmic/agent/herdr-files/1-1/shot.png"

local function use(id: string, name: string, input: {string: Json.Value}): Json.Value
  return { type = "tool_use", id = id, name = name, input = input }
end

local function test_a_chats_views_are_the_contracts()
  -- Each kind of entry: a prompt with files, prose and code, runs that pass and fail, a picture, herdr's note about a
  -- helper, a permission answered in words, and a run still going.
  local messages: {Json.Value} = {
    { role = "user", content = Json.array({ { type = "text", text = "[attached image " .. COPY ..
        " (PNG, 1280x800, 20 KB)]\n[attached text /a/n.md (1 KB)]\n<attached path=\"/a/n.md\">\n# x\n</attached>\n" ..
        "[attached file /a/b.bin (2 MB, not text)]\nfix the cookie" },
      { type = "image", source = { type = "base64", media_type = "image/png", data = "AAAA" } } }) },
    { role = "assistant", content = Json.array({ { type = "text", text = "Looking:\n```lua\nlocal x = 1\n```\nNext." },
      use("a", "run", { code = "print(1)", reply = "Done." }), use("b", "run", { code = "error('x')" }) }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "a", content = "1\n" },
      { type = "tool_result", tool_use_id = "b", content = "x", is_error = true } }) },
    { role = "assistant", content = Json.array({ { type = "image", source = { type = "base64",
      media_type = "image/png", data = "AAAA" } } }) },
    { role = "user", content = "<hc>t9 fixer exited (exit 0). Read: hc read t9</hc>" },
    { role = "assistant", content = Json.array({ use("c", "Bash", { command = "rm -rf build",
      description = "Clear the build" }) }) },
    { role = "user", content = Json.array({ { type = "tool_result", tool_use_id = "c", is_error = true,
      content = "The person denied this: use make clean" } }) },
    { role = "assistant", content = Json.array({ use("d", "run", { code = "os.exit(0)" }) }) },
  }
  local asked: {string: Json.Value} = { c = { answer = "denied", said = "use make clean", at = 9 } }
  -- Through Herdr.open, so the view carries the perf it writes.
  local wrote: mut {string: string} = {}
  local here = assert(Herdr.open({ env = function(_: string): string? return "box/t7" end, dir = "/v",
    report = Herdr.direct({ put = function(_: string) end, pid = 1, program = "cosmic", cwd = "/" }),
    time = function(): integer return 1796528000 end, clock = function(): integer return 0 end,
    write = function(path: string, data: string): boolean
      wrote[path] = data
      return true
    end }))
  for _, state in ipairs({ "working", "idle", "error", "ended" }) do
    here.show({ terminal = "box/t7", session = 4, cwd = "/src/shop", model = "claude-sonnet-4-5", effort = "high",
      state = state, error = "no key", note = "stopped", messages = messages,
      ats = { 100, 101, 102, 103, 104, 105, 106, 107 }, asked = asked, dropped = 2, context = 52000,
      target = 250000, live = if state == "working" then "Here:\n```sh\nls" else nil end }, true)
    holds("view", assert(wrote["/v/box_t7.json"]), state .. " view")
  end
  holds("live", Herdr.live("Here:\n```sh\nls", 3, 1796528000300), "a live file")
  holds("live", Herdr.live("a\n```sh\nls\n```\n", 4, 1796528000400), "a closed live file")
  holds("view", Herdr.view({ terminal = "t1", cwd = "/", state = "idle", messages = {} }, 1), "a new chat")
end

local function test_a_bridges_views_with_an_ask_are_the_contracts()
  local s = Bridge.new("2f1c0e7a-0000-4000-8000-000000000000")
  local _ = Bridge.typed(s, "write it")
  local function asks(tool: string, input: {string: Json.Value})
    local _, _ = Bridge.take(s, assert(Json.encode({ type = "control_request", request_id = tool, request = {
      subtype = "can_use_tool", tool_name = tool, input = input,
      permission_suggestions = { { type = "addRules", behavior = "allow", destination = "localSettings" } } } })))
  end
  asks("Bash", { command = "echo hi > f.txt", description = "Write f.txt" })
  asks("AskUserQuestion", { questions = { { question = "Which?", options = { { label = "Red" }, { label = "Blue" } } } } })
  for i = 1, 2 do
    local ask = Bridge.ask_view(s)
    assert(ask ~= nil, tostring(i))
    holds("view", Herdr.view({ terminal = "t4", cwd = "/src", state = "working", messages = s.messages, ats = s.ats,
      asked = s.asked, title = s.title, ask = ask, program = "cosmic" }, 1), "a bridge view")
    local _ = Bridge.typed(s, "/allow")
  end
end

local function test_the_kits_layout_props_are_the_contracts_and_the_mod_names_no_path_of_cosmics()
  local files: mut {string: string} = {}
  for _, name in ipairs({ "main.js", "sky.js", "mod.json", "icon.svg", "toast.js", "toast.json", "layout.json",
      "pierre-dark-colorblind.json", "github-dark-colorblind.json", "IBMPlex-OFL.txt" }) do
    files[name] = assert(Fs.read(KIT .. "/" .. name))
  end
  files["IBMPlexSans-Variable.ttf"], files["IBMPlexMono-Regular.ttf"] = "ttf", "ttf"
  local layout = ""
  local kit = assert(Herdr.kit(Assets.memory(files), "/home/me/.local/share/cosmic/agent/herdr", "cosmic"))
  for _, f in ipairs(kit) do
    if f.path == "layouts/cosmic.json" then layout = f.text end
  end
  local root = Json.decode_object(layout)!
  local block = assert(Json.object_of(assert(Json.array_of(root["children"]))[1]))
  local content = assert(Json.object_of(block["content"]))
  assert(content["mod"] == "cosmic")
  holds("layout_props", content["props"]!, "the layout's props")
  -- The mod knows cosmic only through the contract: no path of cosmic's, no words of herdr's meant for the model.
  for _, below in ipairs({ "/agent/", ".local/share", "hc read" }) do
    assert(files["main.js"]!:find(below, 1, true) == nil, "main.js reaches below the contract: " .. below)
  end
end

local function test_what_wait_and_attach_print_is_the_contracts()
  holds("wait", Herdr.changes("/d", { ["t3.json"] = 20, ["t3.live.json"] = 10 }, 30, 10), "wait")
  holds("wait", assert(Json.encode(Herdr.changes("/d", {}, 30))), "an empty wait")
  local png = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\5\0\0\0\3\32"
  local staged = Attach.staged({ COPY, "/a/n.md" }, function(path: string, _: integer): string?, string
    return if path == COPY then png else "words" end, ""
  end)
  holds("attach", assert(Json.encode(staged)), "attach")
  local first = assert(Json.object_of(assert(Json.array_of(staged["files"]))[1]))
  assert(first["width"] == 1280 and first["height"] == 800 and first["asset"] == "cosmic-files/1-1/shot.png",
    assert(Json.encode(first)))
end
