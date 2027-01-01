#!/usr/bin/env bash
# Deploys to a real SSH server with real containers, all on this machine. It needs Docker, sshd
# and the free ports 2222, 5000 and 8090.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
image=localhost:5000/gateway-test
app=gateway-deploy-test

clean_up() {
  docker rm --force gateway-test-registry >/dev/null 2>&1 || true
  docker compose --project-name "$app" down --volumes --remove-orphans >/dev/null 2>&1 || true
  docker image ls "$image" --quiet | sort -u | xargs -r docker image rm --force >/dev/null 2>&1 || true
  [[ -f $work/sshd.pid ]] && kill "$(cat "$work/sshd.pid")" || true
  rm -rf "$work"
}
trap clean_up EXIT

expect() {
  local description=$1 expected=$2 actual=$3
  if [[ $actual != "$expected" ]]; then
    echo "FAILED: $description: expected '$expected', got '$actual'"
    exit 1
  fi
  echo "ok: $description"
}

ssh-keygen -q -t ed25519 -N '' -f "$work/host"
ssh-keygen -q -t ed25519 -N '' -f "$work/client"
cp "$work/client.pub" "$work/authorized_keys"
"$(command -v sshd || echo /usr/sbin/sshd)" -f /dev/null -p 2222 -h "$work/host" -o ListenAddress=127.0.0.1 -o PidFile="$work/sshd.pid" \
  -o AuthorizedKeysFile="$work/authorized_keys" -o StrictModes=no -o PasswordAuthentication=no

docker run --detach --name gateway-test-registry --publish 127.0.0.1:5000:5000 "${REGISTRY_IMAGE:-registry:2}" >/dev/null
curl --silent --fail --retry 20 --retry-delay 1 --retry-all-errors http://localhost:5000/v2/ >/dev/null

# Each version is a page that says its own name; "broken" exits at once and "silent" serves nothing.
build() {
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo %s > /www/index.html\nCMD %s\n' "$1" "$2" |
    docker build --quiet --tag "$image:$1" - >/dev/null
  docker push --quiet "$image:$1" >/dev/null
  docker image rm "$image:$1" >/dev/null
}
serve='["httpd", "-f", "-p", "80", "-h", "/www"]'
build sha-0000001 "$serve"
build sha-0000002 "$serve"
build sha-0000003 '["false"]'
build sha-0000004 '["sleep", "600"]'
build sha-0000005 "$serve"

mkdir "$work/project" && cd "$work/project"
cat > docker-compose.yml <<YAML
name: $app
services:
  website:
    image: $image:\${IMAGE_TAG:-latest}
    build: .
    init: true
    environment:
      GREETING: \${GREETING:-none}
    ports: ["127.0.0.1:8090:80"]
    healthcheck:
      test: ["CMD", "true"]
      interval: 1s
YAML

deploy() {
  DEPLOY_HOST=127.0.0.1 DEPLOY_PORT=2222 DEPLOY_USERNAME=$(id -un) DEPLOY_SSH_KEY=$(cat "$work/client") \
    DEPLOY_DIRECTORY="${DIRECTORY:-$work/server/app}" DEPLOY_KNOWN_HOSTS="[127.0.0.1]:2222 $(cut -d' ' -f1,2 "$work/host.pub")" \
    IMAGE=$image IMAGE_TAG=$1 COMPOSE_FILE=docker-compose.yml REGISTRY=localhost:5000 REGISTRY_USER=test \
    REGISTRY_TOKEN=test READY_TIMEOUT=20 KEEP_SERVER_IMAGES=2 SITE_URL=http://127.0.0.1:8090/ SITE_RETRIES=1 \
    ENV_FILE="${ENV_FILE:-}" "$root/scripts/deploy.sh" > "$work/log" 2>&1 && echo deployed || echo failed
}
page() { curl --silent http://127.0.0.1:8090/; }
greeting() { docker compose --project-name "$app" exec -T website printenv GREETING; }

expect 'the first version deploys' deployed "$(ENV_FILE="GREETING='hello there'" deploy sha-0000001)"
expect 'the first version is live' sha-0000001 "$(page)"
expect 'its settings arrive' 'hello there' "$(greeting)"
expect 'the settings are private' 600 "$(stat -c %a "$work/server/app/.env")"

expect 'the second version deploys' deployed "$(deploy sha-0000002)"
expect 'the second version is live' sha-0000002 "$(page)"
expect 'the settings stay without new ones' 'hello there' "$(greeting)"

expect 'a version that crashes fails' failed "$(ENV_FILE='GREETING=wrong' deploy sha-0000003)"
expect 'the previous version is back' sha-0000002 "$(page)"
expect 'and so are its settings' 'hello there' "$(greeting)"

expect 'a setting with a quote inside is refused' failed "$(ENV_FILE="GREETING='it's'" deploy sha-0000001)"
expect 'its value is not printed' 0 "$(grep -c "it's" "$work/log")"
expect 'a setting over two lines is refused' failed "$(ENV_FILE=$'GREETING=one\ntwo' deploy sha-0000001)"
expect 'nothing was deployed' sha-0000002 "$(page)"

expect 'a version that does not answer fails' failed "$(deploy sha-0000004)"
expect 'the previous version is back again' sha-0000002 "$(page)"

expect 'an image that does not exist fails' failed "$(deploy sha-9999999)"
expect 'the live version stays' sha-0000002 "$(page)"

expect 'a third good version deploys' deployed "$(deploy sha-0000005)"
expect 'only the newest images stay on the server' 2 "$(docker image ls "$image" --format '{{.Tag}}' | wc -l)"

expect 'empty settings deploy' deployed "$(ENV_FILE=$'GREETING=\'\'\nOTHER=\nLAST=1' deploy sha-0000005)"
expect 'a setting without a value leaves the default' none "$(greeting)"

sed -i "s/:\${IMAGE_TAG:-latest}/:latest/" docker-compose.yml
expect 'a compose file that ignores the tag fails' failed "$(deploy sha-0000001)"
expect 'the reason is in the log' 1 "$(grep -c 'must name its image' "$work/log")"
expect 'the live version stays once more' sha-0000005 "$(page)"

expect 'the home folder is refused' failed "$(DIRECTORY=./ deploy sha-0000001)"
expect 'a parent folder is refused' failed "$(DIRECTORY=app/../other deploy sha-0000001)"
