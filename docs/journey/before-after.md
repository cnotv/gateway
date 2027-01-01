# Before and after

How every preview shows the live site next to the pull request, with both scrolling together, and
what is easy to get wrong in it. The page is in `server/dokku/compare`, its nginx part in
`server/dokku/previews/compare.conf`.

## Why the live site is served from the preview's address

A browser lets a page scroll or read an iframe only when both have the same address. The live site has
another one, so a plain iframe of it can be looked at but never moved.

| Option | Why not, or why |
| --- | --- |
| A script in each app that listens for scroll messages | Every project has to add it, and it works only once it is live |
| The live site in a subfolder of the preview | The app asks for `/assets/...` and gets the pull request's files |
| The same, behind a service worker | Chosen: the projects and the live site need nothing |

```mermaid
sequenceDiagram
    participant Left as Left side
    participant Worker as Service worker
    participant Nginx as Dokku's nginx
    participant Live as Live site
    Left->>Worker: opens /__compare/before/page
    Worker->>Nginx: /__compare/live/page
    Nginx->>Live: /page, without cookies
    Live-->>Worker: the live page
    Worker-->>Left: the same page, and a script that restores /page as its address
    Left->>Worker: asks for /assets/app.js
    Note over Worker: still in control, because a browser<br/>decides that when the page opens
    Worker->>Nginx: /__compare/live/assets/app.js
```

The right side opens its real address, so it never passes through the worker.

## Where the live address comes from

Each deploy notes it on GitHub as a `production` deployment, and the preview reads the latest one.
Reading it from the project's `deploy.yml` was ruled out: some projects build it from variables, and
handing those to a script would print all of them in a public log. The price is that a project gets
the page only after its next deploy.

## Traps

- **An app's own service worker takes the page over.** One that answers for every address, as an
  installable app has, also answers `/__compare/` once the preview was opened. So the page has an
  address of its own, ending in `-compare`, where the comparison's worker is always there first.
- **The app starts twice and stays blank.** A response remembers the address it was fetched from, and a
  script loads its imports from there. One file then counts as two. The worker answers with a new
  response, which has no address.
- **A page without a head tag changes its layout.** A script in front of the doctype puts the browser
  in its old layout mode, where the page also scrolls by another element. The script goes after the
  doctype.
- **The shorter page pulls the longer one back up.** It stops at its end and reports that position. The
  link remembers where it put a page, and ignores that one report.
- **A live site that is gone could stop every preview.** nginx looks up a written out name when it
  starts, and does not start without an answer. The name is in a variable, so it is looked up when
  someone opens the page.

## Limits

- The left side sends no cookies and only reads, so a page behind a login shows the login.
- Both sides are real visitors and share the browser's storage.
- A browser that refuses service workers, such as one built into another app, shows only the pull
  request and says so.

## Testing it

`tests/dokku.test.sh` opens the page in Chrome against a real Dokku, through `tests/compare.browser.ts`.
Service workers need HTTPS, which ends at the reverse proxy in front of the real server, so the test
tells Chrome to trust its plain address. The two pages in the test have different heights and a service
worker that takes `/__compare/` over, because those found the traps above.
