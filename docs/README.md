# Documentation

The [README](../README.md) says how to use gateway. The pages here are for
changing it: how each part is built, why it works that way, what was tried and what went wrong.

Every new feature, bug fix, wrong turn or answered question gets a section here, in the same pull request that
found it. Extend a page that fits, or add one and list it below.

| Page | What it explains |
| --- | --- |
| [Before and after](journey/before-after.md) | How a preview shows the live site next to the pull request, and how to test it |
| [Updating the preview server](journey/preview-server-update.md) | How a merge reaches Dokku on the server, and how it goes back |
| [Deploying through Tailscale](journey/deploy-through-tailscale.md) | How a deploy reaches a server whose SSH port is closed, and why on a second port |
| [Checking for leaks](journey/leaks.md) | How secrets and server addresses are kept out of every repository |
| [Visits and errors](journey/insights.md) | Why both tools run on the own server, and how a new error becomes an issue for Copilot |
