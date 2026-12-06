--- What a chat asks of its host that the agent cannot do itself: the terminals around it, which a frontend gives
--- ([`cosmic.agent.host.terminals`] and the rest, as cosmic.agent.tools' `terminals`). Unheld, the host answers in the chat's own
--- process. Held in a sandbox, each call goes as a JSON line to a file ([`HostCalls.asking`]) that the process outside
--- answers ([`HostCalls.answering`]), each answer a file of its own. The agent sees only the calls and their answers,
--- never which frontend answers them.

local ChatView = require("cmd.cosmic.agent.chat_view")
local Failure = require("cosmic.failure")
local Front = require("cmd.cosmic.agent.front")
local Json = require("cosmic.json")

local record HostCalls
  --- What answers one call `name` with `args`: its answer, or nil and why.
  type Ask = function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
  --- What serves a chat's host calls (cosmic.agent.tools' `terminals`): a wait ends where `stopped` says the person
  --- stopped the turn.
  type Serve = function(name: string, args: {string: Json.Value}, stopped?: function(): boolean): (Json.Value) | (nil, Failure)

  --- What a held chat asks its host through ([`HostCalls.asking`]): the process outside its sandbox answers ([`HostCalls.answering`]).
  record Asking
    --- Adds a line to the calls file ([`HostCalls.calls_path`]).
    append: function(line: string)
    --- The file at `path`, or nil where it is not there yet.
    read: function(path: string): string?
    remove: function(path: string)
    --- Where the answer to call `id` lands ([`HostCalls.answer_path`]).
    answer_path: function(id: string): string
    --- A call's id, unique among this chat's.
    id: function(): string
    sleep: function(ns: integer)
    --- Nanoseconds on a clock that only goes forward.
    clock: function(): integer
  end

end

-- How long a call waits for its answer, and how often it looks.
local ANSWER_NS <const> = 30 * 1000000000
local LOOK_NS <const> = 20 * 1000000

--- Where held chat `name` asks its host calls, a JSON line each ([`HostCalls.asking`]), under `data` (the cosmic data
--- directory), which the chat may write.
function HostCalls.calls_path(data: string, name: string): string
  return data .. "/agent/chat-calls/" .. ChatView.base_name(name) .. ".calls"
end

--- Where the answer to that chat's call `id` lands.
function HostCalls.answer_path(data: string, name: string, id: string): string
  return data .. "/agent/chat-calls/" .. ChatView.base_name(name) .. "." .. id .. ".answer"
end

--- What asks a held chat's host calls ([`cosmic.agent.host.terminals`] and the rest): each goes as a line to the calls file, and
--- the answer comes back as a file of its own ([`HostCalls.answering`]).
function HostCalls.asking(o: HostCalls.Asking): HostCalls.Ask
  local function ask(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local id = o.id()
    local call: {string: Json.Value} = { id = id, name = name, args = args }
    local line, _ = Json.encode(call)
    if line == nil then return nil, Failure.new(name .. ": the call is no JSON") end
    o.append(line .. "\n")
    local path = o.answer_path(id)
    local deadline = o.clock() + ANSWER_NS
    while o.clock() < deadline do
      local text = o.read(path)
      if text ~= nil and text ~= "" then
        o.remove(path)
        local answer = Json.object_of((Json.decode(text))) or {}
        local trouble = answer["error"]
        if trouble is string then return nil, Failure.new(name .. ": " .. trouble) end
        local ok = answer["ok"]
        if ok == nil then return nil, Failure.new(name .. ": the host answered nothing") end
        return ok
      end
      o.sleep(LOOK_NS)
    end
    return nil, Failure.new(name .. ": the host gave no answer in 30 s")
  end
  return ask
end

--- What answers a held chat's host calls, outside its sandbox: each call takes the bytes the chat added to its calls
--- file since the last, serves each whole line among them with `serve` (a frontend's), and gives `write` the
--- call's id and its answer, `{"ok": ...}` or `{"error": why}`.
function HostCalls.answering(serve: function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, string),
                             write: function(id: string, answer: string)): function(data: string)
  return Front.each_line(function(line: string)
    local call = Json.object_of((Json.decode(line))) or {}
    local id, name = call["id"], call["name"]
    if not (id is string) or id:match("^[%w-]+$") == nil or not (name is string) then return end
    local got, why = serve(name, Json.object_of(call["args"]) or {})
    local reply: {string: Json.Value} = if got ~= nil then { ok = got } else { error = why } end
    local encoded, _ = Json.encode(reply)
    write(id, encoded or "{\"error\":\"no JSON\"}")
  end)
end

return HostCalls
