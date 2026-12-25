#!/usr/bin/env bash
# What CI has to test for the files that changed between two commits: prints the packages, one per
# line, and `format` when a Velt file outside of them changed (then only the formatting is checked).
# Nothing for texts. A package depends on no other, so a change to one is tested by its own tests.
#
#   scripts/changed-packages.sh <before> <after>
#
# Everything is tested when what the checks themselves use changed (the compiler's commit is in
# ci.yml), when a file is none this script knows, and when <before> is no commit here (a new branch).
set -euo pipefail
[ $# = 2 ] || { echo "usage: $0 <before> <after>" >&2; exit 2; }
cd "$(dirname "$0")/.."

every() {
    echo "everything: $1" >&2
    for p in packages/*/; do
        basename "$p"
    done
    exit 0
}

git cat-file -e "$1^{commit}" 2>/dev/null || every "no commit $1"
# A renamed file counts at both places.
files=$(git diff --name-only --no-renames "$1" "$2")
found=
while IFS= read -r file; do
    case "$file" in
        "" | *.md | LICENSE* | .gitignore) ;;
        packages/*/*)
            p=${file#packages/}
            p=${p%%/*}
            # Not one that was removed.
            [ ! -d "packages/$p" ] || found+="$p"$'\n'
            ;;
        bench/*) found+=$'format\n' ;;
        .github/workflows/ci.yml | scripts/check.sh | scripts/services.sh | scripts/changed-packages.sh)
            every "$file changed"
            ;;
        # Releasing: not used by the checks.
        .github/workflows/release-* | .github/actions/* | scripts/release-check.sh | scripts/registry-token.sh) ;;
        *) every "$file changed" ;;
    esac
done <<<"$files"
printf %s "$found" | sort -u
