#!/usr/bin/env bash
# Whether packages/<package>, as committed, fits the registry: a larger upload is refused, and for
# sqlite only after its GitHub release is public. Prints the size of the archive `velt publish` sends.
#
#   scripts/release-size.sh <package>
set -euo pipefail
[ $# = 1 ] || { echo "usage: $0 <package>" >&2; exit 2; }
cd "$(dirname "$0")/../packages/$1"
# MAX_ARCHIVE_BYTES of registry.veltpm.com (velt-lang/veltpm, registry/src/main.velt).
limit=$((10 * 1024 * 1024))
# native-libraries.json, which `velt publish` adds: six libraries' checksums are about 2 KB.
size=4096
# For each file its path, a newline, its length, a newline and its bytes.
while read -r _ _ _ bytes path; do
    case "$path" in
        package.velt | c-headers.json | LICENSE* | src/* | native/*)
            size=$((size + ${#path} + ${#bytes} + 2 + bytes))
            ;;
    esac
done < <(git ls-tree -r -l HEAD .)
echo "packages/$1: at most $size bytes, of the $limit the registry takes"
[ "$size" -le "$limit" ] || { echo "error: the registry would refuse it" >&2; exit 1; }
