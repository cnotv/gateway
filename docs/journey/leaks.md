# Checking for leaks

How a secret or the address of a real server is kept out of the repositories.

- **One script, two places.** agent-base's `block-leaks.sh` runs in Claude Code before a commit or push, where a
  leak can still be stopped. `checks.yml` fetches the same script from agent-base's main branch, because a
  session without the plugin, another tool or a person skips the hook. Here it is late: in a public repository
  the value is already out, so a real secret has to be replaced.
- **Commits, not files.** A value that a later commit removed stays readable in the history, so the whole range
  of the pull request is checked. Old commits on main are not, or one old finding would stop every project.
- **Only addresses, not ports or domains.** Nothing tells a real port or domain from an example. Addresses can
  be told apart, because some ranges are reserved for examples, private networks and the machine itself.

To test it, run the script on a range of commits in any clone: `sh block-leaks.sh origin/main..HEAD`. Its own
tests are in agent-base.
