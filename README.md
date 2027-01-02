# gateway

GitHub workflows shared by every project: checks, pull request previews, deploys, Lighthouse and
cleanup. One copy, so a fix here reaches every project.

| Workflow | What it does |
| --- | --- |
| [`checks.yml`](.github/workflows/checks.yml) | Runs a project's lint, tests and build side by side, audits its dependencies, looks for leaked secrets, and asks for a rebase when the branch is behind |
| [`preview.yml`](.github/workflows/preview.yml) | Gives each pull request a public link through [Dokku](https://dokku.com), scores it, and deletes it when it closes |
| [`deploy.yml`](.github/workflows/deploy.yml) | Builds the image, starts it on the server, checks the site, goes back if it fails, then cleans up |
| [`lighthouse.yml`](.github/workflows/lighthouse.yml) | Scores any address, with optional minimum scores and README badges |
| [`cleanup.yml`](.github/workflows/cleanup.yml) | Deletes forgotten previews and old images. `deploy.yml` already calls it |
| [`error-issues.yml`](.github/workflows/error-issues.yml) | Runs here for all projects: turns each new error of a live site into an issue and lets Copilot fix it |
| [`image.yml`](.github/workflows/image.yml) | Builds and pushes the Docker image. `deploy.yml` already calls it |

This repository is public, because GitHub does not let a public repository call workflows from a
private one. **Nothing about a real server belongs here**: no address, port, app list, size or
setup. Those stay in each project's secrets and in files on the server.

## Add a project

1. Copy [`examples/`](examples) into the project's `.github/workflows/`, then change the commands,
   the address and the build arguments. The files replace its own deploy, Docker build, test and
   Lighthouse workflows.
2. Let the image tag come from the deploy, in `docker-compose.yml`. Without it a deploy stops with a
   message, because it could not go back to an older version:

   ```yaml
   image: ghcr.io/owner/my-app:${IMAGE_TAG:-latest}
   ```

3. Write the domain of the previews in both `preview.yml` and `deploy.yml`, and run the command under
   [Secrets](#secrets). Without a domain, a pull request only proves that the image builds.

An app whose settings live in `.env` passes them as the `env-file` secret, one `NAME='value'` per
line. It replaces the file on the server; without it, the file there stays as it is. A line whose value
is empty is left out, so an optional secret nobody set keeps the app's own default.

An app with a server of its own next to the site names that server's Dockerfile in `server-dockerfile`.
The second image gets the same tag with `-server` at the end:

```yaml
image: ghcr.io/owner/my-app:${IMAGE_TAG:-latest}-server
```

## Secrets

Every project uses the same names, and `checks.yml` fails when a workflow uses any other. The list is at
the top of [`scripts/secrets.sh`](scripts/secrets.sh), so a name changes there and nowhere else.

| For | Names |
| --- | --- |
| Deploys | `DEPLOY_HOST`, `DEPLOY_PORT`, `DEPLOY_USERNAME`, `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`, `DEPLOY_DIRECTORY` |
| Previews | `PREVIEW_HOST`, `PREVIEW_PORT`, `PREVIEW_SSH_KEY`, `PREVIEW_KNOWN_HOSTS` |
| Both | `TAILSCALE_CLIENT_ID` |

One command sets what is missing in all your projects. It reads the values from the server, asks for the
few it cannot find, and shows the list before it changes anything on GitHub:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/cnotv/gateway/main/scripts/secrets.sh) user@server
```

It removes an outdated name only once the project's main branch has stopped using it, so run it again
after a rename. With `report` in place of the server it only prints which names each project has, never a
value. Name a project after the server to set up one that has no secret yet.

## Audit

`checks.yml` fails when a dependency the app ships with has a known vulnerability rated high or
critical. Development tools are left out. A new warning can stop a pull request that did not cause it.

- **Fix it** by updating the package, or with an `overrides` entry when another package holds it back.
- **A project with many to fix** can start with `audit-level: critical`, or `none`, and tighten it later.

## Leaks

`checks.yml` also fails when a commit of the pull request carries a secret, or a public or Tailscale IP
address. It names the file and the line, never the value. It looks at each commit, so taking the value out in a
later one is not enough.

- **A real secret** is public from the moment it was pushed: replace it first, then take it out of the branch.
- **An example** uses an address reserved for that, such as `203.0.113.5`.
- **A harmless value** it takes for a secret may get a `gitleaks:allow` comment on its line.

The check itself belongs to [agent-base](https://github.com/cnotv/agent-base), where Claude Code runs it before
every commit and push. It does not find ports and domains.

## Previews

Pull request 12 of `my-app` gets `https://my-app-pr-12.preview.example.com`. The link stays the same
for every push and stops working once the pull request is closed. The workflow writes it in one comment
on the pull request, which needs `pull-requests: write` in the project's own workflow. A preview is
public and starts empty: give it test settings only, never the live database or its keys.

### Before and after

The same comment links a second page, which shows the live site on the left and the pull request on the
right, with a line to drag between them. Scrolling or opening a page on one side does the same on the
other. A project needs nothing for it: each deploy notes the live address on GitHub, so the page appears
on the first preview after the project's next deploy.

- **How it works,** and what to know before changing it, is in [its own page](docs/journey/before-after.md).
- **The live site is only read,** without cookies. A page that needs a login shows its login on the left.
- **Both sides share the browser's storage** and are real visitors, so a room opened on one is joined twice.

### Set up the server

[`server/dokku`](server/dokku) runs Dokku in a container behind the reverse proxy the server already
has. Its [previews plugin](server/dokku/previews) decides what GitHub's key can do, which is to
deploy, delete and list previews, and nothing else in Dokku. It also refuses a new preview when there
are too many, or when the server is short of memory or disk.

Once, on the server:

1. Clone this repository there. In `server/dokku`, copy `.env.example` to `.env` and `limits.example`
   to `limits`, and fill both in. Then run `docker compose up --detach --build`.
2. Add the key made for GitHub. Its name must be `github`, because the name `admin` may do anything:

   ```bash
   docker exec --interactive dokku dokku ssh-keys:add github < github.pub
   ```

3. In the reverse proxy, send `*.preview.example.com` to the address and port from `.env`, with a
   wildcard certificate and support for WebSockets. Point the same name at the server in DNS.
4. Let GitHub reach the SSH port from `.env`, through Tailscale as below. Without Tailscale, open the
   port in the firewall for everyone, because GitHub's runners have no fixed address.

The address of a preview that is not there shows [a page](server/dokku/removed) that says so and links
to the pull request, both worked out from the address. The repository has to have the same name as the
project.

A merge that changes `server/dokku` updates the server by itself, through
[`preview-server.yml`](.github/workflows/preview-server.yml), and goes back to the previous version if
the new one does not start. It can also be started by hand. It needs the `DEPLOY_*` secrets in this
repository, and `server/dokku` on the server has to be inside a clone of it:

```bash
scripts/secrets.sh user@server gateway
```

### Through Tailscale

The jobs join your Tailscale network for a few minutes, so no SSH port has to be open to the internet. That
counts for deploys as well as previews: a job joins whenever the address it gets is a Tailscale one.

1. On the server, set `PREVIEW_SSH_PORT=127.0.0.1:2200` in `.env`, then offer it to your own network:

   ```bash
   tailscale serve --bg --tcp=2200 tcp://127.0.0.1:2200
   ```

2. In Tailscale's access controls, let `tag:ci` reach that port and the one for deploys, 2222, and nothing else. Its default rule lets
   every device reach every other, so that one has to be limited to your own:

   ```json
   "tagOwners": { "tag:ci": ["autogroup:admin"] },
   "hosts": { "previews": "100.64.0.1" },
   "grants": [
     { "src": ["autogroup:member"], "dst": ["*"], "ip": ["*"] },
     { "src": ["tag:ci"], "dst": ["previews"], "ip": ["tcp:2200", "tcp:2222"] }
   ],
   "tests": [
     { "src": "tag:ci", "accept": ["previews:2200", "previews:2222"], "deny": ["previews:22"] }
   ]
   ```

3. Under Trust credentials, add an OpenID Connect credential for GitHub with the scope to write auth
   keys and the tag `tag:ci`. The claims let in only these workflows, and only from your repositories:

   | Field | Value |
   | --- | --- |
   | Subject | `repo:owner*` |
   | `repository_owner_id` | your GitHub user's number, from `https://api.github.com/users/owner` |
   | `job_workflow_ref` | `cnotv/gateway/.github/workflows/*@refs/heads/main` |

4. In each project, set the secret `TAILSCALE_CLIENT_ID` to its client ID, and `PREVIEW_HOST` to the
   server's Tailscale address. The workflow that calls these needs `id-token: write`, as in the examples.

### Close the public SSH port

Projects that still deploy to the public address move with one command, from a computer that is on the
Tailscale network. It offers the server's SSH there on port 2222 and changes the address in every project. The
keys stay as they are:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/cnotv/gateway/main/scripts/secrets.sh) private user@server
```

1. Let `tag:ci` reach port 2222, as in the access controls above.
2. Run the command.
3. Deploy each project once, and sign in to the server through Tailscale yourself.
4. Only then close the port in the firewall. Your hosting company's web console still gets you in if Tailscale
   ever does not.

## Visits and errors

[`server/insights`](server/insights) runs two tools for all projects on your own server, without a limit on
projects: [Umami](https://umami.is) counts visits, and [Bugsink](https://www.bugsink.com) collects errors. Sites
report to Bugsink with Sentry's own packages.

Every half hour, [`error-issues.yml`](.github/workflows/error-issues.yml) looks for unhandled errors that Bugsink
saw for the first time on a live site. Each one becomes an issue in the project's repository, and Copilot
opens a pull request for it. Nothing is merged by itself.

### What the internet reaches

Only the two addresses that visitors' browsers send visits and errors to, and the script that counts visits.
[`public.conf`](server/insights/public.conf) lists them. The sign-in pages and reports answer on Tailscale alone.

### Set them up

1. On the server, in `server/insights`, copy `.env.example` to `.env` and fill it in. Then start both, and
   offer the private ports to your own Tailscale network:

   ```bash
   docker compose up --detach --wait
   tailscale serve --bg --tcp=8011 tcp://127.0.0.1:8011
   tailscale serve --bg --tcp=8012 tcp://127.0.0.1:8012
   ```

2. In the reverse proxy, send one domain, such as `insights.example.com`, to `PUBLIC_PORT`, with a certificate.
3. Open both on the server's Tailscale address, Bugsink on port 8011 and Umami on 8012. Umami starts with
   the user `admin` and the password `umami`, so change that.
4. In Tailscale's access controls, let `tag:ci` reach Bugsink as well: `"ip": ["tcp:2200", "tcp:2222", "tcp:8011"]`.
5. In Bugsink, make a token that can read projects, issues and events. Set these secrets in this repository:

   | Secret | Value |
   | --- | --- |
   | `BUGSINK_URL` | Bugsink's private address, such as `http://100.64.0.1:8011` |
   | `BUGSINK_TOKEN` | The token from Bugsink |
   | `TAILSCALE_CLIENT_ID` | The same as for the [previews](#through-tailscale) |
   | `COPILOT_TOKEN` | A fine-grained GitHub token for your repositories, with read and write for Actions, Contents, Issues and Pull requests |

Without these secrets the workflow does nothing.

### Add a project

Create it in Bugsink with the address of its GitHub repository, and in Umami with its domain. No workflow or
secret for the issues goes into the project. The site itself needs:

- **The DSN from Bugsink, with the public domain** in place of the private address:
  `https://<key>@insights.example.com/<number>`.
- **Umami's script,** `https://insights.example.com/script.js`, with the website ID.
  `data-performance="true"` adds how fast the pages load.

To see the lines of the source instead of the minified file, let Sentry's build plugin upload the source maps
to Bugsink: set its `url` to Bugsink's private address, `project` to the project's name there, and `org` to any
word. The build has to run on the Tailscale network for that.

### Good to know

- **At most 5 of these issues are open at once in a project,** so a flood of errors cannot use up Copilot. Later
  ones wait until one is closed. An error that waits longer than a day stays in Bugsink only.
- **Only the environment `production` counts.**
- **Copilot's pull requests get no preview,** and GitHub may ask you to approve their checks.
- **The issues are as public as the repository.** What they hold and why is in [its own page](docs/journey/insights.md).

## What the public can see

In a public repository anyone can read the logs of GitHub Actions. The scripts print only whether
something worked. Docker's and Dokku's output and the logs of the apps stay on the server:

- `deploy.log` in the app's folder, for the last deploy
- `var/lib/dokku/data/preview-logs/` in Dokku's data folder, for the last deploy of each preview

Keep addresses, folders and ports in secrets, not variables: GitHub hides only secrets in a log.

## Who can deploy

Only the GitHub user `cnotv` gets previews and can deploy or roll back. The workflows check both who
pushed and who pressed re-run.

- **Forks** are ignored: no preview and no image build.
- **Dependabot, or anyone else with a branch in the repository,** only gets a check that the image
  builds.
- **A merge by anyone else** fails the deploy with a message. Start the workflow by hand to deploy it.

## Roll back

Run the project's deploy workflow by hand with the tag of an earlier image, such as `sha-1a2b3c4`.
It skips the build. The last 10 releases are kept.

## Work on this repository

The rules are in [`AGENTS.md`](AGENTS.md), shared with every project through
[agent-base](https://github.com/cnotv/agent-base). What was learned on the way is in [`docs/`](docs/README.md).

```bash
npm ci
npm run typecheck
npm test
tests/deploy.test.sh   # real SSH and containers; needs Docker and sshd
tests/dokku.test.sh    # a real Dokku and its previews; needs Docker
tests/insights.test.sh # the real Umami and Bugsink; needs Docker
tests/dokku-update.test.sh  # updates the preview server; needs Docker and sshd
```

Projects use `@main`, so a merge here reaches all of them at once.
