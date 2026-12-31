#!/usr/bin/env bash
# Runs each time the container starts. Some Docker installs give the socket to the group root,
# which Dokku does not handle, and a change on the server itself is lost when Docker restarts.
# Inside the container this is no new power: whoever reaches the socket already has all of it.
set -eo pipefail

group_id=$(stat -c %g /var/run/docker.sock)
group=$(getent group "$group_id" | cut -d: -f1 || true)
if [[ -z $group ]]; then
  group=host-docker
  groupadd --gid "$group_id" "$group"
fi
usermod --append --groups "$group" dokku
