--- The frontend a chat reports to, whatever it is: what the chat does ([`Front.status`]), how to start it again after
--- the frontend loses it, and when not to. herdr is one ([`Herdr.direct`] makes its front: OSC 7501 and
--- 7577); a chat with no frontend that listens has [`Front.none`]. A chat in a sandbox that passes no reports writes
--- them as lines ([`Front.lines`]) that the process outside gives its real front ([`Front.relay`]).
---
---     local said: {string} = {}
---     local front = Front.lines(function(line: string) table.insert(said, line) end)
---     front.status("working")
---     assert(said[1] == "status working\n")

local Codec = require("cosmic.codec")

local record Front
  --- What a chat is doing, as a frontend shows it. idle after a turn shows as done until the person looks; clear: the
  --- chat ended.
  enum State "idle" "working" "blocked" "error" "clear" end

  --- What a chat is blocked on, where it says: a permission to grant, or a question to answer.
  enum Waits "permission" "question" end

  --- Reports `state`, with `msg` where given (why it failed, what it asks) and, blocked, what it waits on (`kind`).
  status: function(state: Front.State, msg?: string, kind?: Front.Waits)
  --- Asks the frontend to start the chat of session `id` again where it loses it.
  resume: function(id: integer)
  --- Asks the frontend to start the chat with the command line `argv` (program first) from now on, where it loses
  --- it: a backend whose agent names its session only once it starts (a service's CreateSession) tells it the
  --- session it made.
  again: function(argv: {string})
  --- Asks the frontend not to start the chat again.
  forget: function()
  --- Names the chat where the frontend shows a terminal's title (herdr's lists and its phone app).
  title: function(text: string)
end

--- A front that hears nothing.
function Front.none(): Front
  return {
    status = function(_: Front.State, _?: string, _?: Front.Waits) end,
    resume = function(_: integer) end,
    again = function(_: {string}) end,
    forget = function() end,
    title = function(_: string) end,
  }
end

--- The reports of a chat that cannot make them itself (a sandbox that passes no terminal controls, no token to sign
--- with), as lines `append` adds to a file the process outside reads ([`Front.relay`]). A line is
--- `status <state> [<msg in base64> or -] [<kind>]`, `resume <id>`, `forget` or `title <text in base64>`.
function Front.lines(append: function(line: string)): Front
  return {
    status = function(state: Front.State, msg?: string, kind?: Front.Waits)
      local said = if msg ~= nil and msg ~= "" then Codec.base64(msg) else "-" end
      append("status " .. state .. " " .. said .. (if kind ~= nil then " " .. kind else "" end) .. "\n")
    end,
    resume = function(id: integer) append("resume " .. tostring(id) .. "\n") end,
    -- A held chat never names a command line of its own: the process outside starts only `chat --session <id>`.
    again = function(_: {string}) end,
    forget = function() append("forget\n") end,
    title = function(text: string) append("title " .. Codec.base64(text) .. "\n") end,
  }
end

--- What reads a file of lines a part at a time: each call takes the bytes appended since the last, and gives `each`
--- every whole line among them.
function Front.each_line(each: function(line: string)): function(data: string)
  local tail = ""
  return function(data: string)
    local text = tail .. data
    local last = text:match(".*()\n")
    if last == nil then
      tail = text
      return
    end
    tail = text:sub(last + 1)
    for line in text:sub(1, last - 1):gmatch("[^\n]+") do
      each(line)
    end
  end
end

--- What reads the lines of [`Front.lines`] for `to`: each call takes the bytes appended since the last, and reports
--- each whole line among them. A line it does not know is dropped; resume takes nothing but a session's number, so
--- the chat names no command of its own.
---
---     local got: {string} = {}
---     local to: Front = { status = function(s: Front.State, _?: string) table.insert(got, s) end,
---       resume = function(_: integer) end, again = function(_: {string}) end, forget = function() end,
---       title = function(_: string) end }
---     local relay = Front.relay(to)
---     relay("status blo")
---     relay("cked\n")
---     assert(got[1] == "blocked")
function Front.relay(to: Front): function(data: string)
  local states: {string: Front.State} = { idle = "idle", working = "working", blocked = "blocked", error = "error",
    clear = "clear" }
  return Front.each_line(function(line: string)
    local word, matched = line:match("^(%S+)%s*(.-)$")
    local rest = matched or ""
    if word == "status" then
      local said, msg, waits = rest:match("^(%S+)%s*(%S*)%s*(%S*)$")
      local state = if said ~= nil then states[said] else nil end
      local kind: Front.Waits? = if waits == "permission" then "permission" elseif waits == "question" then
        "question" else nil end
      if state ~= nil then
        to.status(state, (if msg ~= "" and msg ~= "-" then Codec.unbase64(msg or "") else nil end), kind)
      end
    elseif word == "resume" then
      local id = math.tointeger(tonumber(rest))
      if id ~= nil and rest:match("^%d+$") ~= nil then to.resume(id) end
    elseif word == "forget" then
      to.forget()
    elseif word == "title" and rest:match("^%S+$") ~= nil then
      local text = Codec.unbase64(rest)
      if text ~= nil then to.title(text) end
    end
  end)
end

return Front
