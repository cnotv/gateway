#!/bin/sh
# Runs on the server, sent there by dokku-update.sh. Plain sh, whatever shell the SSH user has.
#   <folder of server/dokku> <commit> <seconds Dokku may take to start>
#
# GitHub shows what this prints, and in a public repository anyone can read it. So the output of
# git and Docker goes to deploy.log, and only a plain result is printed.
set -eu

is_ready() {
  docker exec dokku curl --silent --fail --max-time 5 http://127.0.0.1:18080/_dokku/health
}

# Called as a condition, where set -e does nothing, so every step says what happens when it fails.
start_dokku() {
  # Built first: until the new image is there, the running Dokku stays as it is. The attestation
  # holds the time of the build, which would make every image a new one and restart Dokku for nothing.
  BUILDX_NO_DEFAULT_ATTESTATIONS=1 docker compose build || return 1
  # A preview that is being deployed right now gets to finish. As dokku, because a lock that
  # belongs to root would shut the previews plugin out.
  docker exec --user dokku dokku flock --wait 900 /tmp/previews.lock true || true
  docker compose up --detach || return 1
  waited=0
  until is_ready; do
    [ "$waited" -lt "$timeout" ] || return 1
    sleep 2
    waited=$((waited + 2))
  done
}

main() {
  folder=$1
  commit=$2
  timeout=$3
  cd "$folder" 2> /dev/null || { echo "DEPLOY_DIRECTORY is not a folder on the server." >&2; exit 1; }
  log=$PWD/deploy.log
  : > "$log"

  previous=$(git rev-parse HEAD 2>> "$log") || { echo "DEPLOY_DIRECTORY is not in a clone of gateway." >&2; exit 1; }
  if ! { git fetch origin main && git merge --ff-only "$commit"; } >> "$log" 2>&1; then
    echo "The clone on the server cannot move to this commit. Nothing was changed." >&2
    exit 1
  fi

  if start_dokku >> "$log" 2>&1; then
    docker image prune --force >> "$log" 2>&1 || true
    echo "The preview server is up to date."
    return
  fi

  echo "The new version did not start." >&2
  docker logs --tail 50 dokku >> "$log" 2>&1 || true
  # Keeps the files that only exist on the server, such as .env and limits.
  if git reset --keep "$previous" >> "$log" 2>&1 && start_dokku >> "$log" 2>&1; then
    echo "The previous version is running again." >&2
  else
    echo "Going back to the previous version failed too." >&2
  fi
  exit 1
}

# On the last line, so the shell has read all of this before a command could read it instead.
main "$@" < /dev/null
