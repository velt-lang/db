#!/usr/bin/env bash
# The repository's checks: formatting, every package's tests, and the programs that must not
# compile (tests/errors/<name>.velt, whose errors must hold every line of <name>.err).
#
#   scripts/check.sh [--release] [package ...]     (default: every package)
#
# VELT names the compiler (default: velt on PATH). The tests of postgres and redis need servers:
# `scripts/services.sh start` runs them. Without them this script fails, unless
# VELT_DB_NO_SERVERS=1 says that skipping those tests is meant.
#
# VELT_DB_LEAKS=1 also runs the tests with the checking allocator: a use after free or a double free
# aborts, and a test file that leaves a block unfreed fails. Only a debug `velt` (built by cargo
# without --release) counts blocks, so a released one fails every file with it.
set -euo pipefail
export NO_COLOR=1
if [ "${VELT_DB_LEAKS:-}" = 1 ]; then
    export VELT_DEBUG_ALLOC=1 VELT_RC_STATS=1
fi

cd "$(dirname "$0")/.."
root="$PWD"
velt="${VELT:-velt}"
release=()
packages=()
for arg in "$@"; do
    case "$arg" in
        --release) release=(--release) ;;
        *) packages+=("$arg") ;;
    esac
done
if [ ${#packages[@]} = 0 ]; then
    for p in packages/*/; do
        packages+=("$(basename "$p")")
    done
fi
[ -f target/services/env.sh ] && . target/services/env.sh

needs() {
    if [ -z "${!1:-}" ] && [ "${VELT_DB_NO_SERVERS:-}" != 1 ]; then
        echo "error: $1 is not set: run scripts/services.sh start" >&2
        exit 1
    fi
}

failed=0
"$velt" fmt --check packages bench || failed=1
for p in "${packages[@]}"; do
    case "$p" in
        postgres) needs VELT_TEST_PG_URL ;;
        redis) needs VELT_TEST_REDIS_URL && needs VELT_TEST_REDISS_URL ;;
    esac
    echo "== $p"
    cd "$root/packages/$p"
    "$velt" test ${release[@]+"${release[@]}"} || failed=1
    for program in tests/errors/*.velt; do
        [ -f "${program%.velt}.err" ] || continue
        if out="$("$velt" check "$program" 2>&1)"; then
            echo "FAILED $program: it compiles" >&2
            failed=1
            continue
        fi
        while IFS= read -r line; do
            if [ -n "$line" ] && ! grep -qF -- "$line" <<<"$out"; then
                printf 'FAILED %s: its errors lack\n  %s\n%s\n' "$program" "$line" "$out" >&2
                failed=1
            fi
        done <"${program%.velt}.err"
    done
    cd "$root"
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
