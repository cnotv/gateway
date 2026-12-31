#!/usr/bin/env bash
# Sourced by the scripts that reach a server. Sets up the key and gives them `on_server`.
fail() {
  echo "::error::$1"
  exit 1
}

# connect <host> <port> <user> <private key> <known hosts or nothing>
connect() {
  ssh_folder=$(mktemp -d)
  trap 'rm -rf "$ssh_folder"' EXIT
  (umask 077 && printf '%s\n' "$4" > "$ssh_folder/key")
  local host_check=accept-new
  if [[ -n $5 ]]; then
    printf '%s\n' "$5" > "$ssh_folder/known_hosts"
    host_check=yes
  fi
  ssh_command=(ssh -i "$ssh_folder/key" -p "$2"
    -o LogLevel=ERROR -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=15 -o ServerAliveInterval=15
    -o StrictHostKeyChecking="$host_check" -o UserKnownHostsFile="$ssh_folder/known_hosts"
    "$3@$1" --)
}

on_server() {
  "${ssh_command[@]}" "$1"
}
