#!/bin/sh
# Runs on the server, inside the app's own folder. Plain sh, whatever shell the SSH user has.
#   server-deploy.sh deploy <compose file> <image tag> <timeout> <registry> <registry user>  (token on stdin)
#   server-deploy.sh rollback <compose file> <timeout>
#   server-deploy.sh finish <image> <images to keep>
#
# GitHub shows what this prints, and in a public repository anyone can read it. So Docker's own
# output and the app's logs go to deploy.log here, and only a plain result is printed.
set -eu
umask 077

action=$1
shift

restore_previous() {
  compose_file=$1
  timeout=$2
  if [ ! -f "$compose_file.previous" ]; then
    echo "There is no earlier version to go back to." >&2
    return 1
  fi
  cp "$compose_file.previous" "$compose_file"
  if [ -f .env.previous ]; then cp .env.previous .env; else rm -f .env; fi
  # Never pull: the old image is still on this server, while a moving tag such as latest may
  # already mean the version that just failed.
  docker compose --file "$compose_file" up --detach --pull never --no-build --remove-orphans \
    --wait --wait-timeout "$timeout" >> deploy.log 2>&1
  echo "The previous version is running again."
}

deploy() {
  compose_file=$1
  image_tag=$2
  timeout=$3
  registry=$4
  registry_user=$5

  : > deploy.log
  rm -f "$compose_file.previous" .env.previous
  if [ -f "$compose_file" ]; then cp "$compose_file" "$compose_file.previous"; fi
  if [ -f .env ]; then cp .env .env.previous; fi

  mv "$compose_file.next" "$compose_file"
  if [ -f .env.next ]; then mv .env.next .env; fi
  touch .env
  { grep -v '^IMAGE_TAG=' .env || true; } > .env.tagged
  # A last line without a line break would swallow the tag.
  if [ -s .env.tagged ] && [ -n "$(tail -c 1 .env.tagged)" ]; then echo >> .env.tagged; fi
  echo "IMAGE_TAG=$image_tag" >> .env.tagged
  mv .env.tagged .env

  if start_new_version; then return 0; fi
  echo "The new version did not start." >&2
  docker compose --file "$compose_file" logs --tail 50 >> deploy.log 2>&1 || true
  restore_previous "$compose_file" "$timeout" || true
  return 1
}

# Called as a condition, where set -e does nothing, so every step says what happens when it fails.
start_new_version() {
  docker compose --file "$compose_file" config --images < /dev/null > .images 2>> deploy.log || return 1
  if ! grep -q ":$image_tag\$" .images; then
    rm -f .images
    echo "$compose_file must name its image with the tag \${IMAGE_TAG:-latest}" >&2
    return 1
  fi
  rm -f .images
  # A service that can also be built, for local use, is pulled like the others: the sources are not here.
  docker login "$registry" --username "$registry_user" --password-stdin >> deploy.log 2>&1 || return 1
  docker compose --file "$compose_file" pull >> deploy.log 2>&1
  pulled=$?
  docker logout "$registry" >> deploy.log 2>&1 || true
  [ "$pulled" -eq 0 ] || return 1
  docker compose --file "$compose_file" up --detach --no-build --remove-orphans --wait --wait-timeout "$timeout" \
    >> deploy.log 2>&1
}

# Every release has its own tag, so `docker image prune` alone would keep them all and fill the disk.
finish() {
  image=$1
  keep=$2
  docker image ls "$image" --format '{{.Repository}}:{{.Tag}}' | grep -v ':<none>$' | tail -n "+$((keep + 1))" |
    while read -r old_image; do
      # Docker refuses to remove an image that a container uses, which is what we want.
      docker image rm "$old_image" >> deploy.log 2>&1 || true
    done
  docker image prune --force >> deploy.log 2>&1
}

case "$action" in
  deploy) deploy "$@" ;;
  rollback) restore_previous "$@" ;;
  finish) finish "$@" ;;
  *) echo "Unknown action: $action" >&2; exit 2 ;;
esac
