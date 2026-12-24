#!/usr/bin/env bash
# Instructions per query of bench/sqlite (feed, post): Velt against Rust. Needs build.sh first.
set -euo pipefail
cd "$(dirname "$0")/../.."; out=target/bench-counts
ir() { valgrind --tool=callgrind --callgrind-out-file="$out/rows.$2.$3.cg" "$1" "$2" "$3" 2>&1 >/dev/null | sed -n 's/.*Collected : //p'; }
for q in feed post; do
  per=500; [ $q = post ] && per=5000
  for p in rows rows-rust/release/sqlite_rows_bench; do
    echo "$q $(basename $p): $((($(ir $out/$p $q 600) - $(ir $out/$p $q 100)) / per))"
  done
done
