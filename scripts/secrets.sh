#!/usr/bin/env bash
# The names of the server secrets, the same in every project, and what keeps them that way.
# This list is the only place to change a name: the script and the shared checks both read it.
#
#   secrets.sh <user@server> [-i key] [project...]   sets what is missing, removes what is outdated
#   secrets.sh private <user@server> [-i key] [project...]
#                                                    lets deploys reach the server through Tailscale only
#   secrets.sh report [project...]                   prints which names each project has, never a value
#   secrets.sh lint [folder]                         fails when a workflow uses any other name
#
# Without project names it covers every repository of yours that already has a server secret.
# It runs on your own machine with gh signed in, and has to work with the bash 3.2 of macOS.
set -euo pipefail
# Questions are answered here, also from inside a loop that reads something else.
exec 3<&0

SERVER_NAMES='DEPLOY_HOST DEPLOY_PORT DEPLOY_USERNAME DEPLOY_SSH_KEY DEPLOY_KNOWN_HOSTS'
PREVIEW_NAMES='PREVIEW_HOST PREVIEW_PORT PREVIEW_SSH_KEY PREVIEW_KNOWN_HOSTS'
NETWORK_NAMES='TAILSCALE_CLIENT_ID'
OUTDATED_PATTERN='(HETZNER|SERVER)_(HOST|PORT|USERNAME|SSH_KEY|KNOWN_HOSTS|TARGET_DIR)'

stop() {
  echo "$1" >&2
  exit 1
}

new_name() {
  case $1 in
    *_TARGET_DIR) echo DEPLOY_DIRECTORY ;;
    *) echo "DEPLOY_${1#*_}" ;;
  esac
}

contains() {
  grep -qxF -- "$2" <<< "$1"
}

is_complete() {
  local name
  for name in $2; do
    contains "$1" "$name" || return 1
  done
}

lint() {
  local folder=${1:-.github/workflows} failed='' name file key used expected
  [[ -d $folder ]] || stop "$folder is not a folder"
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    echo "::error::$name is outdated. Use secrets.$(new_name "${name#secrets.}")."
    failed=yes
  done <<< "$(grep -rhoE "secrets\.$OUTDATED_PATTERN\b" "$folder" | sort -u)"
  if grep -rqE 'vars\.DEPLOY_DIRECTORY\b' "$folder"; then
    echo '::error::DEPLOY_DIRECTORY is a secret, not a variable. Use secrets.DEPLOY_DIRECTORY.'
    failed=yes
  fi
  # What a project passes to the shared workflows has to come from the secret of the same name.
  while IFS=' ' read -r file key used; do
    [[ -n $file ]] || continue
    case $key in
      preview-* | tailscale-client-id) expected=$(tr 'a-z-' 'A-Z_' <<< "$key") ;;
      *) expected=DEPLOY_$(tr 'a-z-' 'A-Z_' <<< "$key") ;;
    esac
    [[ $used == "$expected" || $used =~ ^$OUTDATED_PATTERN$ ]] && continue
    echo "::error file=$file::$key takes secrets.$used. Use secrets.$expected."
    failed=yes
  done <<< "$(
    grep -rlE 'uses: +cnotv/gateway/' "$folder" | while IFS= read -r file; do
      sed -nE "s#^ +(host|port|username|ssh-key|known-hosts|directory|preview-[a-z-]+|tailscale-client-id): +\\$\\{\\{ *secrets\\.([A-Z_0-9]+).*#$file \\1 \\2#p" "$file"
    done
  )"
  [[ -z $failed ]] || exit 1
  echo 'Every server secret has its shared name.'
}

secrets_of() {
  gh secret list --repo "$owner/$1" --json name --jq '.[].name'
}

variables_of() {
  gh variable list --repo "$owner/$1" --json name --jq '.[].name'
}

is_server_secret() {
  grep -qE "^($OUTDATED_PATTERN|(DEPLOY|PREVIEW)_[A-Z_]+|TAILSCALE_CLIENT_ID)$" <<< "$1"
}

# This repository deploys the preview server itself and has no previews. A project that never deploys
# to the server only needs the names for previews. Both go through Tailscale.
names_for() {
  if [[ $1 == gateway ]]; then
    echo "$SERVER_NAMES DEPLOY_DIRECTORY $NETWORK_NAMES"
  elif grep -qE "^($OUTDATED_PATTERN|DEPLOY_[A-Z_]+)$" <<< "$2"; then
    echo "$SERVER_NAMES DEPLOY_DIRECTORY $PREVIEW_NAMES $NETWORK_NAMES"
  else
    echo "$PREVIEW_NAMES $NETWORK_NAMES"
  fi
}

outdated_in() {
  grep -E "^$OUTDATED_PATTERN$" <<< "$1" || true
}

find_projects() {
  owner=$(gh api user --jq .login) || stop 'Sign in first: gh auth login'
  if [[ $# -gt 0 ]]; then
    projects=$(printf '%s\n' "$@")
    return
  fi
  echo "Looking through the repositories of $owner" >&2
  local project names
  projects=''
  for project in $(gh repo list "$owner" --limit 500 --no-archived --source --json name --jq '.[].name' | sort); do
    names=$(secrets_of "$project" 2> /dev/null) || continue
    is_server_secret "$names" && projects="$projects$project
"
  done
  [[ -n $projects ]] || stop 'No repository has a server secret yet. Name the projects after the command.'
}

report() {
  local project names name text=''
  for project in $projects; do
    names=$(secrets_of "$project")
    local missing='' outdated
    for name in $(names_for "$project" "$names"); do
      contains "$names" "$name" || missing="$missing $name"
    done
    outdated=$(outdated_in "$names" | tr '\n' ' ')
    contains "$(variables_of "$project")" DEPLOY_DIRECTORY && outdated="$outdated DEPLOY_DIRECTORY(variable)"
    text="$text$project: $([[ -z $missing$outdated ]] && echo 'all set' || echo "${missing:+missing$missing. }${outdated:+outdated $outdated}")
"
  done
  printf '\n%s' "$text"
  if command -v pbcopy > /dev/null; then
    printf '%s' "$text" | pbcopy
    echo 'Copied. It holds names only, so you can paste it into a chat.'
  fi
}

ask() {
  local answer=''
  read -r -p "$1${2:+ [$2]}: " answer <&3 || true
  echo "${answer:-${2:-}}"
}

on_server() {
  ssh ${identity[@]+"${identity[@]}"} -o ConnectTimeout=15 "$target" "$@" < /dev/null
}

read_target() {
  local settings
  settings=$(ssh -G "$target")
  server_host=$(awk '$1 == "hostname" { print $2 }' <<< "$settings")
  server_port=$(awk '$1 == "port" { print $2 }' <<< "$settings")
  server_user=$(awk '$1 == "user" { print $2 }' <<< "$settings")
  on_server true || stop "Cannot sign in to $target over SSH"
}

# One line for known_hosts. SSH writes the port of an address only when it is not 22.
known_host() {
  if [[ $2 == 22 ]]; then echo "$1 $3"; else echo "[$1]:$2 $3"; fi
}

check_key() {
  [[ $1 == *'PRIVATE KEY'* ]] || stop 'That is not a private key'
}

# Tailscale's own SSH may answer on port 22 of its address, and it knows no keys. So the server's SSH is
# offered there on a second port, which the internet does not reach.
collect_address() {
  local offered host_key
  DEPLOY_HOST=$(on_server 'tailscale ip -4' | head -n 1)
  [[ -n $DEPLOY_HOST ]] || stop 'Found no Tailscale address on the server'
  DEPLOY_PORT=$(ask 'Port for deploys on the Tailscale address' 2222)
  [[ $DEPLOY_PORT =~ ^[1-9][0-9]*$ && $DEPLOY_PORT != 22 ]] || stop 'That has to be a port other than 22'
  offered=$(on_server 'tailscale serve status --json' | tr -d ' \n')
  if [[ $offered != *"\"$DEPLOY_PORT\":{\"TCPForward\":\"127.0.0.1:$server_port\""* ]]; then
    [[ $offered != *"\"$DEPLOY_PORT\":{"* ]] || stop "The server already offers something else on port $DEPLOY_PORT"
    on_server "tailscale serve --bg --tcp=$DEPLOY_PORT tcp://127.0.0.1:$server_port" > /dev/null
  fi
  host_key=$(on_server "cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub")
  [[ -n $host_key && $(ssh-keyscan -t ed25519 -p "$DEPLOY_PORT" "$DEPLOY_HOST" 2> /dev/null | cut -d' ' -f2,3) == "$host_key" ]] ||
    stop "The server does not answer on port $DEPLOY_PORT of its Tailscale address. Is this machine on the same network? Nothing was changed on GitHub."
  DEPLOY_KNOWN_HOSTS=$(known_host "$DEPLOY_HOST" "$DEPLOY_PORT" "$host_key")
}

collect_deploy() {
  local path
  collect_address
  DEPLOY_USERNAME=$server_user
  path=$(ask 'Path on this machine of the private key GitHub deploys with (Enter makes a new one and lets it into the server)')
  if [[ -z $path ]]; then
    path=$work/deploy
    ssh-keygen -q -t ed25519 -N '' -C github-deploy -f "$path"
    on_server "umask 077; mkdir -p ~/.ssh && printf '\n%s\n' '$(cat "$path.pub")' >> ~/.ssh/authorized_keys"
  fi
  path=${path/#\~/$HOME}
  DEPLOY_SSH_KEY=$(cat "$path")
  check_key "$DEPLOY_SSH_KEY"
  printf '%s\n' "$DEPLOY_KNOWN_HOSTS" > "$work/known_hosts"
  ssh -i "$path" -p "$DEPLOY_PORT" -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=15 \
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$work/known_hosts" "$DEPLOY_USERNAME@$DEPLOY_HOST" true < /dev/null ||
    stop 'The server does not accept that key at that address. Nothing was changed on GitHub.'
}

collect_preview() {
  local published path
  PREVIEW_HOST=$(on_server 'tailscale ip -4' | head -n 1)
  published=$(on_server 'docker port dokku 22' | head -n 1)
  PREVIEW_PORT=${published##*:}
  [[ -n $PREVIEW_HOST && -n $PREVIEW_PORT ]] || stop 'Found no Tailscale address or no container named dokku on the server'
  PREVIEW_KNOWN_HOSTS=$(known_host "$PREVIEW_HOST" "$PREVIEW_PORT" \
    "$(on_server "ssh-keyscan -t ed25519 -p $PREVIEW_PORT 127.0.0.1 2>/dev/null" | cut -d' ' -f2,3)")
  [[ $PREVIEW_KNOWN_HOSTS == *' ssh-'* ]] || stop 'Dokku does not answer on the server'
  path=$(ask "Path on the server of the private key Dokku knows as github")
  PREVIEW_SSH_KEY=$(on_server "cat '$path'")
  check_key "$PREVIEW_SSH_KEY"
}

collect_network() {
  TAILSCALE_CLIENT_ID=$(ask 'Client ID of the GitHub credential in Tailscale')
  [[ -n $TAILSCALE_CLIENT_ID ]] || stop 'The client ID is needed'
}

# The folder that the running app was started from, found by the name of its image.
find_directory() {
  local folder image=$1
  # Compose names the image it builds after its own project and the service.
  [[ $1 != gateway ]] || image=previews-dokku
  folder=$(awk -F '\t' -v project="$image" '{ image = $1; sub(/.*\//, "", image); sub(/[:@].*/, "", image); if (image == project && $2 != "") { print $2; exit } }' <<< "$containers")
  [[ -n $folder ]] || folder=$(ask "Full path of $1's folder on the server (Enter skips it)")
  [[ -z $folder || $folder =~ ^/[A-Za-z0-9._/-]+$ ]] || stop "'$folder' is not a full path"
  echo "$folder"
}

# A name stays until the main branch has stopped using it, so no deploy loses its secrets.
is_used() {
  local files file
  files=$(gh api "repos/$owner/$1/contents/.github/workflows" --jq '.[].name' 2> /dev/null) || return 0
  for file in $files; do
    # Read first, then search: a file that cannot be read counts as using the name.
    local text
    text=$(gh api "repos/$owner/$1/contents/.github/workflows/$file" -H 'Accept: application/vnd.github.raw') || return 0
    grep -qE "$2([^A-Z_0-9]|$)" <<< "$text" && return 0
  done
  return 1
}

# Shows what is going to be set, and sets it after a yes. Each line names a project and a secret.
set_secrets() {
  local plan=${1%$'\n'} project name
  echo
  echo 'This sets:'
  awk '{ names[$1] = names[$1] " " $2; if (!seen[$1]++) order[++count] = $1 } END { for (i = 1; i <= count; i++) print "  " order[i] ":" names[order[i]] }' <<< "$plan"
  [[ $(ask 'Type yes to go on') == yes ]] || stop 'Nothing was changed on GitHub.'
  while read -r project name; do
    if [[ $name == DEPLOY_DIRECTORY ]]; then
      [[ -f $work/$project.directory ]] || continue
      gh secret set "$name" --repo "$owner/$project" < "$work/$project.directory"
    else
      # Through standard input, so that no value shows in the list of running programs.
      printf '%s' "${!name}" | gh secret set "$name" --repo "$owner/$project"
    fi
  done <<< "$plan"
}

# The key, the user and the folder stay. Only the way to the server changes.
make_private() {
  local project names name plan=''
  for project in $projects; do
    names=$(secrets_of "$project")
    is_complete "$names" "$SERVER_NAMES" || continue
    for name in DEPLOY_HOST DEPLOY_PORT DEPLOY_KNOWN_HOSTS; do
      plan="$plan$project $name
"
    done
    contains "$names" TAILSCALE_CLIENT_ID || plan="$plan$project TAILSCALE_CLIENT_ID
"
  done
  [[ -n $plan ]] || stop 'None of these projects deploys to the server yet'
  read_target
  collect_address
  if grep -q ' TAILSCALE_CLIENT_ID$' <<< "$plan"; then collect_network; fi
  set_secrets "$plan"
  echo "Done. Let tag:ci reach port $DEPLOY_PORT in Tailscale, and deploy once before you close the public port."
}

update() {
  local project names wanted group name folder plan='' kept=''
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  chmod 700 "$work"

  for project in $projects; do
    names=$(secrets_of "$project")
    wanted=$(names_for "$project" "$names")
    # A key, its address and its host line belong together, so they are only ever set together.
    for group in "$SERVER_NAMES" DEPLOY_DIRECTORY "$PREVIEW_NAMES" "$NETWORK_NAMES"; do
      [[ $wanted == *"$group"* ]] || continue
      is_complete "$names" "$group" && continue
      for name in $group; do
        plan="$plan$project $name
"
      done
    done
  done

  if [[ -n $plan ]]; then
    read_target
    if grep -q ' DEPLOY_HOST$' <<< "$plan"; then collect_deploy; fi
    if grep -q ' PREVIEW_HOST$' <<< "$plan"; then collect_preview; fi
    if grep -q ' TAILSCALE_CLIENT_ID$' <<< "$plan"; then collect_network; fi
    containers=$(on_server "docker ps --all --format '{{.Image}}\t{{.Label \"com.docker.compose.project.working_dir\"}}'")
    echo
    while read -r project name; do
      if [[ $name == DEPLOY_DIRECTORY ]]; then
        folder=$(find_directory "$project")
        if [[ -z $folder ]]; then
          echo "$project: no folder, so DEPLOY_DIRECTORY stays unset"
          continue
        fi
        echo "$project: $folder"
        printf '%s' "$folder" > "$work/$project.directory"
      fi
    done <<< "${plan%$'\n'}"
    set_secrets "$plan"
  fi

  for project in $projects; do
    names=$(secrets_of "$project")
    for name in $(outdated_in "$names"); do
      if is_used "$project" "secrets\.$name" || ! contains "$names" "$(new_name "$name")"; then
        kept=yes
      else
        gh secret delete "$name" --repo "$owner/$project"
      fi
    done
    if contains "$(variables_of "$project")" DEPLOY_DIRECTORY; then
      if is_used "$project" 'vars\.DEPLOY_DIRECTORY' || ! contains "$names" DEPLOY_DIRECTORY; then
        kept=yes
      else
        gh variable delete DEPLOY_DIRECTORY --repo "$owner/$project"
      fi
    fi
  done
  report
  [[ -z $kept ]] || echo 'The outdated names are still in use. Run this again once the projects have moved to the new ones.'
}

case ${1:-} in
  lint)
    lint "${2:-}"
    ;;
  report)
    shift
    find_projects "$@"
    report
    ;;
  '' | -*)
    stop 'Usage: secrets.sh [private] <user@server> [-i key] | report | lint'
    ;;
  *)
    action=update
    if [[ $1 == private ]]; then
      action=make_private
      shift
    fi
    target=${1:?The server is missing, such as user@server}
    shift
    identity=()
    if [[ ${1:-} == -i ]]; then
      identity=(-i "${2:?The path of the key is missing}")
      shift 2
    fi
    find_projects "$@"
    "$action"
    ;;
esac
