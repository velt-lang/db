# Velt's database packages

Database clients for [Velt](https://github.com/velt-lang/velt), written in Velt.

| Package | What it is | Native code |
|---|---|---|
| [`velt/db/postgres`](packages/postgres/README.md) | A PostgreSQL client: connections, a pool, transactions, `COPY`, batches | none |
| [`velt/db/sqlite`](packages/sqlite/README.md) | A SQLite client: SQLite itself, embedded in the program | SQLite's C sources |
| [`velt/db/redis`](packages/redis/README.md) | A Redis client: commands, pipelines, transactions, pub/sub | none |

Each package stands on its own: a program depends on the ones it uses, and each has its own
version. Each reads its database's own types into yours, with its own rules, since databases differ
most there; there is no common layer between them.

## Using a package

There is no public registry yet, so a dependency names this repository:

```ts ignore
// package.velt
dependencies: {
  "velt/db/postgres": { git: "https://github.com/velt-lang/db", branch: "main", path: "packages/postgres" },
},
```

The packages need a build of Velt newer than 0.6.0, at commit `5628510e3` or later, until 0.7.0 is
released.

## Working on them

```sh
scripts/services.sh start        # PostgreSQL, Redis and Redis over TLS, in target/services
scripts/check.sh                 # formatting and every package's tests and programs
scripts/check.sh sqlite          # one package
scripts/services.sh stop
```

`VELT` names the compiler when it isn't the `velt` on `PATH`. With a Velt built by cargo without
`--release`, `VELT_DB_LEAKS=1` also fails a test file that leaves memory unfreed.

`bench/db` compares the clients with Node's and Rust's, and `bench/sqlite` SQLite's rows with
Rust's.

## Releasing sqlite

<<<<<<< HEAD
`sqlite` is published with SQLite built for its six targets: the files of the release `sqlite-v<version>`,
=======
`velt/db/sqlite` is published with SQLite built for its six targets: the files of the release `sqlite-v<version>`,
>>>>>>> origin/claude/velt-db-names
where `native.prebuilt` in its `package.velt` points. The workflow
[release sqlite](.github/workflows/release-sqlite.yml) makes them, started by hand on `main`. As it is
it only builds and lists the files. With `publish` it creates the tag and the release and then runs
`velt publish`, unless the commit's CI has not passed or the tag or a release exists.

Before the first run with `publish`, make the environment `release` (Settings, Environments): GitHub
would otherwise make it by itself, without any protection.

1. Deployment branches and tags: only the branch `main`. Otherwise a workflow changed on another branch
   could publish.
2. Required reviewers: at least one person, who approves each job that publishes.

And at <https://veltpm.com>, an owner of the package or of its root adds this repository's workflow
`release-sqlite.yml` with the environment `release` as a trusted publisher of it. The registry then
gives each run a token that publishes this package for 15 minutes; no secret is kept here.

A released file is never replaced, and every published version keeps its release: installs download from
it. A change is a new `version` in `package.velt`.

## License

[MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option. SQLite's sources, in
`packages/sqlite/native`, are in the public domain.
