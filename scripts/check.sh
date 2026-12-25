#!/usr/bin/env bash
# The repository's checks: formatting, every package's tests, the programs that must not compile
# (tests/errors/<name>.velt, whose errors must hold every line of <name>.err), and the programs that
# must end by themselves (tests/ends/<name>.velt, which print "closed" as the last thing they do and
# then have 30 seconds to end: `velt test` can't tell, since it ends its process itself).
#
#   scripts/check.sh [--release] [package ...]     (default: every package)
#   scripts/check.sh --format                      (only the formatting)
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
format_only=
for arg in "$@"; do
    case "$arg" in
        --release) release=(--release) ;;
        --format) format_only=1 ;;
        *) packages+=("$arg") ;;
    esac
done
if [ -n "$format_only" ]; then
    exec "$velt" fmt --check packages bench
fi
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

# Runs a program for at most 30 seconds, its output to the file $2: its exit status, or 124 if it had
# to be killed. (macOS has no `timeout`.)
run_limited() {
    "$1" >"$2" 2>&1 &
    local pid=$! deadline=$((SECONDS + 30))
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$SECONDS" -ge "$deadline" ]; then
            kill -9 "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            return 124
        fi
        sleep 0.1
    done
    wait "$pid"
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
    for program in tests/ends/*.velt; do
        [ -f "$program" ] || continue
        # Built first, so that the limit is on the program alone.
        mkdir -p target/ends
        exe="target/ends/$(basename "$program" .velt).exe"
        if ! "$velt" build ${release[@]+"${release[@]}"} -o "$exe" "$program"; then
            echo "FAILED $program: it does not compile" >&2
            failed=1
            continue
        fi
        status=0
        run_limited "$exe" "$exe.out" || status=$?
        if [ "$status" = 124 ]; then
            echo "FAILED $program: still running after 30 seconds; its output:" >&2
        elif [ "$status" != 0 ]; then
            echo "FAILED $program: exit status $status; its output:" >&2
        elif ! tr -d '\r' <"$exe.out" | grep -qx closed; then
            echo "FAILED $program: it ended without printing \"closed\"; its output:" >&2
        else
            echo "ok $program"
            continue
        fi
        cat "$exe.out" >&2
        failed=1
    done
    cd "$root"
done
[ "$failed" = 0 ] && echo "all checks passed"
exit "$failed"
