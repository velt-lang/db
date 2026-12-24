# Velt's database packages

Database clients for [Velt](https://github.com/velt-lang/velt), written in Velt.

| Package | What it is | Native code |
|---|---|---|
| [`postgres`](packages/postgres/README.md) | A PostgreSQL client: connections, a pool, transactions, `COPY`, batches | none |
| [`sqlite`](packages/sqlite/README.md) | The real SQLite engine, embedded, and a SQLite engine written in Velt | SQLite's C sources |
| [`redis`](packages/redis/README.md) | A Redis client: commands, pipelines, transactions, pub/sub | none |

Each package stands on its own: a program depends on the ones it uses, and each has its own
version. Each reads its database's own types into yours, with its own rules, since databases differ
most there; there is no common layer between them.

## Using a package

There is no public registry yet, so a dependency names this repository:

```ts ignore
// package.velt
dependencies: {
  postgres: { git: "https://github.com/velt-lang/db", branch: "main", path: "packages/postgres" },
},
```

The packages need a build of Velt newer than 0.6.0, at commit `15aca88c9` or later, until 0.7.0 is
released.

## Working on them

```sh
scripts/services.sh start        # PostgreSQL, Redis and Redis over TLS, in target/services
scripts/check.sh                 # formatting and every package's tests
scripts/check.sh sqlite          # one package
scripts/services.sh stop
```

`VELT` names the compiler when it isn't the `velt` on `PATH`. With a Velt built by cargo without
`--release`, `VELT_DB_LEAKS=1` also fails a test file that leaves memory unfreed.

`bench/db` compares the clients with Node's and Rust's, and `bench/sqlite` SQLite's rows with
Rust's.

## License

[MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option. SQLite's sources, in
`packages/sqlite/native`, are in the public domain.
