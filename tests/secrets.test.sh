#!/usr/bin/env bash
# Runs the script against a pretend GitHub, kept in folders, and a pretend server.
# shellcheck disable=SC2016
set -euo pipefail
cd "$(dirname "$0")/.."
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
export fixture

expect() {
  if [[ $2 == "$3" ]]; then echo "ok: $1"; else printf 'FAILED: %s\n  wanted: %s\n  got: %s\n' "$1" "$2" "$3"; exit 1; fi
}

mkdir -p "$fixture/bin" "$fixture/home"
cat > "$fixture/bin/gh" <<'SCRIPT'
#!/usr/bin/env bash
args=" $* "
project=$(sed -nE 's#.* --repo owner/([^ ]+) .*#\1#p; s#.* repos/owner/([^/]+)/.*#\1#p' <<< "$args")
folder=$fixture/github/$project
case "$1 $2" in
  'api user') echo owner ;;
  'repo list') ls "$fixture/github" ;;
  'secret list') ls "$folder/secrets" ;;
  'variable list') ls "$folder/variables" ;;
  'secret set') cat > "$folder/secrets/$3" ;;
  'secret delete' | 'variable delete') rm "$folder/$1s/$3" ;;
  "api repos/owner/$project/contents/.github/workflows") [[ ! -f $folder/unreadable ]] && ls "$folder/workflows" ;;
  *) cat "$folder/workflows/${2##*/}" ;;
esac
SCRIPT
cat > "$fixture/bin/ssh" <<'SCRIPT'
#!/usr/bin/env bash
case "$*" in
  '-G '*) printf 'hostname 203.0.113.5\nport 22\nuser deployer\n' ;;
  *authorized_keys*) echo added >> "$fixture/keys" ;;
  *ssh_host_ed25519*) echo 'ssh-ed25519 SERVERKEY' ;;
  *'tailscale ip'*) echo 100.64.0.1 ;;
  *'serve status'*) cat "$fixture/serve" ;;
  *'serve --bg --tcp=2222 tcp://127.0.0.1:22') echo '{ "TCP": { "2222": { "TCPForward": "127.0.0.1:22" } } }' > "$fixture/serve" ;;
  *'docker port'*) echo 127.0.0.1:2200 ;;
  *ssh-keyscan*) echo '[127.0.0.1]:2200 ssh-ed25519 DOKKUKEY' ;;
  *"cat '/keys/github'"*) echo '-----BEGIN OPENSSH PRIVATE KEY----- preview' ;;
  *'docker ps'*) printf 'ghcr.io/owner/old-app-server:latest\t/srv/wrong\nghcr.io/owner/old-app:sha-1\t/srv/old-app\npreviews-dokku\t/srv/gateway/server/dokku\n' ;;
  *' true') exit 0 ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
SCRIPT
printf '#!/usr/bin/env bash\necho "[$5]:$4 ssh-ed25519 $(cat "$fixture/answers")"\n' > "$fixture/bin/ssh-keyscan"
echo SERVERKEY > "$fixture/answers"
echo '{}' > "$fixture/serve"
printf '#!/usr/bin/env bash\ncat > "$fixture/clipboard"\n' > "$fixture/bin/pbcopy"
chmod +x "$fixture"/bin/*
export PATH="$fixture/bin:$PATH" HOME="$fixture/home"

project() {
  mkdir -p "$fixture/github/$1"/{secrets,variables,workflows}
  local name
  for name in $2; do echo old > "$fixture/github/$1/secrets/$name"; done
}
server='DEPLOY_HOST DEPLOY_PORT DEPLOY_USERNAME DEPLOY_SSH_KEY DEPLOY_KNOWN_HOSTS DEPLOY_DIRECTORY'
preview='PREVIEW_HOST PREVIEW_PORT PREVIEW_SSH_KEY PREVIEW_KNOWN_HOSTS TAILSCALE_CLIENT_ID'
project old-app 'HETZNER_HOST HETZNER_TARGET_DIR NPM_TOKEN'
echo 'host: ${{ secrets.HETZNER_HOST }}' > "$fixture/github/old-app/workflows/deploy.yml"
project ready "$server $preview SERVER_HOST"
touch "$fixture/github/ready/workflows/deploy.yml" "$fixture/github/ready/variables/DEPLOY_DIRECTORY"
project unreadable "$server $preview SERVER_HOST"
touch "$fixture/github/unreadable/unreadable"
project previews-only 'PREVIEW_HOST'
project unrelated 'NPM_TOKEN'
value() { cat "$fixture/github/$1/secrets/$2"; }
has() { if [[ -e $fixture/github/$1/$2 ]]; then echo yes; else echo no; fi; }

expect 'nothing is set without a yes' 'Nothing was changed on GitHub.' \
  "$(printf '\n\n/keys/github\nclient\nno\n' | scripts/secrets.sh deployer@server 2>&1 | tail -n 1)"
expect 'so the secret is still missing' no "$(has old-app secrets/DEPLOY_HOST)"

output=$(printf '\n\n/keys/github\nclient\nyes\n' | scripts/secrets.sh deployer@server 2>&1)
expect 'the address is the one on Tailscale' 100.64.0.1 "$(value old-app DEPLOY_HOST)"
expect 'the host line names the port' '[100.64.0.1]:2222 ssh-ed25519 SERVERKEY' "$(value old-app DEPLOY_KNOWN_HOSTS)"
expect 'the folder is the one of the running app' /srv/old-app "$(value old-app DEPLOY_DIRECTORY)"
expect 'a new key is a private key' 1 "$(grep -c 'BEGIN OPENSSH PRIVATE KEY' "$fixture/github/old-app/secrets/DEPLOY_SSH_KEY")"
expect 'the preview host line names the Tailscale address' '[100.64.0.1]:2200 ssh-ed25519 DOKKUKEY' "$(value old-app PREVIEW_KNOWN_HOSTS)"
expect 'a group is set as a whole' 100.64.0.1 "$(value previews-only PREVIEW_HOST)"
expect 'a project without deploys gets no deploy secret' no "$(has previews-only secrets/DEPLOY_HOST)"
expect 'a complete project keeps its values' old "$(value ready DEPLOY_HOST)"
expect 'an unrelated repository is left alone' NPM_TOKEN "$(ls "$fixture/github/unrelated/secrets")"
expect 'an outdated name that is still used stays' yes "$(has old-app secrets/HETZNER_HOST)"
expect 'an outdated name that nothing uses goes' no "$(has old-app secrets/HETZNER_TARGET_DIR)"
expect 'so does the variable' no "$(has ready variables/DEPLOY_DIRECTORY)"
expect 'a name stays when the workflows cannot be read' yes "$(has unreadable secrets/SERVER_HOST)"
expect 'no other secret is removed' yes "$(has old-app secrets/NPM_TOKEN)"
expect 'no value is printed' '' "$(grep -E 'PRIVATE KEY|SERVERKEY|DOKKUKEY|client$' <<< "$output" || true)"

echo 'host: ${{ secrets.DEPLOY_HOST }}' > "$fixture/github/old-app/workflows/deploy.yml"
rm "$fixture/github/unreadable/unreadable"
scripts/secrets.sh deployer@server < /dev/null > /dev/null 2>&1
expect 'the second run asks nothing and removes the rest' no "$(has old-app secrets/HETZNER_HOST)"
expect 'the report says so, and is copied' 'old-app: all set' "$(head -n 1 "$fixture/clipboard")"

project gateway ''
printf '\n\nclient\nyes\n' | scripts/secrets.sh deployer@server gateway > /dev/null 2>&1
expect 'this repository gets the folder of the preview server' /srv/gateway/server/dokku "$(value gateway DEPLOY_DIRECTORY)"
expect 'with its address' 100.64.0.1 "$(value gateway DEPLOY_HOST)"
expect 'and the way into the private network' client "$(value gateway TAILSCALE_CLIENT_ID)"
expect 'and no secret for previews' no "$(has gateway secrets/PREVIEW_HOST)"

project public "$server"
project also-public "$server $preview"
private() { printf '%b' "$1" | scripts/secrets.sh private deployer@server "${@:2}" 2>&1; }
echo OTHERKEY > "$fixture/answers"
expect 'a server that answers with another key is refused' 1 "$(private '\n' public | grep -c 'Nothing was changed on GitHub')"
echo SERVERKEY > "$fixture/answers"
echo '{"TCP":{"2222":{"TCPForward":"127.0.0.1:80"}}}' > "$fixture/serve"
expect 'a port that offers something else is kept' 1 "$(private '\n' public | grep -c 'already offers something else')"
echo '{}' > "$fixture/serve"
private '\nclient\nyes\n' public also-public previews-only > /dev/null
expect 'deploys move to the private address' '100.64.0.1 2222' "$(value public DEPLOY_HOST) $(value also-public DEPLOY_PORT)"
expect 'with the host line that fits' '[100.64.0.1]:2222 ssh-ed25519 SERVERKEY' "$(value public DEPLOY_KNOWN_HOSTS)"
expect 'the key and the folder stay' 'old old' "$(value public DEPLOY_SSH_KEY) $(value public DEPLOY_DIRECTORY)"
expect 'a missing client is added and another is kept' 'client old' "$(value public TAILSCALE_CLIENT_ID) $(value also-public TAILSCALE_CLIENT_ID)"
expect 'a project that does not deploy is left alone' no "$(has previews-only secrets/DEPLOY_HOST)"

workflow=$fixture/lint
mkdir "$workflow"
lint() { if scripts/secrets.sh lint "$workflow" > "$fixture/lint.log"; then echo passed; else echo failed; fi; }
echo '    host: ${{ secrets.HETZNER_HOST }}' > "$workflow/a.yml"
expect 'an outdated name fails the check' failed "$(lint)"
expect 'and the message gives the new one' 1 "$(grep -c 'Use secrets.DEPLOY_HOST' "$fixture/lint.log")"
echo '    folder: ${{ vars.DEPLOY_DIRECTORY }}' > "$workflow/a.yml"
expect 'the folder as a variable fails the check' failed "$(lint)"
printf '    uses: cnotv/gateway/.github/workflows/deploy.yml@main\n    secrets:\n      ssh-key: ${{ secrets.MY_KEY }}\n' > "$workflow/a.yml"
expect 'another name for a shared secret fails the check' failed "$(lint)"
printf '    username: ${{ secrets.DOCKER_USER }}\n' > "$workflow/a.yml"
expect 'a workflow of its own may name other things' passed "$(lint)"
cp examples/*.yml "$workflow"
rm "$workflow/a.yml"
expect 'the examples pass the check' passed "$(lint)"
