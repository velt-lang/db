set -uo pipefail
python3 t967/fake.py & server=$!
trap 'kill $server' EXIT
sleep 2
R=http://127.0.0.1:8124
export ACTIONS_ID_TOKEN_REQUEST_URL="$R/id?v=1" ACTIONS_ID_TOKEN_REQUEST_TOKEN=req
bad=0
says() { # <what> <want> <got>
    if [[ $3 == *"$2"* ]]; then echo "ok $1"; else echo "BAD $1: $3"; bad=1; fi
}
out=$(bash scripts/registry-token.sh good "$R/" 2>/dev/null); s=$?
says "a token" "0 the-token" "$s $out"
out=$(bash scripts/registry-token.sh other "$R" 2>&1 >/dev/null); s=$?
says "refused, status" "1" "$s"
says "refused, reason" "(HTTP 403): no trusted publisher" "$out"
out=$(bash scripts/registry-token.sh broken "$R" 2>&1 >/dev/null); s=$?
says "bad gateway" "(HTTP 502): no reason given" "$out"
out=$(ACTIONS_ID_TOKEN_REQUEST_TOKEN=wrong bash scripts/registry-token.sh good "$R" 2>&1 >/dev/null); s=$?
says "no identity" "GitHub gave the job no OpenID Connect token" "$out"
out=$(env -u ACTIONS_ID_TOKEN_REQUEST_URL bash scripts/registry-token.sh good "$R" 2>&1); s=$?
says "no permission" "has no \`id-token: write\`" "$out"
out=$(bash scripts/registry-token.sh good http://127.0.0.1:1 2>&1 >/dev/null); s=$?
says "no registry" "GitHub gave the job no" "$out"
[ $bad = 0 ] && echo "== token all right"
exit $bad
