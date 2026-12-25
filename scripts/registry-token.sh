#!/usr/bin/env bash
# Prints a token that may publish <package> to <registry> for 15 minutes: trades the OpenID Connect
# token GitHub gives this job for it, so no secret is kept here ("trusted publishing"). The registry
# answers only a workflow that an owner of the package has added there.
#
#   scripts/registry-token.sh <package> <registry>
#
# Only in a job of GitHub Actions with `permissions: id-token: write`.
set -euo pipefail
[ $# = 2 ] || { echo "usage: $0 <package> <registry>" >&2; exit 2; }
package=$1 registry=${2%/}

fail() {
    echo "error: $1" >&2
    exit 1
}

[ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] || fail "the job has no \`id-token: write\`"
audience=$(jq -rn --arg a "$registry" '$a | @uri')
identity=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$audience" | jq -er .value) ||
    fail "GitHub gave the job no OpenID Connect token"
echo "::add-mask::$identity" >&2

# The body, then the status on a line of its own. The token goes in through a pipe, not an argument.
answer=$(printf %s "$identity" | jq -Rs --arg p "$package" '{package: $p, token: .}' |
    curl -sS -w '\n%{http_code}' -H 'content-type: application/json' --data-binary @- \
        "$registry/api/v1/oidc/token") || fail "$registry didn't answer"
status=${answer##*$'\n'}
body=${answer%$'\n'*}
if [ "$status" != 200 ]; then
    message=$(jq -r '.error // empty' <<<"$body" 2>/dev/null || true)
    fail "$registry gives no token for $package (HTTP $status): ${message:-no reason given}"
fi
token=$(jq -er .token <<<"$body" 2>/dev/null) || fail "$registry's answer has no token"
echo "::add-mask::$token" >&2
printf '%s\n' "$token"
