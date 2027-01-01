# Updating the preview server

How a merge that changes `server/dokku` reaches the server, and what is easy to get wrong in it.

| File | What it does |
| --- | --- |
| `.github/workflows/preview-server.yml` | Starts the update, only for changes in `server/dokku` or by hand |
| `scripts/dokku-update.sh` | Runs on GitHub: checks the secrets and signs in to the server |
| `scripts/server-dokku-update.sh` | Runs on the server: moves the clone, rebuilds Dokku, goes back if it does not start |

## Why it is built this way

- **The deploy secrets, not the preview key.** The key for previews can only deploy, list and delete
  them. Whoever can rebuild Dokku controls the whole server, so that key must never be able to.
- **The server's own clone.** It moves forward with git and never overwrites. A file changed by hand
  there stops the update, while `.env` and `limits` are not in git and stay.
- **The `.example` files start nothing.** They were copied by hand once and the server does not read them.

## Traps

- **Every build was a new image.** Docker adds an attestation with the time of the build, so Dokku
  restarted even when nothing had changed. The build leaves it out now.
- **The lock for previews must belong to `dokku`.** Taken as root, the lock file would shut out the
  plugin that deploys previews.
- **The script arrives on standard input.** A command that reads from there would swallow the rest of
  it, so everything is in functions that the last line calls.

## How to test it

`tests/dokku-update.test.sh` needs Docker and sshd. It uses a stand-in for Dokku that only answers the
health check, because the real one takes minutes to start; `tests/dokku.test.sh` covers that one.
