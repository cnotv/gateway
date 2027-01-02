#!/usr/bin/env bash
# Starts the real Umami and Bugsink, and reads an error back with the script that writes the issues.
# Bugsink calls the text that the script reads unstable, so an update has to pass here first.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
cp server/insights/compose.yaml server/insights/public.conf "$work"
compose() { docker compose --project-name insights-test --project-directory "$work" --file "$work/compose.yaml" "$@"; }
trap 'compose down --volumes > /dev/null 2>&1; rm -rf "$work"' EXIT

sed -e "s/^BUGSINK_ADMIN=.*/BUGSINK_ADMIN=admin@example.com:$(openssl rand -hex 16)/" \
  -e "s/^\([A-Z_]*\(SECRET\|PASSWORD\)\)=\$/\1=$(openssl rand -hex 32)/" \
  server/insights/.env.example > "$work/.env"
compose up --detach --quiet-pull --wait --wait-timeout 120
echo 'ok: both start with the example settings'

export BUGSINK_URL=http://localhost:8011 NO_PROXY=localhost
public=http://localhost:8010
BUGSINK_TOKEN=$(compose exec -T bugsink bugsink-manage create_auth_token 2> /dev/null | tail -n 1)
export BUGSINK_TOKEN
api() {
  curl --fail --silent --show-error --header "Authorization: Bearer $BUGSINK_TOKEN" \
    --header 'Content-Type: application/json' "${@:2}" "$BUGSINK_URL/api/canonical/0/$1"
}
team=$(api teams/ --data '{"name":"owner"}' | jq -r .id)
project=$(api projects/ --data "{\"team\":\"$team\",\"name\":\"my-app\",\"repository_url\":\"https://github.com/owner/my-app\"}" | jq -r .id)
key=$(api "projects/$project/" | jq -r .dsn | sed -E 's#^.*//([^@]+)@.*#\1#')
for _ in 1 2 3; do
  id=$(openssl rand -hex 16)
  jq --null-input --compact-output --arg id "$id" --arg now "$(date -u +%FT%TZ)" '
    {event_id: $id}, {type: "event"},
    {event_id: $id, timestamp: $now, platform: "javascript", environment: "production", exception: {values: [
      {type: "TypeError", value: "x is undefined", mechanism: {type: "onerror", handled: false},
       stacktrace: {frames: [{filename: "../../src/game.ts", function: "move", lineno: 42, in_app: true}]}}]}}' |
    curl --fail --silent --show-error --output /dev/null --header "X-Sentry-Auth: Sentry sentry_key=$key" \
      --data-binary @- "$public/api/$project/envelope/"
done
sleep 5
node tests/insights-read.ts
echo 'ok: a real Bugsink gives the error its place in the source'

status() { curl --silent --output /dev/null --write-out '%{http_code}' "$@"; }
expect() {
  local answer
  answer=$(status "${@:2}")
  [[ $answer == "$1" ]] || { echo "expected $1 but got $answer: ${*:2}" >&2; exit 1; }
}
token=$(curl --fail --silent --header 'Content-Type: application/json' \
  --data '{"username":"admin","password":"umami"}' http://localhost:8012/api/auth/login | jq -r .token)
site=$(curl --fail --silent --header "Authorization: Bearer $token" --header 'Content-Type: application/json' \
  --data '{"name":"my-app","domain":"app.example.com"}' http://localhost:8012/api/websites | jq -r .id)
visit="{\"type\":\"event\",\"payload\":{\"website\":\"$site\",\"hostname\":\"app.example.com\",\"url\":\"/\"}}"
expect 200 "$public/script.js"
expect 200 --user-agent 'Mozilla/5.0 (X11; Linux x86_64) Chrome/150' --header 'Content-Type: application/json' --data "$visit" "$public/api/send"
echo 'ok: a visit is counted through the public address'

for path in / /login /accounts/login/ /api/auth/login /api/websites /api/canonical/0/projects/ /api/0/ "/api/$project/envelope/../../canonical/0/projects/" /admin; do
  expect 404 --path-as-is --header "Authorization: Bearer $BUGSINK_TOKEN" "$public$path"
done
echo 'ok: nothing else answers there, not even with the right token'

private=$(compose port bugsink 8000) && [[ $private == 127.0.0.1:* ]]
private=$(compose port umami 3000) && [[ $private == 127.0.0.1:* ]]
echo 'ok: both tools listen on the server itself only'
