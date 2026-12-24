#!/usr/bin/env bash
# Whether <commit> may be released as <tag>: it is on main, CI passed there, and neither the tag nor a
# release of that name (a draft too) exists. Says why not, and fails; also when GitHub can't be asked.
#
#   scripts/release-check.sh <tag> <commit>
#
# Needs gh, with a token that reads the repository's contents and Actions. A token that can't write sees
# no drafts, so the job that creates the release asks again.
set -euo pipefail
[ $# = 2 ] || { echo "usage: $0 <tag> <commit>" >&2; exit 2; }
tag=$1 commit=$2
repo=${GITHUB_REPOSITORY:-velt-lang/db}

refuse() {
    echo "refused: $1" >&2
    exit 1
}

# identical: main's newest commit; behind: an older one of main's.
status=$(gh api "repos/$repo/compare/main...$commit" --jq .status)
case "$status" in
    identical | behind) ;;
    *) refuse "$commit is not on main ($status)" ;;
esac

passed=$(gh api "repos/$repo/actions/workflows/ci.yml/runs?head_sha=$commit&branch=main&event=push&status=success" \
    --jq .total_count)
[ "$passed" -gt 0 ] || refuse "CI has not passed on $commit on main"

# Lists rather than one name: a missing name and a failed request must not look the same.
tags=$(gh api "repos/$repo/git/matching-refs/tags/$tag" --jq '.[].ref')
if grep -qxF "refs/tags/$tag" <<<"$tags"; then
    refuse "the tag $tag exists: bump the version in package.velt"
fi
releases=$(gh api --paginate "repos/$repo/releases?per_page=100" --jq '.[] | "\(.draft) \(.tag_name)"')
if grep -qxF "true $tag" <<<"$releases"; then
    refuse "a draft of the release $tag is left from a run that broke off. It was never public: delete the draft and run again"
fi
if grep -qxF "false $tag" <<<"$releases"; then
    refuse "a release $tag exists: bump the version in package.velt"
fi
echo "ok: $commit can be released as $tag"
