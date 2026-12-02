# calling a rate-limited api politely

A rate-limited API responds to too many requests in a row with 429 or 503,
and often says when to come back. This guide fetches a list of items
from one with [`cosmic.http`]: a pacer spaces the requests out, `retry`
waits out the refusals that still come, and the loop stops cleanly when
the server will not serve it or the user presses Ctrl-C.

## a loop over items

A request is paced by passing the same [`Http.pacer`] to each call as
`pace`. The pacer holds the time of the last request it let start, and
each request sent with it first waits until its interval has passed. The
first request does not wait. Make one pacer per API, before the loop, and
share it: two pacers know nothing of each other's requests.

A call is one request to the pacer, and so is each attempt `retry` makes.
The redirects a call follows are not paced ([every redirect
hop](#every-redirect-hop) says how to pace them), and a request that fails to
connect still counts as a start, since it loaded the API.

`retry` is the other half. When a response's status is 429 or 503 and
attempts are left, the request is sent again after a wait, the pacer
spacing that attempt too. `attempts` counts the first request: 3 is one
request and up to two more.

The examples run without a network, in one program from top to bottom,
and print at the end of the page. Their requests get replies from `script`, one canned
reply per connection: each call starts its script over, and with `retry`
attempt N reads entry N. `fetch` takes its `script` as an argument and
leaves it out in a real program, and the loops take the function that
fetches, so the code to copy has no canned replies in it.

The examples also shorten what would be long. A real API gets an
interval of a few hundred milliseconds and the default `backoff_ns` of 1
second. Here they are 20 and 50 milliseconds, and the run asserts that
the waits happened.

```teal
local Clock = require("cosmic.clock")
