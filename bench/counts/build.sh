#!/usr/bin/env bash
# Builds the counting programs into target/bench-counts. VELT: a release velt (default: velt on PATH).
set -euo pipefail
cd "$(dirname "$0")/../.."; out=target/bench-counts; mkdir -p "$out"
velt="${VELT:-velt}"; export VELT_LINKER="$PWD/bench/counts/cc-nostrip"
for b in sqlite redis postgres; do "$velt" build --release --backend llvm "bench/counts/velt/$b.velt" -o "$out/$b"; done
"$velt" build --release bench/sqlite/rows.velt -o "$out/rows"
cargo build -q --release --locked --manifest-path bench/counts/rust/Cargo.toml --target-dir "$out/rust"
cargo build -q --release --locked --manifest-path bench/sqlite/rust/Cargo.toml --target-dir "$out/rows-rust"
