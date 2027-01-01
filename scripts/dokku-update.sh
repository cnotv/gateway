#!/usr/bin/env bash
# dokku-update.sh <commit>
# Runs on the GitHub runner: brings the server's copy of this repository to that commit of main and
# rebuilds Dokku there.
set -euo pipefail

: "${DEPLOY_HOST:?The secret is not set. The README says how, under Secrets}"
: "${DEPLOY_USERNAME:?The secret is not set}"
: "${DEPLOY_SSH_KEY:?The secret is not set}"
: "${DEPLOY_DIRECTORY:?The secret is not set}"
commit=$1
timeout=${READY_TIMEOUT:-300}
scripts=$(cd "$(dirname "$0")" && pwd)

# shellcheck source=scripts/ssh.sh
source "$scripts/ssh.sh"

# These end up in a command line on the server, so only plain names get through.
[[ $DEPLOY_DIRECTORY =~ ^/[A-Za-z0-9._/-]+$ && $DEPLOY_DIRECTORY != *..* ]] ||
  fail "DEPLOY_DIRECTORY must be the full path of server/dokku on the server"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || fail "'$commit' is not a commit"
[[ $timeout =~ ^[0-9]+$ ]] || fail "The timeout must be a number"

connect "$DEPLOY_HOST" "${DEPLOY_PORT:-22}" "$DEPLOY_USERNAME" "$DEPLOY_SSH_KEY" "${DEPLOY_KNOWN_HOSTS:-}"
on_server "sh -s -- '$DEPLOY_DIRECTORY' '$commit' '$timeout'" < "$scripts/server-dokku-update.sh" ||
  fail "The preview server was not updated. If the reason is not above, it is in deploy.log next to its compose file"
