# Deploying through Tailscale

How a deploy reaches a server whose SSH port is closed to the internet, and why it is set up this way.

| File | What it does |
| --- | --- |
| `actions/tailnet/action.yml` | Joins the network when the address is a Tailscale one, and does nothing for a public one |
| `scripts/secrets.sh` | `private` moves the projects to the Tailscale address |

## Why it is built this way

- **The address decides, not a setting.** Merging this changed nothing for a project that still had the public
  address, so each one could move, and move back, by its secrets alone.
- **A second port, not 22.** With Tailscale's own SSH turned on, it answers on port 22 of the Tailscale address
  before the server does. It goes by Tailscale's rules and ignores keys, so a deploy key is refused there.
  `tailscale serve` offers the server's real SSH on another port.
- **The same key as before.** Only the way to the server changes, so nobody has to find or replace a key.
- **A project with a Tailscale address but no client ID fails at once** with a message, instead of waiting for
  a connection that cannot come.

## Traps

- **The server's host key is listed under its address and port,** so `DEPLOY_KNOWN_HOSTS` has to change
  together with the other two. The command compares the key at the new address with the one on the server first.
- **Every connection seems to come from the server itself.** A tool that blocks an address after failed sign-ins
  must not block `127.0.0.1`.
- **Closing the port too early locks out deploys.** A deploy by each project is the only proof that its
  secrets and Tailscale's rules fit.

## How to test it

`tests/secrets.test.sh` runs the command against a pretend server. CI gives the action a public address, for
which it must not join. Joining itself needs the real network, so a deploy is its test.
