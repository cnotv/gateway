#!/usr/bin/env bash
# Updates a small stand-in for Dokku over real SSH, from a real git repository. It needs Docker,
# sshd and the free port 2223, and no container named dokku.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)

clean_up() {
  status=$?
  if [[ $status -ne 0 ]]; then tail -n 20 "$work/public" "$work/server/server/dokku/deploy.log" || true; fi
  docker compose --project-name gateway-update-test down --rmi local >/dev/null 2>&1 || true
  [[ -f $work/sshd.pid ]] && kill "$(cat "$work/sshd.pid")" || true
  rm -rf "$work"
}
trap clean_up EXIT

expect() {
  if [[ $3 != "$2" ]]; then
    echo "FAILED: $1: expected '$2', got '$3'"
    exit 1
  fi
  echo "ok: $1"
}

ssh-keygen -q -t ed25519 -N '' -f "$work/host"
ssh-keygen -q -t ed25519 -N '' -f "$work/client"
cp "$work/client.pub" "$work/authorized_keys"
"$(command -v sshd || echo /usr/sbin/sshd)" -f /dev/null -p 2223 -h "$work/host" -o ListenAddress=127.0.0.1 -o PidFile="$work/sshd.pid" \
  -o AuthorizedKeysFile="$work/authorized_keys" -o StrictModes=no -o PasswordAuthentication=no

# The image of the real Dokku, for its curl, flock and dokku user, but it only answers the health check.
git init --quiet --initial-branch main "$work/origin"
folder=$work/origin/server/dokku
mkdir -p "$folder"
cp "$root/.gitignore" "$work/origin/"
sed -n '/^FROM/p' "$root/server/dokku/Dockerfile" | tail -n 1 > "$folder/Dockerfile"
cat >> "$folder/Dockerfile" <<'DOCKERFILE'
COPY nginx.conf version /
ENTRYPOINT ["nginx", "-c", "/nginx.conf", "-g", "daemon off;"]
DOCKERFILE
cat > "$folder/compose.yaml" <<'YAML'
name: gateway-update-test
services:
  dokku:
    build: .
    container_name: dokku
    environment:
      LIMIT: ${LIMIT:?set LIMIT in .env}
YAML
release() {
  echo "$1" > "$folder/version"
  printf 'events {}\nhttp { server { listen 127.0.0.1:18080; location / { return %s; } } }\n' "$2" > "$folder/nginx.conf"
  git -C "$work/origin" add --all
  git -C "$work/origin" -c user.name=test -c user.email=test@example.com commit --quiet --message "$1"
  git -C "$work/origin" rev-parse HEAD
}

update() {
  DEPLOY_HOST=127.0.0.1 DEPLOY_PORT=2223 DEPLOY_USERNAME=$(id -un) DEPLOY_SSH_KEY=$(cat "$work/client") \
    DEPLOY_DIRECTORY="${DIRECTORY:-$work/server/server/dokku}" DEPLOY_KNOWN_HOSTS="[127.0.0.1]:2223 $(cut -d' ' -f1,2 "$work/host.pub")" \
    READY_TIMEOUT=6 "$root/scripts/dokku-update.sh" "$1" > "$work/log" 2>&1 && echo updated || echo failed
  cat "$work/log" >> "$work/public"
}
version() { docker exec dokku cat /version; }
started() { docker inspect --format '{{.State.StartedAt}}' dokku; }

first=$(release first 200)
git clone --quiet "$work/origin" "$work/server"
echo LIMIT=1 > "$work/server/server/dokku/.env"

expect 'the first update starts Dokku' updated "$(update "$first")"
expect 'with the first version' first "$(version)"
before=$(started)
expect 'the same version again is fine' updated "$(update "$first")"
expect 'and does not restart it' "$before" "$(started)"

second=$(release second 200)
docker exec --detach --user dokku dokku flock /tmp/previews.lock sh -c 'sleep 5; touch /tmp/deployed; sleep 1'
SECONDS=0
expect 'a new version updates' updated "$(update "$second")"
expect 'after the running preview deploy' yes "$([[ $SECONDS -ge 5 ]] && echo yes || echo no)"
expect 'to the second version' second "$(version)"
expect "the server's own settings stay" LIMIT=1 "$(cat "$work/server/server/dokku/.env")"

broken=$(release broken 503)
expect 'a version that does not start fails' failed "$(update "$broken")"
expect 'the log says so' 1 "$(grep -c 'previous version is running again' "$work/log")"
expect 'the previous version is back' second "$(version)"
third=$(release third 200)
expect 'the next good version updates' updated "$(update "$third")"
expect 'to the third version' third "$(version)"

echo mine > "$work/server/server/dokku/version"
fourth=$(release fourth 200)
expect 'a file changed by hand on the server stops the update' failed "$(update "$fourth")"
expect 'and stays' mine "$(cat "$work/server/server/dokku/version")"
expect 'the running version stays too' third "$(version)"

expect 'another folder is refused' failed "$(DIRECTORY=/tmp/../etc update "$fourth")"
expect 'nothing about the server reaches the public log' 0 "$(grep -cE "$work|nginx|sha256|Container" "$work/public" || true)"
