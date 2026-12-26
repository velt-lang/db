set -euo pipefail
top=$PWD; w="$RUNNER_TEMP/try"; mkdir -p "$w"; [ "$RUNNER_OS" = Windows ] && w=$(cygpath -m "$w")
py=python3; command -v python3 >/dev/null || py=python
(cd "$top/served" && $py -m http.server 8123 --bind 127.0.0.1 >"$w/http.log" 2>&1 &) ; sleep 3
export VELT_HOME="$w/home" VELT_REGISTRY="$w/registry"
cp -R packages/sqlite "$w/sqlite"; cd "$w/sqlite"
mv tests/errors "$w/errors-aside"
echo "== publish as it is, https and no release yet: must be refused"
if "$VELT" publish > "$w/refused.txt" 2>&1; then echo "BAD: published"; exit 1; fi
cat "$w/refused.txt"; grep -q "HTTP 404" "$w/refused.txt"
mv "$w/errors-aside" tests/errors
sed -i.bak 's#https://github.com/velt-lang/db/releases/download/#http://127.0.0.1:8123/#' package.velt; rm -f package.velt.bak
echo "== publish with tests/errors in place"
"$VELT" publish || { echo "== again with tests/errors aside"; mv tests/errors "$w/errors-aside"; "$VELT" publish; }
find "$w/registry" -name native-libraries.json -exec cat {} +
mkdir -p "$w/app/src"; cd "$w/app"
cat > package.velt <<'V'
export const pkg: Package = { name: "app", version: "0.1.0", allowNative: ["velt/db/sqlite"], dependencies: { "velt/db/sqlite": "0.2" } };
V
cat > src/main.velt <<'V'
import { open } from "velt/db/sqlite";
class Row { id: i64; name: string; constructor(id: i64, name: string) { this.id = id; this.name = name; } }
function main() {
  const db = open(":memory:");
  db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT NOT NULL)");
  db.prepare("INSERT INTO t (name) VALUES (?)").runWith(["Ann"]);
  const rows: Row[] = db.prepare("SELECT id, sqlite_version() AS name FROM t").all();
  console.log(`rows ${rows.length} sqlite ${rows[0].name}`);
  db.close();
}
V
export VELT_NATIVE_FROM_SOURCE=0
echo "== run"; "$VELT" run
for f in LICENSE-MIT LICENSE-APACHE; do [ -n "$(find "$w/home" -name "$f" -print -quit)" ] || { echo "BAD: no $f"; exit 1; }; done; echo "== licences there"
echo "== release build"; "$VELT" build --release -o "$w/app.exe"; "$w/app.exe"
echo "== files asked for"; grep GET "$w/http.log" || true
echo "== a changed file, with an empty cache: must stop"
host=$(ls "$w/home/cache" 2>/dev/null || true); echo "$host"
for f in "$top"/served/sqlite-v0.2.0/*; do cp "$f" "$w/keep-$(basename "$f")"; printf x >> "$f"; done
rm -rf target; if VELT_HOME="$w/home2" "$VELT" run > "$w/changed.txt" 2>&1; then echo "BAD: used a changed file"; exit 1; fi
cat "$w/changed.txt"
for f in "$top"/served/sqlite-v0.2.0/*; do cp "$w/keep-$(basename "$f")" "$f"; done
echo "== all right"
