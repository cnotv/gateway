#!/usr/bin/env bash
# Runs on the GitHub runner: copies the compose file to the server, starts the new image there,
# checks the site from outside, and goes back to the previous version when that check fails.
set -euo pipefail

: "${DEPLOY_HOST:?The host secret is not set}"
: "${DEPLOY_USERNAME:?The username secret is not set}"
: "${DEPLOY_SSH_KEY:?The ssh-key secret is not set}"
: "${DEPLOY_DIRECTORY:?The directory secret is not set}"
: "${IMAGE:?}" "${IMAGE_TAG:?}" "${COMPOSE_FILE:?}" "${REGISTRY_USER:?}" "${REGISTRY_TOKEN:?}"
registry=${REGISTRY:-ghcr.io}
timeout=${READY_TIMEOUT:-120}
keep=${KEEP_SERVER_IMAGES:-3}
scripts=$(cd "$(dirname "$0")" && pwd)

# shellcheck source=scripts/ssh.sh
source "$scripts/ssh.sh"

# These end up in a command line on the server, so only plain names get through. The folder is
# the app's own: in the home folder itself, the compose file would replace another app's.
[[ $DEPLOY_DIRECTORY =~ ^[A-Za-z0-9._/-]+$ && $DEPLOY_DIRECTORY != *..* && ! $DEPLOY_DIRECTORY =~ ^[./]*$ ]] ||
  fail "The directory secret must name the app's own folder"
[[ $IMAGE_TAG =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || fail "'$IMAGE_TAG' is not an image tag"
[[ $COMPOSE_FILE =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || fail "'$COMPOSE_FILE' must be a file in the repository's root"
[[ $REGISTRY_USER =~ ^[]A-Za-z0-9_[-]+$ ]] || fail "'$REGISTRY_USER' is not a user name"
[[ $timeout =~ ^[0-9]+$ && $keep =~ ^[1-9][0-9]*$ ]] || fail "The timeout and the images to keep must be numbers"
[[ -f $COMPOSE_FILE ]] || fail "$COMPOSE_FILE is not in the repository"

# GitHub puts an unset secret in as nothing, and NAME= would replace the app's own default. Only the
# name is ever printed, never a value.
readable_settings() {
  awk -v quote="'" '
    /^[ \t\r]*(#|$)/ { next }
    !/^[A-Za-z_][A-Za-z0-9_]*=/ { print "A line of env-file is not NAME=value. A value cannot have a line break." > "/dev/stderr"; exit 1 }
    {
      name = substr($0, 1, index($0, "=") - 1)
      value = substr($0, index($0, "=") + 1)
      if (value == "" || value == quote quote || value == "\"\"") next
      inside = substr(value, 2, length(value) - 2)
      if (substr(value, 1, 1) == quote && (length(value) < 2 || substr(value, length(value)) != quote || index(inside, quote))) {
        print name " in env-file cannot contain a single quote or a line break" > "/dev/stderr"
        exit 1
      }
      print
    }'
}
settings=
if [[ -n ${ENV_FILE:-} ]]; then
  settings=$(readable_settings <<< "$ENV_FILE") || fail "The settings are not usable, so nothing was deployed"
fi

connect "$DEPLOY_HOST" "${DEPLOY_PORT:-22}" "$DEPLOY_USERNAME" "$DEPLOY_SSH_KEY" "${DEPLOY_KNOWN_HOSTS:-}"
in_folder="cd '$DEPLOY_DIRECTORY' && umask 077 &&"
on_server "mkdir -p '$DEPLOY_DIRECTORY' && $in_folder rm -f .env.next && cat > '$COMPOSE_FILE.next'" < "$COMPOSE_FILE"
on_server "$in_folder cat > server-deploy.sh" < "$scripts/server-deploy.sh"
if [[ -n ${ENV_FILE:-} ]]; then
  printf '%s\n' "$settings" | on_server "$in_folder cat > .env.next"
fi

printf '%s' "$REGISTRY_TOKEN" |
  on_server "$in_folder sh server-deploy.sh deploy '$COMPOSE_FILE' '$IMAGE_TAG' '$timeout' '$registry' '$REGISTRY_USER'" ||
  fail "The new version did not start; deploy.log in the app's folder on the server says why"

# Through the public address, so DNS, the proxy and the certificate are checked too.
if [[ -n ${SITE_URL:-} ]]; then
  if ! curl --fail --silent --show-error --location --output /dev/null --max-time 15 \
    --retry "${SITE_RETRIES:-12}" --retry-delay 5 --retry-all-errors "$SITE_URL"; then
    on_server "$in_folder sh server-deploy.sh rollback '$COMPOSE_FILE' '$timeout'" ||
      fail "$SITE_URL does not answer, and going back to the previous version failed too"
    fail "$SITE_URL did not answer, so the previous version is back"
  fi
fi

on_server "$in_folder sh server-deploy.sh finish '$IMAGE' '$keep'"
echo "Deployed $IMAGE:$IMAGE_TAG"
