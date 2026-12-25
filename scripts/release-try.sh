#!/usr/bin/env bash
# Publishes packages/<package> into a registry that is a directory of its own, and builds and runs a
# program that takes the package from there. Lists the files the package holds. Nothing leaves the
# machine, and no server is needed: the program connects to a port where nothing listens.
#
#   scripts/release-try.sh postgres|redis
#
# Needs VELT, a velt with the package commands.
set -euo pipefail
case "${1:-}" in
    postgres) url=postgres://nobody@127.0.0.1:1/none ;;
    redis) url=redis://127.0.0.1:1 ;;
    *) echo "usage: $0 postgres|redis" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/../packages/$1"
velt="${VELT:-velt}"
manifest=$("$velt" manifest --json)
name=$(jq -er .name <<<"$manifest")
version=$(jq -er .version <<<"$manifest")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export VELT_HOME="$work/home" VELT_REGISTRY="$work/registry" VELT_DENY_DEFAULT_REGISTRY=1
"$velt" publish

mkdir -p "$work/app/src"
cd "$work/app"
printf 'export const pkg: Package = { name: "try", version: "0.1.0", dependencies: { "%s": "=%s" } };\n' \
    "$name" "$version" > package.velt
cat > src/main.velt <<PROGRAM
import { connect } from "$name";
try {
  await connect("$url");
  console.log("connected?");
} catch (e) {
  console.log(\`answer \${e.code}\`);
}
PROGRAM
"$velt" run | tee "$work/run.txt"
grep -qx "answer ECONNREFUSED" "$work/run.txt"
"$velt" build --release -o "$work/app.exe"
"$work/app.exe" | tee "$work/release.txt"
grep -qx "answer ECONNREFUSED" "$work/release.txt"

# As they were unpacked for the program. velt 5628510e38 takes only package.velt and src/ along, so the
# licence texts are missed there: make that an error once the pinned velt distributes them.
echo "the files of $name $version:"
root=
while IFS= read -r file; do
    if grep -qF "\"$name\"" "$file"; then root=$(dirname "$file"); fi
done < <(find "$work/home" -name package.velt)
[ -n "$root" ] || { echo "error: no copy of $name in VELT_HOME" >&2; exit 1; }
(cd "$root" && find . -type f | sort)
for file in LICENSE-MIT LICENSE-APACHE; do
    [ -f "$root/$file" ] || echo "warning: the published package has no $file"
done
echo "ok: $name $version"
