# running the agent in a container on a Mac

`cosmic agent serve` shows one agent session as a web page. This guide
runs it on an Apple-silicon Mac, in a Linux container that stays up, and
reaches it from a browser on your other devices. The agent edits the
checkout that builds its own server, so you can change the page, reload
it, and use the change at once.

What you get:

- **A Linux boundary.** The agent runs in a VM of its own, as an
  unprivileged user. cosmic's per-tool sandbox is off (`--sandbox off`),
  so the VM is the boundary: git, the network and the build all work.
- **A private address.** The container is its own Tailscale node.
  Tailscale Serve ends HTTPS and signs you in by your tailnet login, so
  there is no token and no public port.
- **A supervised server.** `serve --supervise` restarts serve on request, and
  goes back to the last release that worked when a new one fails.
- **An almost empty image.** cosmic carries its own git, HTTP, TLS
  roots and SQLite, so the image is plain `busybox`: a shell and its
  applets. Nothing is installed at start, and no package mirror is
  needed.
- **One volume and one folder.** The credentials, the sessions, the node
  state and the releases live in one named volume; the checkout is a
  folder on the Mac, mounted into the container. You can replace the
  container and keep all of it.

This guide is a recipe, not an image. The first installation seeds the
volume by hand. Names in angle brackets, such as `<node>`, are yours to
choose.

## what you need

- A Mac with Apple silicon, and Apple's
  [`container`](https://github.com/apple/container) tool installed.
- A Tailscale account, and an auth key or a browser to approve a node.
  Tailscale's HTTPS must be on for the tailnet.
- An Anthropic API key (see [the agent guide](agent.md)).
- A checkout of the repository, with the branch you want the agent to
  edit.
