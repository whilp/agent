# the exec wire

`cosmic agent exec --program PATH` runs a chat whose agent is a
session that another program reaches: a remote service, say. A program
named `cosmic-agent-NAME` on PATH is the exec agent NAME: `cosmic agent
exec --agent NAME` finds it as a shell does, /tab new offers each one,
and `cosmic agent herdr sessions` lists each one's sessions. Cosmic
starts `PATH` as a child and speaks JSON lines with it on its standard
input and output. The program owns the network: its address, its
sign-in, its retries. Cosmic owns the chat: the view, the asks, the
frontend. This page is the contract between the two.

## the commands

- `PATH link`: one link to one session, from its start to its end.
  Cosmic starts one for each link, and closes its standard input to end
  it. It runs in the chat's working directory, with cosmic's
  environment.
- `PATH sessions`: prints one line, `{"sessions":[...]}`, and exits 0.
  Each session is `{"id", "title", "state", "updated_at_ms"}`, newest
  first. On a failure it exits non-zero and says why on standard error.
  `cosmic agent exec --program PATH --list` prints them. A session is
  not kept by folder: herdr lists an agent's sessions in each space.

Standard error is for a person: cosmic keeps its last 20 lines, and
shows them where the link ends.

## the lines

Each line is one JSON object. A line that does not parse, or is not
an object, is ignored.

The program's first line is a hello:

```text
{"hello":{"wire":1,"does":["rename"]}}
```

`wire` is this page's version; cosmic refuses any other. `does` lists
the calls beyond the required ones that the program takes (only
`rename` now). Cosmic waits 30 seconds for the hello and for the
reply to the first call.

Cosmic writes calls:

```text
{"id":1,"method":"CreateSession","params":{"key":"…","model":"…"}}
```

The program writes, for each call, one reply, which is a result or an
error:

```text
{"id":1,"result":{"session":{"id":"s1","title":"","model":""}}}
{"id":2,"error":{"code":5,"message":"no such session"}}
```

`code` is a gRPC status code. It is for a person and a log; cosmic
does not try a call again, whatever the code.

A Watch call gets events, with the Watch's id, before its reply:

```text
{"id":3,"event":{"kind":"assistant_text","cursor":"c42","text":"Hello"}}
```

## the calls

| method | params | result |
| --- | --- | --- |
| CreateSession | `key`, `model`? | `session` |
| GetSession | `session_id` | `session` |
| Watch | `session_id`, `after` | `{}` |
| SendMessage | `session_id`, `client_message_id`, `content` | `{}` |
| ResolveApproval | `session_id`, `approval_id`, `decision`, `message`?, `answers`? | `{}` |
| Interrupt | `session_id` | `{}` |
| Rename | `session_id`, `title` | `{}` |

- **CreateSession** makes the session once for each `key`: a second
  call with the same key gives the same session. A new chat calls it
  on its first link, and from then on starts by the session's id.
- **GetSession** finds a session that a chat resumes. A session that is
  gone is an error.
- **Watch** sends the session's events after the cursor `after` (`""`:
  from the start). It ends with a result where the program stopped it
  cleanly; cosmic then watches again, after one second, from the last
  cursor. An error ends the link.
- **SendMessage** sends a prompt. `content` is a list of blocks:
  `{"text"}` or `{"media_type","data"}` (an image, base64).
  `client_message_id` comes back on its `user_message` event, so the
  view knows the prompt was taken. A second SendMessage with the same
  `client_message_id` (a send tried again) is a result and adds
  nothing. An error takes the prompt back off the view.
- **ResolveApproval** answers an `approval_request`. `decision` is
  `allow`, `deny` or `answer`. A denial's `message` says why. An answer
  has `answers`, `{"<question>": "<answer>"}`. The same decision again
  (a retry after a lost reply) is a result and adds nothing; another
  decision for an answered approval is an error.
- **Interrupt** stops the turn under way.
- **Rename** sets the session's title, after `/rename`. Cosmic sends it
  only where the hello's `does` has `rename`.

`session` is `{"id", "title"?, "model"?, "state"?}`.

## the events

Every event has `kind`. Most have `cursor`, an opaque string the program
makes: the next Watch starts after the last cursor that cosmic took.
An event with no cursor (`text_delta`) is not watched again. `at_ms`,
where it is there, is when it happened (Unix milliseconds).

| kind | fields |
| --- | --- |
| user_message | `content`, `client_message_id`? |
| turn_started | |
| text_delta | `text` |
| assistant_text | `message_id`?, `text` |
| thinking | `text` |
| tool_call | `message_id`?, `call_id`, `name`, `input` |
| tool_result | `call_id`, `output`, `is_error`? |
| approval_request | `approval_id`, `tool`, `input`, `call_id`? |
| approval_resolved | `approval_id`, `decision`, `message`?, `by`? |
| turn_ended | `status`, `error`?, `input_tokens`?, `cache_read_tokens`?, `cache_write_tokens`? |
| session_updated | `session` |

- `text_delta` streams the words of the next `assistant_text`, which
  holds them all.
- `thinking` is the agent's thought. The view does not show it.
- `input` is a JSON object. A tool named as Claude Code's tools are
  (`Bash`, `Read`) shows as they do.
- An `approval_request` for the tool `AskUserQuestion`, with `input`
  `{"questions":[{"question","options":[{"label"}]}]}`, is a question.
  The person answers it with an option or with words, and cosmic
  answers it with `decision` `answer`.
- An `approval_request` with the `approval_id` of an ask still open is
  that ask: a program on a new link may tell of its open asks again.
- `approval_resolved` comes for each answer, from this chat or another
  client: the ask waits in the view until it comes. `by` names who
  answered where it was not this chat (`interrupt`: the turn's stop).
- `turn_ended`'s `status` is `completed`, `failed` or `interrupted`.
  The token counts are the last call's: the view's context is their
  sum.

An event of a kind not listed is ignored.
