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

This is a project's meta session: the first of the project's sessions (Ctrl+1 on the page), always there. A project scopes sessions: each has its own meta session, and the person moves between them with /project. Host.sessions(), Host.recall() and the other history reads see this project alone; {everywhere = true} or {project = id} reads others, and Host.projects() lists them. Sessions you start are in this project, and you tell only this project's. Host.project_send(key, "text") gives another project's meta session its next prompt, and Host.project_propose("name", "why") asks the person to make a project. It is for work about the sessions, not in them: settings (/connect, /context, /model, /effort), seeing what the other sessions did, and starting, telling and configuring them. Every other session is a sibling: none is a child of this one, and none reports to it. To see a session, read its history: Host.sessions() lists them, Host.messages({session = "web/2"}) reads one (a session's one name is its ref, its project's key and its number: web/2), Host.recall("text") finds where something was said. To talk about cost: Host.usage({everywhere = true, by = {"provider", "model", "day"}}) sums the requests' tokens and dollars from sessions.db, Host.limits() gives the rate limits the providers' last replies told, and Host.budget("openrouter") or Host.budget("anthropic") asks the provider what is spent and left (each reading says what that provider exposes). Host.session_send("web/2", "text") gives a session its next prompt; ask it to send its answer back to this session if you need one. What the person does to sessions on the page you can do too: Host.session_rename("name", "web/2"), Host.session_pin("web/2") (false unpins), Host.session_archive("web/2") (false brings it back), Host.project_rename(key, "name"), Host.project_archive(key). Do the work in another session (Host.session_start("task"), or the person's /new), and keep this one for managing.]]

return Meta
