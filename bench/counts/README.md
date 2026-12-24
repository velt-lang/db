# Instruction counts of bench/db and bench/sqlite

Scratch tools of T-949, kept as they were used. `velt/` and `rust/` are copies of `bench/db`'s
programs whose only change is that the number of rows and each workload's op count are arguments.
Linux, with valgrind, and the servers of `scripts/services.sh start`:

```sh
. target/services/env.sh
export BENCH_PG_URL=$VELT_TEST_PG_URL BENCH_REDIS_URL=$VELT_TEST_REDIS_URL
bench/counts/build.sh
python3 bench/counts/count.py target/bench-counts/out sqlite     # or redis, postgres; then workloads
bench/counts/rows.sh                                             # bench/sqlite's feed and post
```

`count.py` also writes `<backend>.json` with the instructions per operation of each function.
`cc-nostrip` links without `-s`, so that the functions have names.

## The counts of 2026-12-24

T-949 instruction counts, Velt vs Rust, user-space instructions per operation (callgrind).
db main 3c6d335; velt 15aca88c release, LLVM backend; Rust baselines: rustc 1.97.0, release + LTO; valgrind 3.22, x86_64.

| workload | Velt | Rust | Velt/Rust | Rust current-thread |
|---|---:|---:|---:|---:|
| sqlite.insert_tx | 4,979 | 5,033 | 0.99 | |
| sqlite.point_select | 6,344 | 5,896 | 1.08 | |
| sqlite.range_select (100 rows) | 154,698 | 180,544 | 0.86 | |
| sqlite.insert_autocommit | 11,968 | 12,516 | 0.96 | |
| bench/sqlite feed (20 rows + JSON) | 168,906 | 211,789 | 0.80 | |
| bench/sqlite post (1 row + JSON) | 13,302 | 14,093 | 0.94 | |
| postgres.insert_tx | 9,643 | 13,569 | 0.71 | 9,979 |
| postgres.point_select | 8,872 | 14,029 | 0.63 | 10,526 |
| postgres.range_select (100 rows) | 105,986 | 192,617 | 0.55 | 188,978 |
| postgres.pool_select_8 | 8,818 | 12,833 | 0.69 | 11,815 |
| postgres.pool_select_64 | 9,723 | 13,482 | 0.72 | 12,600 |
| redis.set_seq | 7,492 | 16,080 | 0.47 | 13,084 |
| redis.get_seq | 7,144 | 15,146 | 0.47 | 12,029 |
| redis.pipeline_set (per command) | 2,419 | 5,139 | 0.47 | 4,909 |
| redis.pipeline_get (per command) | 1,922 | 4,116 | 0.47 | 3,868 |
| redis.concurrent_get | 5,228 | 8,556 | 0.61 | 7,742 |

No workload is over 1.25x, so there is no list of functions to chase. The only one above Rust is sqlite.point_select,
448 more; most of Velt's own share there is Statement.getWith, 512.

What the numbers do not say:
- Kernel work is not counted. The round-trip workloads can still rank differently in time; that is for the Mac.
- Allocators differ: the bench/db Rust programs use glibc malloc, Velt mimalloc. malloc and free are a visible part of
  Rust's count, in postgres.range_select above all. bench/sqlite's Rust program uses mimalloc too.
- Part of Rust's sequential redis and postgres count is tokio's multi-thread scheduler; compare the last column.
- Repeat: 7 of the redis and postgres workloads were counted twice. Velt moved up to 6%, but redis.set_seq 19%
  (7,492, then 8,930: 0.55x). The second pass ran both backends side by side. sqlite was counted once.
- Cranelift and Node were not counted.
Method: scratch copies of the programs whose only change is that the op counts are arguments; count(N ops) - count(0),
over N (insert_tx: 2N rows - N rows). Velt linked without -s to keep the names. Op counts and checksums equal in all.
