# Visits and errors

Why Umami and Bugsink run on the own server, how a new error becomes an issue that Copilot fixes, and what is
easy to get wrong in it.

| File | What it does |
| --- | --- |
| `server/insights/` | Umami, its database and Bugsink, with memory limits, and the nginx in front of them |
| `.github/workflows/error-issues.yml` | Checks all projects every half hour |
| `scripts/error-issues.ts` | One run: finds new errors, creates issues, assigns Copilot |
| `scripts/bugsink.ts` | Reads Bugsink, cleans the error and writes the issue's text |
| `scripts/copilot.ts` | Finds the issues that exist, creates new ones and assigns Copilot |

## Why it is built this way

- **No service with a limit on projects.** Sentry's alert that creates a GitHub issue needs its Business plan, and
  PostHog's free plan has one project. PostHog can be self-hosted, but asks for 16 GB of memory. Here
  Umami, its database and Bugsink took about 540 MB together in a small trial.
- **Bugsink takes Sentry's packages,** so a site changes an address and not its code. Going back is as easy.
- **Two doors.** Visitors' browsers have to reach both tools, but nobody else needs their sign-in pages. So a small
  nginx lets through the few addresses that browsers use, and everything else answers on Tailscale alone. A path
  that is not listed is closed, so an update of either tool cannot open a new one.
- **Plain HTTP on Tailscale.** It encrypts the way already. Its own certificates would put the server's name
  in a public list, and GitHub's runners do not use the network's names.
- **One workflow here instead of one in each project.** Bugsink knows the repository of each project, so a new
  project needs no workflow and no secret for the issues.
- **Asking Bugsink instead of a webhook.** Its webhook sends its own format and cannot sign in to GitHub, so a
  service of ours would have to stand in between. A schedule costs up to half an hour of delay instead.
- **The workflow assigns Copilot itself,** with a user's token, because the workflow's own token can neither do that
  nor reach another repository.
- **The issues are the memory.** A hidden marker holds the error's id, so it never gets a second issue, also
  after the first is closed. Only markers in issues by the token's user count, because anybody can open
  an issue on a public repository.
- **A label says what is left to do.** `waiting for copilot` goes away once Copilot is assigned. A failed
  run leaves it, and the next run tries again. Remove it by hand to keep an issue away from Copilot.

## What an error may carry

The key that a site sends errors with is in its public code, so anybody can send a made-up one. Its text
would reach a public issue and then an agent that writes code.

- **Names of files and types** keep only the characters that such names have.
- **The message** loses addresses, e-mails, IPs, long ids, long numbers and long quotes, and is cut at 300
  characters. It stays in a code block, which it cannot close.
- **Everything else stays in Bugsink:** the visitor, the page, the request and the steps before the error.
- **Copilot is told** that the error is data. This lowers the risk and does not remove it: read its pull
  request before merging, like one from a stranger.
- **The log of the workflow is public,** so it names projects by their number in Bugsink only.

## Traps

- **The event has the places of the minified file.** Only `stacktrace_md` has the ones from the source maps, and
  Bugsink calls that text unstable. `tests/insights.test.sh` reads it from the real Bugsink.
- **The function names there are wrong.** With a source map, Bugsink shows the name that is called at that place, not
  the function around it. The issue leaves them out.
- **GitHub reports success without assigning.** When Copilot is off or the token's owner has no Copilot,
  the answer is a success that leaves it out, so the script looks for it in the answer.

## How to test it

`tests/error-issues.test.ts` runs the whole script against stand-ins for Bugsink and GitHub.
`tests/insights.test.sh` needs Docker. Real Copilot needs a project: start the workflow by hand after an
error on its live site.
