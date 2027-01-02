# velt/db/sqlite

`import { open, Database, Statement, SqliteError } from "velt/db/sqlite"`. SQLite itself,
called through `declare c` from plain Velt, with an API close to better-sqlite3.

```ts ignore
// package.velt
dependencies: {
  // From this repository (there is no public registry yet):
  "velt/db/sqlite": {
    git: "https://github.com/velt-lang/db",
    branch: "main",
    path: "packages/sqlite",
  },
  // Or a checkout: "velt/db/sqlite": { path: "../db/packages/sqlite" },
},
```

The package binds SQLite through `declare c` (`src/sqlite3.velt`): list it in
`allowNative`. SQLite 3.53.2's amalgamation is in `native/` (`sqlite3.c` and `sqlite3.h` as
released; the version and checksums are in `package.velt`), built with the package by the pinned
zig, with the compile options of rusqlite's bundled build: FTS3/FTS5, R-Tree, STAT4, DBSTAT,
column metadata, foreign keys on by default. No system library is needed, and every platform gets
the same SQLite. `c-headers.json` records the check of `src/sqlite3.velt` against `sqlite3.h` on
every target (`velt native headers`, run with `tests/errors/` moved aside). SQLite's
authors put the amalgamation in the public domain (the notice at the top of `sqlite3.c` and
`sqlite3.h`), so using or shipping it carries no licence terms.

From a registry, the package comes with SQLite built: velt downloads the library for the program's
target from this repository's release `sqlite-v<version>`, checks it against the checksum the package
was published with and keeps it for every project. No C is compiled, except for a target without a
library there. (The package is not in the public registry yet.)

A git dependency builds the package's C sources only when you allow it with
`VELT_NATIVE_FROM_SOURCE=1` (it compiles code it fetched): `VELT_NATIVE_FROM_SOURCE=1 velt install`.
A path dependency (this repository's examples use one) builds them the first time, into
`packages/sqlite/target/velt-native/`, and again when they change. The first build downloads the
pinned zig once (about 55 MB, kept for every later build) and then compiles SQLite once, about
25 s on a loaded M-series Mac; later builds reuse the result.

([Packages with native code](https://veltlang.com/docs/book/native-packages/).) The driver is
**synchronous**: a typical query takes microseconds, which is less than handing it to a thread
pool and back would cost. Run a long query inside `spawn(...)`.

- `open(path, opts = {}): Database`. `path` can be a file, `":memory:"` or a `file:` URI.
  Options: `readonly`, `fileMustExist` (throws `SQLITE_CANTOPEN` instead of creating the file),
  `timeout` (how long to wait for another connection's lock, or another thread's transaction, in ms;
  default 5000), `statementTimeout` (below) and `wal`
  (`journal_mode = WAL`).
- `Database` is a handle, so you can pass it around and capture it in handlers and tasks.
  Methods: `exec(sql)` (a script, no parameters), `prepare(sql, opts = {}): Statement`,
  `pragma(source): string` (first value, for example `"wal"`), `inTransaction`,
  `transaction(fn)`, `begin(): Transaction`, `backup(path, opts = {})`, `function(…)`,
  `aggregate(…)`, `serialize()`, `interrupt()` and `close()`.
- `Statement`: `run(): RunResult { changes, lastInsertRowid }`, `get<T>(): T | null`,
  `all<T>(): T[]`, plus `runWith(params)`, `getWith<T>(params)` and `allWith<T>(params)`,
  `columns()` and `close()`. `T` is usually inferred from the annotation
  (`const u: User | null = s.getWith(…)`). A statement releases itself when dropped, and preparing
  the same SQL again is a cache hit.
- **Rows one at a time**: `iterate<T>()` and `iterateWith<T>(params)` return a `RowIterator<T>`,
  which reads each row when it is asked for, so a large result never has to fit in memory:
  `for (const u of s.iterate<User>()) { … }`, or
  `const rows: RowIterator<User> = s.iterateWith({ age: 30 })`. The connection is free for other
  statements between two rows. The iterator ends after the last row, on an error, when the loop is
  left early, with `close()`, or when dropped; until then it holds a read lock on the database, so
  `DROP TABLE` on the same connection throws `SQLITE_LOCKED`. Changing rows that it has not reached
  yet may or may not show in it (SQLite leaves that open): use `all` when that matters. Each run
  compiles its SQL again, so for a few rows `all` is the faster one.
- **Parameters** bind as their `JSON.stringify` text would, but numbers, strings, bools, string
  enums, `null` and `u8[]` go to SQLite directly, without making the text. An object binds
  `:name`/`@name`/`$name` by field name (extra fields are ignored; a missing one throws
  `SQLITE_RANGE`). An array, or a single number or string, binds `?` by position. Mapping:
  integer → INTEGER, float → REAL, string → TEXT, bool → 0/1, null → NULL, `u8[]` → BLOB.
- **Rows**: a column fills the field with the same name (rename with `AS`), read straight from
  SQLite. INTEGER goes into integer fields exactly (all of i64) and into `f64` fields, REAL into
  `f64`, TEXT into `string`, a string enum or a union of string literals, BLOB into `u8[]`. NULL
  goes into `T | null`, and leaves a field `a?: T` out. A column declared `JSON` goes into an
  object, an array, a `Record` or a `JsonValue`, parsed; into a `string` it goes as it is. A
  row that doesn't fit `T` throws `SQLITE_MISMATCH`, and the message names the column:
  `column "id": expected i64 (row 0)`.
- **Rows by position**: into a tuple (`all<[i64, string]>()`) the columns go in order, each read as
  a field of that type is; a row of more or fewer columns throws `SQLITE_MISMATCH`. Into an array
  (`all<string[]>()`) every column goes as the one type.
- **Rows of any statement**: a `SqlValue` is what a cell holds, `null | i64 | f64 | string | u8[]`,
  not converted: a `BOOLEAN` is 0 or 1, and a column declared `JSON` its text.
  `all<Record<string, SqlValue>>()` gives the values by name, `all<SqlValue[]>()` by position. When
  two columns have one name, the record keeps only the last one's value; the array keeps both.
- `columns(): Column[]` says what the columns of a statement are, without running it: `name`, and
  `column`, `table`, `database` (where the values come from) and `type` (as declared), which are
  `null` for an expression. It is empty for a statement that returns no rows. It shows the tables as
  they are now; what another connection changed shows after the next call that runs something.
- `transaction(fn)` (`fn: () => T`) commits after `fn` returns and returns its result. If
  `fn` throws, or any operation on the connection failed in the meantime (even one `fn` caught), it
  rolls back and throws that error: the transaction is all-or-nothing. Nested calls use savepoints:
  a failed inner transaction undoes only its own work. Only a failure that makes SQLite undo
  everything by itself (a write stopped by `interrupt()` or a time limit, a full disk, `OR
  ROLLBACK`) fails the outer ones too, and what `fn` writes after it is undone as well. `begin()`
  returns a `Transaction` with `commit()` and `rollback()` for explicit control. An interrupt stays
  in effect while an iterator is open, and stops `rollback()` too (`SQLITE_INTERRUPT`): repeat it
  once the iterator has ended. (`transaction()` sees to that by itself.)
- **Transactions and threads**: `transaction(fn)` holds the connection for its thread, so other
  threads' calls on the same `Database` wait until it has committed or rolled back. One that waits
  for longer than the database's `timeout` throws `SQLITE_BUSY` ("another thread's transaction holds
  the connection"), `inTransaction` and `close()` too; the transaction goes on. So keep `fn` short,
  and don't let it wait for a thread that uses the same connection. `interrupt()` never waits, nor
  does an iterator that is closed or dropped. `begin()` doesn't hold the connection, as its
  `Transaction` may be carried to another thread: what other threads write before its `commit()` or
  `rollback()` is part of it, and is undone with it. On a `Database` that several threads share, use
  `transaction(fn)`.
- `backup(path, opts = {})` copies the whole database, in memory or in a file, to the file `path`,
  replacing what it holds. Tasks go on using the database meanwhile: they get their turn after every
  `pages` pages (default 1000; 0 copies all at once), and what they write is in the copy too.
  `progress: (copied, total) => void` is called after each such step. The backup waits for locks up
  to the database's `timeout`, then throws `SQLITE_BUSY`; a transaction open on this connection that
  has written is such a lock, so don't call it inside one. A write of another connection makes the
  copying start over. After an error the file is as it was before.
- **SQL functions**: `function(name, fn, opts = {})` makes `fn` a function SQL can call on this
  connection: `db.function("half", (x: f64) => x / 2)`. The types of the parameters say what SQL may
  pass (numbers, `bool` for 0 and 1, `string`, a string enum or literals, `u8[]`, `SqlValue`, and
  `T | null` where NULL may come); anything else throws `SQLITE_MISMATCH`. `(...xs: f64[])` takes
  any number of arguments. The result has one of the same types, or is NULL for a function that
  returns nothing. Two functions of one name with different numbers of arguments are two functions.
- `aggregate(name, { start, step, result }, opts = {})` makes one like `sum`: `start` gives the
  state of a group, `step(state, ...args)` the state after one more row, `result(state)` what SQL
  gets, also for a group without rows. Sliding windows (`OVER (ORDER BY ...)`) can't use it.
- An error a function throws ends the statement and is thrown there: a `SqliteError` with its own
  `code` and message, any other as `SQLITE_ERROR` with its message. After an error in `step`,
  `result` isn't called. A panic ends the program. A function runs in the middle of a statement, on
  whatever thread that is on, so
  - it can't use the same connection: that throws `SQLITE_MISUSE` (other tasks wait their turn);
  - what it counts or collects belongs in a `shared` value, or the program doesn't compile;
  - it can't be replaced while a statement uses it: that throws `SQLITE_BUSY`;
  - one that captures the `Database` itself keeps the connection alive until `close()` is called.
- Options of both: `deterministic`, for a function that always gives the same for the same
  arguments. SQLite may then call it less often, and allows it in indexes and generated columns;
  nothing checks the promise. `directOnly`, for a function that only the program's own SQL may call.
  A database file brings its own SQL along: views, triggers, defaults and indexes, which run when
  the program reads or writes a table. So set it for every function that does something or tells
  something (sends, deletes, reads a file or a secret) if the program opens files it didn't make.
- `serialize(): u8[]` gives the whole database, in memory or not, as the bytes of a file, and
  `deserialize(bytes, opts = {}): Database` makes a new in-memory database of such bytes, copying
  them. Options: `readonly` and `statementTimeout`. Bytes that are no database throw
  `SQLITE_NOTADB`; damaged ones may only throw `SQLITE_CORRUPT` once a call reads the damaged part.
  Such a database can grow to 1 GB. If the bytes come from somebody else, their views and triggers
  do too: see `directOnly` above.
- SQLite's loadable extensions aren't supported: a path given at run time would bring in native code
  that the program never allowed (`allowNative`). FTS5, R-Tree and JSON are built in.
- **Stopping a call**: `statementTimeout` in milliseconds, for every call of a connection
  (`open(path, { statementTimeout: 500 })`) or of one statement (`prepare(sql, { statementTimeout:
  5000 })`, which goes before it; `Infinity` is no limit). It is for one `run`, `get`, `all`, `exec`
  or `pragma`, or for each row of `iterate`: what the program does between two rows doesn't count.
  `db.interrupt()`, from another task, stops what runs on the connection, or does nothing if nothing
  does; an open iterator counts as running, so its next row throws, and other calls do until it has
  ended. Either way the call throws `SQLITE_INTERRUPT`; for a time limit the message says so.
  Neither cuts short a wait for another connection's lock (that is `timeout`'s), nor one long step
  inside SQLite.
- `SqliteError { code, message }`: `code` is SQLite's name, for example `"SQLITE_ERROR"`,
  `"SQLITE_CONSTRAINT_UNIQUE"`, `"SQLITE_BUSY"`, `"SQLITE_INTERRUPT"`, `"SQLITE_RANGE"` (parameters)
  or `"SQLITE_MISUSE"` (closed handle, several statements passed to `prepare`).

```ts
import { Database, open, SqliteError } from "velt/db/sqlite";

struct Total {
  n: i64;
}

// Counting takes as long as it takes, but no longer than two seconds, or until `db.interrupt()`.
function count(db: Database): i64 | null {
  try {
    const s = db.prepare("SELECT count(*) AS n FROM events", { statementTimeout: 2000 });
    const total: Total | null = s.get();
    return total?.n ?? null;
  } catch (e) {
    if (e instanceof SqliteError && e.code == "SQLITE_INTERRUPT") {
      return null;
    }
    throw e;
  }
}
```

```ts
import { Database, open, SqlValue } from "velt/db/sqlite";

function text(v: SqlValue): string {
  if (v == null) {
    return "";
  }
  return typeof v === "string" ? v : JSON.stringify(v);
}

// Any query's result, a line per row, under the names of its columns.
function report(db: Database, sql: string): string {
  const query = db.prepare(sql);
  const lines = [query.columns().map((c) => c.name).join("\t")];
  for (const row of query.iterate<SqlValue[]>()) {
    lines.push(row.map(text).join("\t"));
  }
  return lines.join("\n");
}

function main() {
  const db = open(":memory:");
  console.log(report(db, "SELECT 1 AS id, 'Ann' AS name"));
  const pair: [i64, string] | null = db.prepare("SELECT 2, 'Bob'").get();
  console.log(pair?.[1]); // Bob
  db.close();
}
```

```ts
import { open } from "velt/db/sqlite";

class Values {
  all: f64[] = [];
}

function main() {
  const db = open(":memory:");
  db.exec("CREATE TABLE marks (name TEXT, mark REAL)");
  db.exec("INSERT INTO marks VALUES ('Ann', 4), ('ann', 9), ('Bob', 5), ('ANN', 5)");
  db.function("folded", (s: string) => s.toLowerCase(), { deterministic: true });
  db.exec("CREATE INDEX marks_by_name ON marks (folded(name))");
  db.aggregate("median", {
    start: () => new Values(),
    step: (v: Values, x: f64) => {
      v.all.push(x);
      return v;
    },
    result: (v: Values) => {
      const sorted = v.all.toSorted((a, b) => a - b);
      return sorted.length == 0 ? null : sorted[Math.floor(sorted.length / 2)];
    },
  });
  const sql = "SELECT folded(name), median(mark) FROM marks GROUP BY 1 ORDER BY 1";
  for (const [name, mark] of db.prepare(sql).iterate<[string, f64]>()) {
    console.log(name, mark); // ann 5, bob 5
  }
  db.close();
}
```

```ts
import { deserialize, open } from "velt/db/sqlite";
import { readFileBytesSync, writeFileSync } from "velt/fs";

// Saves an in-memory database as a file, and loads that into memory again.
function main() {
  const db = open(":memory:");
  db.exec("CREATE TABLE notes (text TEXT); INSERT INTO notes VALUES ('hello')");
  writeFileSync("notes.db", db.serialize());
  db.close();
  const copy = deserialize(readFileBytesSync("notes.db"));
  console.log(copy.prepare("SELECT text FROM notes").get<[string]>()?.[0]); // hello
  copy.close();
}
```

```ts
import { open, SqliteError } from "velt/db/sqlite";

class User {
  id: i64;
  name: string;
  constructor(id: i64, name: string) {
    this.id = id;
    this.name = name;
  }
}

async function main() {
  const db = open(":memory:");
  db.exec("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE)");
  const insert = db.prepare("INSERT INTO users (name) VALUES (:name)");
  console.log(insert.runWith({ name: "Ann" }).lastInsertRowid); // 1
  db.transaction(() => {
    for (const name of ["Bob", "Cy"]) {
      try {
        insert.runWith({ name: name });
      } catch (e) {
        if (e instanceof SqliteError) {
          console.log(e.code); // any failure here rolls the whole transaction back
        }
      }
    }
    return 0;
  });
  const users: User[] = db.prepare("SELECT id, name FROM users ORDER BY id").all();
  const bob: User | null = db.prepare("SELECT * FROM users WHERE name = ?").getWith(["Bob"]);
  console.log(users.length, bob?.id); // 3 2
  db.close();
}
```

Notes: SQLite has no boolean type. A column declared `BOOLEAN` decodes into a `bool` field; a
0/1 from an expression needs an integer field. `JSON.stringify` writes a whole-number `f64`
such as `3.0` as `3`, so it is bound as INTEGER. A `REAL` column converts it back, but a column
with no declared type keeps it as an integer. A connection is one SQLite connection with a lock
around each call: tasks can share a `Database`, but their statements run one at a time, and a
`transaction(fn)` keeps the connection to its own thread until it ends. What other threads call
meanwhile waits for that and is never part of the transaction. For parallel readers, open one
connection per task with `wal: true`. After `close()` through one copy of a `Database`, every copy
throws `SQLITE_MISUSE` (closing again does nothing). WebAssembly isn't supported (a native library
can't be used there).

## Layout

- `src/lib.velt`: the API (re-exports); `src/database.velt`, `statement.velt`, `transaction.velt`,
  `row_iterator.velt`, `run_result.velt`, `open_options.velt`, `prepare_options.velt`,
  `backup_options.velt`, `function_options.velt`, `deserialize_options.velt`, `aggregate.velt`,
  `column.velt`, `errors.velt`: one type each; `src/backup.velt`: the copying; `src/serialize.velt`:
  a database as bytes; `src/time_limit.velt`: how long a call may take; `src/sqlite3.velt`: SQLite's
  C functions, the only `declare c`s, with `src/connection.velt` (the handle and its gate),
  `src/left.velt` (what other threads let go of during a transaction), `src/thread.velt` (which thread
  this is), `src/book.velt` (its statement cache), `src/info.velt` (what the cache remembers of a
  statement),
  `src/compiled.velt` (a stepped statement and its current row) and `src/binder.velt` (its
  parameters).
- `src/functions/`: SQL functions written in Velt: `define.velt` makes them, `calling.velt` knows
  which thread runs one, `generate/` writes each one's call from its types.
- `src/rows/`: rows read into types and parameters bound from them, by code generated for each type
  at compile time (`src/rows/generate/`).
- `native/`: SQLite's amalgamation, unchanged; to update it, replace both files with a release's,
  update the version and checksums in `package.velt`, and run `velt native headers`.
- `tests/`: `velt test` in this directory runs them (`scripts/check.sh` runs every package's).

The package uses only public std APIs: velt/ffi, velt/encoding (`utf8ByteAt`, `utf8Length`),
velt/sync (`Backoff`), velt/compiler (`cold`), velt/fs and, at compile time, velt/generate.
