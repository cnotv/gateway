#!/usr/bin/env bash
# Runs the real Dokku of server/dokku and manages previews on it over SSH, with GitHub's
# restricted key. It needs Docker, root through sudo, Chrome, and the free ports 3022 and 8091.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
sudo=$([[ $(id -u) -eq 0 ]] || echo sudo)
export PREVIEW_DOMAIN=preview.test DOKKU_DATA=$work/data PREVIEW_SSH_PORT=3022 PREVIEW_HTTP_PORT=8091
cp -R "$root/server/dokku" "$work/dokku"
sed 's/^MAXIMUM_PREVIEWS=.*/MAXIMUM_PREVIEWS=2/' "$work/dokku/limits.example" > "$work/dokku/limits"
compose=(docker compose --file "$work/dokku/compose.yaml" --project-name gateway-previews-test)

clean_up() {
  status=$?
  if [[ $status -ne 0 ]]; then tail -20 "$work/log"; $sudo bash -c "tail -n 40 $work/data/var/lib/dokku/data/preview-logs/*" || true; fi
  if [[ -n ${KEEP:-} ]]; then return; fi
  docker rm --force gateway-live >/dev/null 2>&1 || true
  docker ps --all --quiet --filter label=dokku | xargs -r docker rm --force >/dev/null 2>&1 || true
  "${compose[@]}" down >/dev/null 2>&1 || true
  $sudo rm -rf "$work"
}
trap clean_up EXIT

expect() {
  if [[ $3 != "$2" ]]; then
    echo "FAILED: $1: expected '$2', got '$3'"
    exit 1
  fi
  echo "ok: $1"
}

"${compose[@]}" up --detach --build >"$work/log" 2>&1
if [[ ! -e /proc/net/if_inet6 ]]; then
  # nginx refuses to start with an IPv6 address on a machine that has none.
  docker exec dokku bash -c "until [[ -e /etc/nginx/conf.d/00-default-vhost.conf ]]; do sleep 1; done
    sed -i '/listen .*\[/d' /etc/nginx/conf.d/00-default-vhost.conf /var/lib/dokku/core-plugins/available/nginx-vhosts/templates/nginx.conf.sigil"
fi
for _ in $(seq 60); do
  state=$(docker exec dokku curl --silent --output /dev/null --write-out '%{http_code}' http://127.0.0.1:18080/_dokku/health 2>/dev/null || true)
  [[ $state == 200 ]] && break
  sleep 1
done
[[ $state == 200 ]] || docker logs --tail 30 dokku >"$work/log" 2>&1
expect 'Dokku starts' 200 "$state"

ssh-keygen -q -t ed25519 -N '' -f "$work/github"
docker exec --interactive dokku dokku ssh-keys:add github < "$work/github.pub" >/dev/null

export PREVIEW_HOST=127.0.0.1 PREVIEW_PORT=3022 PROJECT=games CONTAINER_PORT=3000 PREVIEW_SSH_KEY PREVIEW_KNOWN_HOSTS
PREVIEW_SSH_KEY=$(cat "$work/github")
PREVIEW_KNOWN_HOSTS=$(ssh-keyscan -p 3022 -t ed25519 127.0.0.1 2>/dev/null)

# shellcheck disable=SC2016
page='#!/bin/sh\necho\necho "$GREETING, $HTTP_X_FORWARDED_PROTO"'
printf '%b\n' "$page" > "$work/page" && chmod +x "$work/page"
cp "$root"/tests/site/* "$work/"
build() {
  local command='["httpd", "-f", "-p", "3000", "-h", "/www"]'
  [[ $1 != broken ]] || command='["false"]'
  printf 'FROM busybox:1.37\nRUN mkdir -p /www/cgi-bin && echo version %s > /www/index.html\nCOPY page /www/cgi-bin/page\nCOPY scroll.html sw.js /www/\nRUN sed -i s/VERSION/%s/ /www/scroll.html\nEXPOSE 3000\nCMD %s\n' "$1" "$1" "$command" > "$work/Dockerfile"
  tar -C "$work" -cf - Dockerfile page scroll.html sw.js | docker build --quiet --tag "gateway-games:$1" - >/dev/null
}

preview() { "$root/scripts/preview-server.sh" "$@" 2>&1 | tee -a "$work/public" >"$work/log" && echo ok || echo failed; }
# Built each time: here Dokku shares its Docker with this test, and it takes the tag away.
deploy() { build "$2" && IMAGE=gateway-games:$2 preview deploy "$1"; }
visit() { curl --silent --max-time 5 --header "Host: games-pr-$1.preview.test" --header 'X-Forwarded-Proto: https' "http://127.0.0.1:8091/${2:-}"; }
list() { "$root/scripts/preview-server.sh" list | tr '\n' ' '; }

expect 'a preview deploys' ok "$(SETTINGS=$'# a comment\nGREETING=it\'s a "test" $HOME' deploy 1 1)"
expect 'it answers at its own address' 'version 1' "$(visit 1)"
expect 'it gets its settings, and knows about HTTPS' "it's a \"test\" \$HOME, https" "$(visit 1 cgi-bin/page)"
expect 'a new push updates it' ok "$(SETTINGS=OTHER=1 deploy 1 2)"
expect 'the new version answers' 'version 2' "$(visit 1)"
expect 'a removed setting is gone' ', https' "$(visit 1 cgi-bin/page)"
expect 'the same image deploys again' ok "$(SETTINGS=GREETING=again deploy 1 2)"
expect 'with its new settings' 'again, https' "$(visit 1 cgi-bin/page)"
compare() { curl --silent --max-time 10 --header 'Host: games-pr-1-compare.preview.test' "${@:2}" "http://127.0.0.1:8091/__compare/$1"; }
build live
docker run --detach --name gateway-live gateway-games:live >/dev/null
live=http://$(docker inspect --format '{{.NetworkSettings.Networks.bridge.IPAddress}}' gateway-live):3000
expect 'a preview can be compared with the live site' ok "$(LIVE_SITE=$live deploy 1 2)"
expect 'the page opens' 1 "$(compare '' | grep -c '<title>Before and after</title>')"
expect 'the live site answers under it' 'version live' "$(compare live/)"
expect 'the preview keeps its own address' 'version 2' "$(visit 1)"
expect 'nothing is written to the live site' 403 "$(compare live/ --request POST --output /dev/null --write-out '%{http_code}')"
COMPARE_HOST=games-pr-1-compare.preview.test COMPARE_PORT=8091 node "$root/tests/compare.browser.ts"
expect 'a live site is found by its name' ok "$(LIVE_SITE=https://example.com deploy 1 2)"
expect 'and answers' 1 "$(compare live/ | grep -c '<title>Example Domain</title>')"
expect 'anything but an address is refused' failed "$(LIVE_SITE='https://example.com;}' deploy 1 2)"
expect 'without a live site there is no page' ok "$(deploy 1 2)"
expect 'so the app answers there' 0 "$(compare '' | grep -c '<title>Before and after</title>' || true)"

expect 'a broken push fails' failed "$(deploy 1 broken)"
expect 'the last good version stays' 'version 2' "$(visit 1)"
container=$(docker ps --quiet --filter label=com.dokku.app-name=games-pr-1 | head -1)
expect 'its memory is limited' $((512 * 1024 * 1024)) "$(docker inspect --format '{{.HostConfig.Memory}}' "$container")"

expect 'a broken first deploy fails' failed "$(deploy 2 broken)"
expect 'and keeps no place' 'games-pr-1 ' "$(list)"
expect 'a second preview deploys' ok "$(deploy 2 1)"
expect 'a third is refused' failed "$(deploy 3 1)"
expect 'with the reason' 1 "$(grep -c 'its maximum of previews' "$work/log")"

as_github() {
  ssh -i "$work/github" -p 3022 -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o LogLevel=ERROR dokku@127.0.0.1 -- "$1" </dev/null >"$work/answer" 2>&1 || true
  if grep -q 'Access denied' "$work/answer"; then echo refused; else echo allowed; fi
}
while read -r command; do
  expect "GitHub's key cannot run: $command" refused "$(as_github "$command")"
done <<'COMMANDS'
apps:list
config:show games-pr-1
docker-options:add games-pr-1 deploy --privileged
storage:mount games-pr-1 /:/host
run games-pr-1 sh
git-receive-pack 'games-pr-1'
ssh-keys:list
--app games-pr-1 previews:list
--trace apps:list
previews:list; dokku apps:list
COMMANDS

expect 'nothing of Dokku itself reaches the public log' 0 "$(grep -cE -- '----->|=====>|nginx' "$work/public" || true)"
expect 'a preview is deleted' ok "$(preview delete 1)"
expect 'deleting it again is fine' ok "$(preview delete 1)"
expect 'only the other one is left' 'games-pr-2 ' "$(list)"
expect 'so is the last one' ok "$(preview delete 2)"
expect 'no preview is left' '' "$(list)"
expect 'no image of a preview is left' 0 "$(docker image ls --format '{{.Repository}}' | grep -c '^dokku/games' || true)"

removed() { curl --silent --max-time 5 --header "Host: $1.preview.test" "${@:3}" "http://127.0.0.1:8091$2"; }
link='https://github.com/cnotv/my-pr-2-games/pull/12'
expect 'a deleted preview shows a page with its pull request' 1 "$(removed games-pr-1 / | grep -c 'href="https://github.com/cnotv/games/pull/1"')"
expect 'on any path, and with -pr- in the project name' 1 "$(removed my-pr-2-games-pr-12 '/a/b.js?c=1' | grep -c "href=\"$link\"")"
expect 'its comparison too' 1 "$(removed my-pr-2-games-pr-12-compare /__compare/ | grep -c "href=\"$link\"")"
expect 'it never counts as a preview that is up' 404 "$(removed games-pr-1 / --output /dev/null --write-out '%{http_code}')"
expect 'any other address gets no answer' 000 "$(removed games / --output /dev/null --write-out '%{http_code}' || true)"
