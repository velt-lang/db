# bench/db results

Method, workloads and deviations: [README.md](README.md). These are the numbers of the `sqlite`, `redis`
and `postgres` packages in this repository at commit `53bf44b`, measured on 2026-12-24 with

```sh
bench/db/run.sh --runs 5      # full sizes, the best of 5 interleaved rounds
bench/sqlite/compare.sh
```

- **Machine**: Apple M4 (4 performance and 6 efficiency cores), 32 GB, macOS 27.0.1, on mains power.
- **Velt**: 0.6.0 at commit `15aca88c9` (a packaged release build), `velt build --release` on LLVM and
  Cranelift.
- **Rust** 1.99.0 (release, LTO), **Node** 24.11.1.
- **Servers**, on the same machine over TCP on 127.0.0.1: PostgreSQL 17.11 (Homebrew), Redis 8.8.1.
- **Libraries**: SQLite 3.53.2 on Velt's and Rust's side; rusqlite 0.40.2, redis 1.7.1, tokio 1.53.1,
  tokio-postgres 0.7.18, deadpool-postgres 0.14.2; better-sqlite3 12.11.1, ioredis 5.11.1, pg 8.23.1.

## Summary

Velt is the LLVM build, Rust the multi-thread runtime, unless it says otherwise. Above 1 is faster than
Rust.

| backend | Velt LLVM | Velt Cranelift | Node |
|---|---|---|---|
| SQLite | 0.99–1.23 | 0.95–1.09 | 0.53–0.92 |
| Redis | 1.12–1.21 | 1.09–1.15 | 0.64–1.05 |
| Postgres | 1.07–1.43 | 1.03–1.36 | 0.68–1.00 |

**Where Velt is slower than Rust, or no faster:**

- SQLite, LLVM: `insert_autocommit` 0.99 and `point_select` 1.00, no difference that this run can show.
- SQLite, Cranelift: `insert_tx` 0.95, `point_select` 0.95, `insert_autocommit` 0.98.
- Many tasks at once, against Rust's *current-thread* runtime, which is faster there than its
  multi-thread one: Velt LLVM has 0.96 of its speed on `redis.concurrent_get`, 0.92 on
  `postgres.pool_select_8` and 0.93 on `postgres.pool_select_64`.
- Memory with SQLite: 6.1 MB at the peak, Rust 5.8 MB. (With Redis and Postgres Velt needs less than
  Rust's multi-thread programs.)

**Where it is faster:** reading 100 rows (`sqlite.range_select` 1.23, `postgres.range_select` 1.41),
one Postgres query after another (`insert_tx` 1.41, `point_select` 1.43), and every Redis workload
(1.12 to 1.21).

Velt is faster than Node on every workload, by the least on Redis one command at a time (1.12 against
1.04 and 1.05 of Rust), where nearly all of the time is the round trip.

The Rust programs use the system's allocator, as a plain Rust program does; Velt's runtime has mimalloc.

## Full table

| workload | implementation | ops/s | × Rust |
|---|---|---:|---:|
| sqlite.insert_tx | Rust | 3,161,257 | 1.00 |
| sqlite.insert_tx | Velt LLVM | 3,555,507 | 1.12 |
| sqlite.insert_tx | Velt Cranelift | 3,003,888 | 0.95 |
| sqlite.insert_tx | Node | 1,678,502 | 0.53 |
| sqlite.point_select | Rust | 677,962 | 1.00 |
| sqlite.point_select | Velt LLVM | 675,394 | 1.00 |
| sqlite.point_select | Velt Cranelift | 646,734 | 0.95 |
| sqlite.point_select | Node | 581,819 | 0.86 |
| sqlite.range_select | Rust | 115,284 | 1.00 |
| sqlite.range_select | Velt LLVM | 142,240 | 1.23 |
| sqlite.range_select | Velt Cranelift | 125,347 | 1.09 |
| sqlite.range_select | Node | 65,240 | 0.57 |
| sqlite.insert_autocommit | Rust | 148,763 | 1.00 |
| sqlite.insert_autocommit | Velt LLVM | 147,872 | 0.99 |
| sqlite.insert_autocommit | Velt Cranelift | 146,444 | 0.98 |
| sqlite.insert_autocommit | Node | 136,360 | 0.92 |
| redis.set_seq | Rust | 11,755 | 1.00 |
| redis.set_seq | Rust current-thread | 11,678 | 0.99 |
| redis.set_seq | Velt LLVM | 13,158 | 1.12 |
| redis.set_seq | Velt Cranelift | 13,355 | 1.14 |
| redis.set_seq | Node | 12,177 | 1.04 |
| redis.get_seq | Rust | 11,811 | 1.00 |
| redis.get_seq | Rust current-thread | 11,923 | 1.01 |
| redis.get_seq | Velt LLVM | 13,285 | 1.12 |
| redis.get_seq | Velt Cranelift | 13,555 | 1.15 |
| redis.get_seq | Node | 12,372 | 1.05 |
| redis.pipeline_set | Rust | 715,619 | 1.00 |
| redis.pipeline_set | Rust current-thread | 699,029 | 0.98 |
| redis.pipeline_set | Velt LLVM | 835,130 | 1.17 |
| redis.pipeline_set | Velt Cranelift | 797,334 | 1.11 |
| redis.pipeline_set | Node | 470,628 | 0.66 |
| redis.pipeline_get | Rust | 767,790 | 1.00 |
| redis.pipeline_get | Rust current-thread | 745,212 | 0.97 |
| redis.pipeline_get | Velt LLVM | 904,827 | 1.18 |
| redis.pipeline_get | Velt Cranelift | 867,676 | 1.13 |
| redis.pipeline_get | Node | 493,708 | 0.64 |
| redis.concurrent_get | Rust | 366,426 | 1.00 |
| redis.concurrent_get | Rust current-thread | 459,660 | 1.25 |
| redis.concurrent_get | Velt LLVM | 442,511 | 1.21 |
| redis.concurrent_get | Velt Cranelift | 397,935 | 1.09 |
| redis.concurrent_get | Node | 372,079 | 1.02 |
| postgres.insert_tx | Rust | 33,565 | 1.00 |
| postgres.insert_tx | Rust current-thread | 30,522 | 0.91 |
| postgres.insert_tx | Velt LLVM | 47,273 | 1.41 |
| postgres.insert_tx | Velt Cranelift | 44,670 | 1.33 |
| postgres.insert_tx | Node | 33,434 | 1.00 |
| postgres.point_select | Rust | 32,690 | 1.00 |
| postgres.point_select | Rust current-thread | 30,298 | 0.93 |
| postgres.point_select | Velt LLVM | 46,591 | 1.43 |
| postgres.point_select | Velt Cranelift | 44,365 | 1.36 |
| postgres.point_select | Node | 31,742 | 0.97 |
| postgres.range_select | Rust | 18,192 | 1.00 |
| postgres.range_select | Rust current-thread | 18,856 | 1.04 |
| postgres.range_select | Velt LLVM | 25,668 | 1.41 |
| postgres.range_select | Velt Cranelift | 24,126 | 1.33 |
| postgres.range_select | Node | 13,815 | 0.76 |
| postgres.pool_select_8 | Rust | 148,355 | 1.00 |
| postgres.pool_select_8 | Rust current-thread | 172,996 | 1.17 |
| postgres.pool_select_8 | Velt LLVM | 158,749 | 1.07 |
| postgres.pool_select_8 | Velt Cranelift | 153,205 | 1.03 |
| postgres.pool_select_8 | Node | 100,852 | 0.68 |
| postgres.pool_select_64 | Rust | 146,866 | 1.00 |
| postgres.pool_select_64 | Rust current-thread | 173,298 | 1.18 |
| postgres.pool_select_64 | Velt LLVM | 160,856 | 1.10 |
| postgres.pool_select_64 | Velt Cranelift | 153,186 | 1.04 |
| postgres.pool_select_64 | Node | 100,228 | 0.68 |

Best of 5 rounds, full sizes. × Rust = ops/s ÷ Rust's ops/s (below 1 is slower).

| program | implementation | peak RSS MB (whole run) |
|---|---|---:|
| sqlite | Rust | 5.8 |
| sqlite | Velt LLVM | 6.1 |
| sqlite | Velt Cranelift | 6.1 |
| sqlite | Node | 108.1 |
| redis | Rust | 4.7 |
| redis | Rust current-thread | 3.5 |
| redis | Velt LLVM | 3.9 |
| redis | Velt Cranelift | 4.0 |
| redis | Node | 210.0 |
| postgres | Rust | 7.5 |
| postgres | Rust current-thread | 6.9 |
| postgres | Velt LLVM | 4.6 |
| postgres | Velt Cranelift | 4.7 |
| postgres | Node | 186.6 |

## SQLite rows as JSON

`bench/sqlite/compare.sh`: rows read and written as JSON, against rusqlite with serde_json and mimalloc.
The bytes written are the same.

| query | Velt | Rust | Velt's speed ÷ Rust's |
|---|---:|---:|---:|
| `feed` (20 posts) | 7,461 ns | 9,784 ns | 1.31 |
| `post` (1 post) | 800 ns | 796 ns | 0.99 |

## How far to trust them

- **Two runs.** All numbers above are from the last run. The one before it, which ended two minutes earlier, is its
  check: the largest difference between the two is 2.8% in × Rust and 2.5% in ops/s, both on
  `postgres.pool_select_64` with Cranelift. In `bench/sqlite` it is 1.0%. So a difference from Rust of
  2 or 3% says nothing.
- **Other load.** Each run began after two minutes in which no other program used 20% of a core, and
  the load was sampled every 15 seconds, 32 times a run. In the published run two single samples were
  higher: another program at 28% of a core, and a macOS service at 81%, during an untimed check. In
  the run before it there were four, of 21% to 43%. None lasted for two samples.
- **A run thrown away.** An earlier run was complete, but macOS's photo analysis took more than two
  cores for about half a minute of it, so its numbers are not used.
- **One machine.** Client and server share it, so the round trips are loopback ones, and the server's
  work competes with the client's.
- All op counts and checksums matched Rust's.
