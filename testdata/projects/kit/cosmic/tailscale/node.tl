--- What a Tailscale node's status holds, and what can be asked for it,
--- apart from the client that asks: [`cosmic.tailscale`]'s client is a
--- [`node.Source`], and its `status` returns a [`node.Status`]. A
--- module that reads a status, such as [`cosmic.sandbox.tailnet`], takes
--- a source and requires only this, not the client with its HTTP, TLS and
--- JSON.
--- @public

local type Failure = require("cosmic.failure")

local record node
  --- A user of the tailnet, as the control server names them.
  record User
    --- The user's numeric id, unique in the tailnet.
    id: integer
    --- The name a person logs in as: `will@example.com`, or
    --- `tagged-devices` for the owner of every tagged node.
    login_name: string
    --- The name to show a person.
    display_name: string
    --- Where their picture is, when they have one.
    picture_url?: string
  end

  --- A peer of this node, or the node itself, as a status lists it.
  record Peer
    --- The node's stable id.
    id: string
    --- Its host name, as the machine reports it.
    host_name: string
    --- Its MagicDNS name, with no final dot.
    dns_name: string
    --- Its operating system, as the machine reports it.
    os: string
    --- The id of the user that owns it ([`User.id`]).
    user_id: integer
    --- Its tailnet addresses.
    addresses: {string}
    --- Its ACL tags (`tag:server`).
    tags: {string}
