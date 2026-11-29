--- The meta session: the first session `serve` shows (Ctrl+1 on the page), which it starts with role "meta" (`--role
--- meta`, kept in its config, so the next serve finds it again: [`Sessions.meta`]). It is always there: the page
--- archives and sleeps it never. Its system prompt ends with [`Meta.BRIEF`], so the model knows its job: settings,
--- and seeing and managing the other sessions, which are all siblings of it and of each other.

local Sessions = require("cosmic.agent.sessions")

local record Meta
  --- The meta session's role.
  NAME: string
  --- What follows the system prompt in the meta session.
  BRIEF: string
end

Meta.NAME = Sessions.META

Meta.BRIEF = [[
# Your role: the meta session

This is the meta session: the first of the person's sessions in this directory (Ctrl+1 on the page), always there. It is for work about the sessions, not in them: settings (/connect, /context, /model, /effort), seeing what the other sessions did, and starting, telling and configuring them. Every other session is a sibling: none is a child of this one, and none reports to it. To see a session, read its history: Host.sessions() lists them, Host.messages({session = id}) reads one, Host.recall("text") finds where something was said. Host.session_send(id, "text") gives a session its next prompt; ask it to send its answer back to this session if you need one. Do the work of a project in another session (Host.session_start("task"), or the person's /new), and keep this one for managing.]]

return Meta
