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

The packages need a build of Velt newer than 0.6.0, at commit `42aada81d` or later, until 0.7.0 is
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

## Releasing

Two workflows, started by hand on `main`, each a dry run unless `publish` is chosen. They refuse a commit
whose CI has not passed, and a version whose tag or release exists.

- [release package](.github/workflows/release-package.yml), for `velt/db/postgres` and `velt/db/redis`:
  tests the package, publishes it into a directory and uses it from there. With `publish` it then runs
  `velt publish` and makes the tag `<package>-v<version>` with a release.
- [release sqlite](.github/workflows/release-sqlite.yml): `velt/db/sqlite` is published with SQLite built
  for its six targets, the files of the release `sqlite-v<version>`, where `native.prebuilt` in its
  `package.velt` points. It builds and lists the files. With `publish` it makes the tag and the release
  and then runs `velt publish`.

Before the first run with `publish`, make the environment `release` (Settings, Environments): GitHub
would otherwise make it by itself, without any protection.

1. Deployment branches and tags: only the branch `main`. Otherwise a workflow changed on another branch
   could publish.
2. Required reviewers: at least one person, who approves each job that publishes.

And at <https://veltpm.com>, an owner of the packages or of their root adds this repository's workflows
with the environment `release` as trusted publishers: `release-sqlite.yml` for `velt/db/sqlite`,
`release-package.yml` for the other two. The registry then gives each run a token that publishes that
package for 15 minutes; no secret is kept here.

A published version is never replaced, and every version of sqlite keeps its release: installs download
from it. A change is a new `version` in `package.velt`.

## License

[MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option. SQLite's sources, in
`packages/sqlite/native`, are in the public domain.
