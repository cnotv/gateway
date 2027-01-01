#!/usr/bin/env bash
# Talks to the previews plugin of server/dokku:
#   preview-server.sh deploy <pull request>    the image is $IMAGE, its settings are $SETTINGS,
#                                              and $LIVE_SITE is what to compare it with, if any
#   preview-server.sh delete <pull request>
#   preview-server.sh list
set -euo pipefail

: "${PREVIEW_HOST:?The preview-host secret is not set}" "${PREVIEW_SSH_KEY:?The preview-ssh-key secret is not set}"
# shellcheck source=scripts/ssh.sh
source "$(dirname "$0")/ssh.sh"
connect "$PREVIEW_HOST" "${PREVIEW_PORT:-3022}" dokku "$PREVIEW_SSH_KEY" "${PREVIEW_KNOWN_HOSTS:-}"

case "$1" in
  deploy)
    # The settings travel in the stream, not in the command, which others on the server could read.
    {
      printf '%s' "${SETTINGS:-}" | base64 --wrap=0
      echo
      docker image save "$IMAGE"
    } | on_server "previews:deploy $PROJECT $2 $CONTAINER_PORT $IMAGE${LIVE_SITE:+ $LIVE_SITE}"
    ;;
  delete) on_server "previews:delete $PROJECT $2" < /dev/null ;;
  list) on_server previews:list < /dev/null ;;
  *) fail "Unknown action: $1" ;;
esac
