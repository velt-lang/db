# velt/db/postgres

`import { connect, createPool, listen, Client, Pool, PgError } from "velt/db/postgres"`. A PostgreSQL client
written in plain Velt on `velt/net`, with an API close to node-postgres. Every call that talks to
the server is async.

```ts ignore
// package.velt
dependencies: {
  // From this repository (there is no public registry yet):
  "velt/db/postgres": {
    git: "https://github.com/velt-lang/db",
    branch: "main",
    path: "packages/postgres",
  },
  // Or a checkout: "velt/db/postgres": { path: "../db/packages/postgres" },
},
```

Nothing here runs native code, so using the package needs no toolchain beyond `velt`.
The full guide: https://veltlang.com/docs/packages/postgres/.

- `connect(url): Promise<Client>`. `url` is `postgres://user:password@host:port/db?options` or
  a libpq string (`host=… user=… dbname=…`). Supported options include `connect_timeout`,
  `application_name`, `sslmode` and `statement_timeout`: milliseconds after which the server stops
  a statement, which then throws `"57014"` and leaves its connection usable; and `max_reply_size`
  (below).
- `Client` is a handle, so you can pass it around and capture it in tasks. Concurrent
  queries on one client are pipelined on its connection. Methods:
  - `query<T, P>(sql, params): T[]`, `queryOne<T, P>(sql, params): T | null`,
    `execute<P>(sql, params): i64` (rows affected or returned);
  - the same without parameters: `select<T>(sql)`, `selectOne<T>(sql)`, `run(sql)` (passing
    `{}` as `params` also works);
  - `batch(sql)` runs a script of `;`-separated statements (no parameters, not prepared);
  - `batchQuery<T, P>(sql, paramSets: P[]): T[][]`,
    `batchQueryOne<T, P>(sql, paramSets): (T | null)[]` and
    `batchExecute<P>(sql, paramSets): i64[]` run one statement with many parameter sets in one
    round trip (one message group with a single Sync, like pgx's `Batch`): the server runs
    them as one implicit transaction, so if one execution fails the whole batch throws that
    error and, outside a transaction, none of its writes are kept;
  - `iterate<T, P>(sql, params, page = 500)`, for `for await`: the rows one at a time, for a result
    too large for memory (below);
  - `cancel(): Promise<void>`, from another task, stops the statement that is running: it throws
    `"57014"` there and the client stays usable (below);
  - `begin(): Transaction`, `transaction(fn)`, `inTransaction`, and `close()`.
- **Prepared statements** are cached per connection (256 per connection, least recently used
  evicted), so repeating a query costs one round trip.
- **Parameters** are a value that std passes through `JSON.stringify`. An array binds
  `$1, $2, …` by position. An object binds `:name` or `$name` by field name (std rewrites them
  to `$n` once per statement; `::type` casts, strings, quoted identifiers and comments are
  left alone). Values are converted for the types the server inferred: integers are
  range-checked for `int2`/`int4`, numbers also go to `numeric` and text, bools go to `bool`,
  `u8[]` goes to `bytea`, and a string goes to text and `json`/`jsonb` (pass
  `JSON.stringify(doc)`). A string for any other type (`uuid`, `date`, `timestamptz`,
  `numeric`, arrays such as `"{1,2}"`, enums) is parsed by the server. Array elements share
  one type, so mixed positional values are either an object or all strings.
- **Rows**: a column fills the field with the same name (rename with `AS`), read straight from
  the reply:

  | PostgreSQL | Velt field |
  |---|---|
  | `int2`, `int4`, `int8`, `oid` | integer types (exact for all of i64), `f64` |
  | `float4`, `float8` | `f64`, with NaN and ±Infinity; integer types when it is one exactly |
  | `numeric` | `string` with its exact digits (`"12.50"`); cast `::float8` for a number |
  | `bool` | `bool` |
  | `text`, `varchar`, `char(n)`, `name`, `citext`, enums, `uuid` | `string`, a string enum, a union of string literals |
  | `date`, `time`, `timestamp` | ISO 8601 `string` (`"2024-02-29"`, `"13:45:00"`, `"2024-02-29T13:45:00.5"`) |
  | `timestamptz` | ISO 8601 in UTC (`"2024-02-29T11:45:00.500Z"`) |
  | `timestamp`, `timestamptz` | also `Date`, to the millisecond; a `timestamp` is taken as UTC, and `infinity` is no `Date` |
  | `interval` | PostgreSQL's text form `string` (`"1 year 2 mons 3 days 04:05:06.5"`) |
  | `money` | exact amount `string` (`"-1234.50"`, no currency symbol or grouping) |
  | `inet`, `cidr`, `macaddr`, `macaddr8` | PostgreSQL's text form `string` (`"10.0.0.1"`, `"10.0.0.0/8"`) |
  | `json`, `jsonb` | any type matching the document (nested classes, arrays, …) |
  | `bytea` | `u8[]` |
  | arrays of the above | `T[]`, `T[][]` (NULL elements need `(T \| null)[]`) |
  | domains | as their base type |
  | any of these | `JsonValue`, as `JSON.stringify` would write it: an `int8` beyond 2^53 is rounded, NaN and ±Infinity are null |
  | NULL | `T \| null`; a field `a?: T` is left out |

  A row that doesn't fit `T` throws `EMISMATCH`, and the message names the column:
  `column "id": expected i64 (row 0)`.

  Other types (ranges, composites, geometric types, …) throw `ENOTSUP`; cast them, for
  example `d::text`. Fractions of a second use 3 digits for whole milliseconds, 6
  otherwise, and are left out when zero.
- `transaction(fn)` (`fn: async (tx: Client) => T`, which may throw) commits after `fn`
  returns. If `fn` throws, or any operation on the client failed in the meantime (even one `fn`
  caught), it rolls back and throws that error (the first failed operation's). Nested calls use
  savepoints: a failed inner transaction undoes only its own work. `begin()` returns a
  `Transaction` with async `commit()` and `rollback()` for explicit control.
- `COPY`, streamed: `copyFrom(sql): CopyWriter` starts `COPY … FROM STDIN` (for example
  `"COPY items (id, name) FROM STDIN (FORMAT csv)"`); `await w.write(text)` /
  `writeBytes(u8[])` send chunks split anywhere, `await w.end()` completes it and returns the
  rows copied, `w.abort()` cancels it (nothing is copied). `copyTo(sql): CopyReader` starts
  `COPY … TO STDOUT`; `await r.read()` returns the data received so far (whole rows in the
  text and CSV formats, up to ~64 KiB per call), `readBytes()` the same as bytes (binary
  format), both null at the end; `r.close()` stops early. A `CopyReader` is an
  `AsyncIterable<string>`: `for await (const chunk of r)` reads the text chunks to the
  end (leaving the loop early keeps the copy open: `close()` it). The connection is busy until the
  copy ends; a failed copy counts against an enclosing `transaction`.
- `createPool({ url, max?, waitTimeout?, idleTimeout?, maxLifetime? }): Pool` (default `max` 10; a
  bad connection string throws here, connections open on first use). The times are in
  milliseconds, and without them there is no limit: `waitTimeout` is how long an operation waits
  for a connection while all `max` are busy before it throws `"ETIMEDOUT"`; a connection nobody
  used for `idleTimeout` is closed; one older than `maxLifetime` is closed once nobody uses it. A
  `Pool` has the same `query`/`queryOne`/`execute`/`select`/
  `selectOne`/`run`/`batch`/`batchQuery`/`batchQueryOne`/`batchExecute`/`iterate` methods, each running on
  a free connection (waiting when all `max` are busy), plus `connect(): Client` (a dedicated
  connection; its `close()` returns it to the pool), `transaction(fn)` on a dedicated
  connection, `idleCount` and `end()`. Pools are safe to use from many spawned tasks.
- `listen(url, channels): Promise<Listener>` listens to what `NOTIFY` sends, on a connection of its
  own (below).
- `PgError { code, message, detail, constraint }`: `code` is the server's SQLSTATE (for
  example `"23505"` unique violation, `"42P01"` undefined table, `"42601"` syntax error,
  `"25P02"` statement in an aborted transaction). Failures outside the server use names:
  `"ECONNREFUSED"` (and the other velt/io names), `"ECONNRESET"` (connection lost),
  `"ETIMEDOUT"` (also: no free connection within `waitTimeout`), `"ECLOSED"` (closed client or
  ended pool), `"ENOMSG"` (no notification in time), `"EINVAL"` (connection string or parameters),
  `"ETLS"`, `"ENOTSUP"` (a column type that can't be decoded), `"EMISMATCH"` (a row that
  doesn't fit `T`) and `"EMSGSIZE"` (a reply over `max_reply_size`).
- **TLS**, as libpq has it, through `velt/net`:
  - `disable` is plain text.
  - `prefer` (the default) and `require` send `SSLRequest`. A server that answers `S` gets TLS on
    that socket (velt/net's `startTls`), encrypted but **without a certificate check**, as libpq
    does: it keeps out passive listeners, not someone who can intercept the connection. A server
    that answers `N` has no TLS: `prefer` goes on in plain text, `require` fails with `"ETLS"`. Any
    other answer, and any failed handshake, is `"ETLS"`: plain text comes only from an `N`. This
    works with any server version, and with a self-signed certificate such as Debian and Ubuntu
    install.
  - `verify-ca` and `verify-full` send `SSLRequest` too, and check the server's certificate in
    the handshake that follows (velt/net's `startTls`), so they work with every server version.
    The certificate must be within its validity and chain to a trusted root. `verify-full`
    trusts the PEM file named by `sslrootcert` and Mozilla's roots, and requires the certificate
    to be for the host in the URL, a name or an IP address among its subject alternative names
    (the common name does not count). `verify-ca` takes a certificate for any host, as libpq
    does, so it trusts the `sslrootcert` file alone and needs one: without it connecting fails
    with `"ETLS"` before anything is sent. A server that answers `N`, a certificate that does not
    verify and any failed handshake are `"ETLS"`.
  - `sslnegotiation=direct` with `verify-ca` or `verify-full` skips `SSLRequest` and starts TLS at
    once (ALPN `postgresql`, which the server must agree to), as PostgreSQL 17 and later accept.
    This path goes through velt/net's `connectTls`, which checks the host name under both modes,
    so here `verify-ca` is as strict as `verify-full`. An older server, or a proxy without direct
    TLS, fails with `"ETLS"` and a message that says so.

  The answer to `SSLRequest` is read one byte at a time, so nothing sent in plain text after it is
  taken for part of the encrypted stream (libpq's CVE-2021-23222). The handshake ends by the
  connection's deadline: `connect_timeout`, else 30 seconds for the whole opening of each host.
  `sslnegotiation=direct` changes nothing under `prefer` and `require`, which always ask first. A server that refuses a TLS connection (`hostnossl`) is not tried
  again in plain text. SCRAM channel binding isn't offered.
- **SCRAM** has no SASLprep, since std has no Unicode normalization: a password goes as its own UTF-8
  bytes. ASCII passwords and those already in Unicode's compatibility normal form (NFKC) work. One
  that SASLprep would change (`Ⅸ` for `IX`, a no-break space, a soft hyphen) is refused by the
  server with `"28P01"`; md5 and cleartext passwords aren't affected.
- Unix-domain sockets (`host=/dir`) throw `"ENOTSUP"`, and keepalive options are accepted and do
  nothing, so a connection gets no `SO_KEEPALIVE`: `velt/net` has no Unix-domain stream and no
  socket options, and a socket made in Velt with `declare c` can't become a `TcpStream`.

```ts
import { connect, createPool, PgError } from "velt/db/postgres";

class User {
  id: i64;
  name: string;
  constructor(id: i64, name: string) {
    this.id = id;
    this.name = name;
  }
}

async function main() {
  const db = await connect("postgres://app@localhost/app");
  await db.batch("CREATE TEMP TABLE users (id BIGSERIAL PRIMARY KEY, name TEXT UNIQUE)");
  await db.execute("INSERT INTO users (name) VALUES (:name)", { name: "Ann" });
  const users: User[] = await db.query("SELECT id, name FROM users WHERE id > $1", [0]);
  const ann: User | null = await db.queryOne("SELECT * FROM users WHERE name = :n", { n: "Ann" });
  console.log(users.length, ann?.id); // 1 1
  try {
    await db.transaction(async (tx) => {
      await tx.execute("INSERT INTO users (name) VALUES ($1)", ["Bob"]);
      try {
        await tx.execute("INSERT INTO users (name) VALUES ($1)", ["Ann"]);
      } catch (e) {
        if (e instanceof PgError) {
          console.log(e.code, e.constraint); // 23505 users_name_key
        }
      }
      return 0;
    });
  } catch (e) {
    console.log("rolled back:", e.message); // Bob was not inserted either
  }
  db.close();

  const pool = createPool({ url: "postgres://app@localhost/app", max: 4 });
  console.log(await pool.run("SELECT 1")); // 1
  pool.end();
}
```

Notes: after `close()` or `end()` through one copy of a `Client` or `Pool`, every copy throws
`"ECLOSED"` (closing again does nothing). A pooled connection goes back to the pool only when nothing
is in flight on it: one still in a transaction, with a statement still running (one given up on with
`timeout`), or with a `COPY` still open when its client is closed is dropped rather than reused, and
an open `COPY`'s reader or writer then fails with `"ECONNRESET"`.

A task that stops waiting (`timeout`, a lost `Promise.race`) is not dropped in Velt: its statement,
or `pool.transaction`'s body, runs on to its end, and the connection goes back then. A task that
panics under `catchPanic` (what `velt/net/http/server` does with a handler that panics) is abandoned
with nothing it held dropped, so a connection it held, from `pool.connect()`, `pool.transaction` or
a one-statement call, never goes back: the pool has one connection less until `end()`. Should the
runtime drop a task (nothing does today), its values are dropped and neither its `catch` nor its
`finally` runs: a `pool.transaction` connection is then closed, so the server rolls back, and the
pool may open another; a one-statement call's connection goes back once its reply is read; but a
`Client` from `pool.connect()` is a Copy handle with nothing to drop, so its connection never goes
back.

So a statement that may take too long needs a limit on the server, or it keeps its connection busy
although nobody waits for it any more: put `statement_timeout` in the URL for all of them, or call
`cancel()` on the client:

```ts
import { connect } from "velt/db/postgres";
import { timeout, TimeoutError } from "velt/task";

async function main() {
  const db = await connect("postgres://app@localhost/app");
  try {
    await timeout(db.run("SELECT pg_sleep(60)"), 1000);
  } catch (e) {
    if (e instanceof TimeoutError) {
      await db.cancel(); // the statement ends now, not in 59 s
    }
  }
  db.close();
}
```

`cancel()` opens a short connection of its own, as the protocol asks, encrypted like the client's, and
resolves once the server has taken the request; with nothing running it does nothing. Of statements
sent together it stops only the running one. The server gives no answer, so a statement that ends at
that very moment isn't stopped, and one started right behind it may be instead: wait for the first
one's outcome before the next. A pooled client closed while its `cancel()` is under way is dropped
rather than reused. A proxy may pass on no key for it; then it throws `"ENOTSUP"`. (PgBouncer passes
it on, but refuses `statement_timeout` unless it is among its `ignore_startup_parameters`.)

A pool looks at an idle connection's socket before it hands it out (a read that doesn't wait), so
one whose session the server ended while it was idle (its FATAL `"57P01"` has come, or the socket
closed) is dropped and another taken or opened. On a TLS connection made after `SSLRequest` (every
mode but `sslnegotiation=direct`), the look reads one byte of the socket, and a byte that came goes
to the TLS stream, so what it can decrypt is looked at as on a plain connection: a notification is
kept and the connection handed out, a FATAL drops it, and part of a record waits for the next read.
With `sslnegotiation=direct` the check first waits on the socket for a moment that ends at once, which
lets velt/net's TLS take what has come. A
statement is never sent twice: a session that ends after that check, or a reply lost after the
server ran the statement, fails the call with `"57P01"`, `"ECONNRESET"` or the like, and the server
may have run and committed it.

## Results of any size

`query` holds every row at once. `iterate` asks the server for a page of rows, and for the next one
when those are used up, so it holds at most one page:

```ts
import { createPool } from "velt/db/postgres";

struct Visit {
  id: i64;
  page: string;
}

async function main() {
  const db = createPool({ url: "postgres://postgres:velt@127.0.0.1:5432/app" });
  const sql = "SELECT id, page FROM visits WHERE id > $1 ORDER BY id";
  for await (const v of db.iterate<Visit, i64[]>(sql, [1000])) {
    console.log(`${v.id} ${v.page}`);
  }
  db.end();
}
```

- **On a pool** it takes a connection of its own and runs the statement in a transaction, which
  commits after the last row. Leaving the loop earlier, or an error, rolls back; that matters for an
  `INSERT … RETURNING`. What the loop itself runs on the pool goes on other connections, so with
  `max: 1` it would wait for ever.
- **On a client** it needs an open transaction, which the server keeps the rows for
  (`db.transaction`, `begin`); otherwise it throws `"EINVAL"`. Each page is a request of its own, so
  other statements on the client go in between, also from inside the loop. Leaving the loop early
  closes what the server kept.
- Each page is a round trip. For a result that fits in memory `query` is quicker.

**A limit.** `max_reply_size=<bytes>` in the connection string is the most the server may send for
one request (one page of `iterate`, one whole batch); without it, or with 0, there is no limit. It
protects the program's memory from a query that returns far more than was thought, and from a
server that isn't to be trusted. Past it the request throws `"EMSGSIZE"` and the connection ends, so
that the rest needn't be read: requests behind it on the same client throw `"ECONNRESET"`, and a
pool opens another. For `copyTo`, and for a listener, it holds for each message (a row, a
notification) instead. Decoded rows take more memory than their bytes in the reply.

## LISTEN and NOTIFY

```ts
import { connect, listen } from "velt/db/postgres";

async function main() {
  const url = "postgres://postgres:velt@127.0.0.1:5432/app";
  const jobs = await listen(url, ["jobs"]);
  const db = await connect(url);
  await db.execute("SELECT pg_notify($1, $2)", ["jobs", "42"]);
  for await (const n of jobs) {
    console.log(`${n.channel}: ${n.payload}`); // jobs: 42
    jobs.close(); // ends the loop
  }
  db.close();
}
```

A `Listener` has a connection of its own, outside any pool.

- `next(ms?): Promise<PgNotification | null>` gives the next notification, null once `close()` was
  called, and throws `"ENOMSG"` if none came within `ms`. `for await` does the same until `close()`;
  leaving the loop early keeps listening. Tasks may share a listener: each notification goes to one
  of them. To stop waiting use `next(ms)`: a `timeout(l.next(), ms)` goes on waiting unseen and takes
  the next one with it. A call whose task is dropped, such as a request whose client left, takes none.
- `listen(channels)` and `unlisten(channels)` change what it listens to: all channels of a call or,
  if it throws, none.
- `PgNotification { channel; payload; pid; afterGap }`. Notifications that nobody takes are kept in
  memory, all of them.
- A channel's name is taken as it is. `NOTIFY Orders` without quotes goes to `orders`.

**When the connection is lost** it opens another, for up to 10 s with growing waits, and listens to
every channel again. The server keeps nothing for a listener that is away, so notifications may be
missing: `reconnected()` resolves to true each time it is back, which is the moment to look at the
tables for work it was not told of, and the next notification has `afterGap` set. When it gives up,
or the server refuses the user, the database or the channels, every `next()` that waits throws why;
a later one tries again.

## How it works

A request takes no hop through another task, and a connection has no task of its own. Under a short
lock the caller queues its bytes on the socket and takes its place in the line for replies; its own
task sends them when it next waits. The reading end (`Input`) is held by the request whose replies come
next: it reads in its own task, decodes the rows right out of the read buffer, and hands the `Input` to
the next in line. Parameters are encoded in place for the types the server inferred. A task dropped
while it waits or reads drops what it held, and a task starts to read what the server still owes, so
the next request finds the connection in step; a task given up on with `timeout` is not dropped, and
reads its own reply.

## Layout and tests

- `src/lib.velt`: the API (re-exports); `client.velt`, `pool.velt`, `transaction.velt`, `copy_reader.velt`,
  `iterate.velt` and `portal.velt` (rows a page at a time),
  `copy_writer.velt`, `errors.velt`: the public types.
- The connection: `line.velt` (the state behind its lock) and `sent.velt`, `failure.velt`, `failure_log.velt`,
  `connection.velt` (requests), `ops.velt` (what `Client` and `Pool` share), `builder.velt`,
  `encoder.velt` and `binary_values.velt` (a request's bytes), `input.velt`, `read_buffer.velt` and `reply.velt` (a reply), `drain.velt` (after a task went away), `startup.velt`,
  `socket.velt`, `upgraded_tls.velt` (TLS after `SSLRequest`, checked as the mode says), `transport.velt` and `tls_read.velt` (the stream
  under it), `config.velt`, `describe.velt`, `prepared.velt`
  and `statement_cache.velt` (statements), `copy_state.velt`.
- `src/rows/`: rows read into types and parameters encoded from them, by code generated for each type at
  compile time (`src/rows/generate/`).
- The pool: `pool_state.velt` (the state behind its lock), `grant.velt`, `taken.velt`,
  `waiting_for_pool.velt`, `waiter_line.velt` and `waiter.velt` (the tasks in line), `opening.velt`, `lent.velt`, `pool_options.velt`,
  `pool_limits.velt` and `reaper.velt` (the time limits).
- A listener: `listener.velt`, `listening.velt` (the state behind its lock), `mailbox.velt`,
  `notification.velt`, `backoff.velt`.
- The protocol: `frontend.velt`, `backend.velt`, `scram.velt`, `md5.velt`, `placeholders.velt`,
  `pg_type.velt`, `values.velt`, `temporal.velt`, `network.velt`, `array_json.velt`, `json_params.velt`.
- `tests/`: `velt test` in this directory. `values`, `auth`, `config`, `placeholders`,
  `fake_server`, `negotiation`, `abandon`, `line`, `wire`, `encoder`, `statement_cache` and
  `waiter_line`, `pool_limits`, `cancel`, `iterate`, `reply_size` and `listener` need no server for most of what they test; the rest need one: set `VELT_TEST_PG_URL`
  (`postgres://user:password@host/db`), without which they do nothing. `VELT_TEST_PG_MD5_URL`,
  `VELT_TEST_PG_SCRAM_URL`, `VELT_TEST_PG_PASSWORD_URL` (cleartext) and `VELT_TEST_PG_TLS_URL`
  add the password exchanges and TLS;
  `VELT_TEST_PG_TLS_UNTRUSTED_URL` (a server with TLS that nothing verifies) and
  `VELT_TEST_PG_PLAIN_URL` (one without TLS), both without `sslmode`, what each `sslmode` does. The
  repository's `scripts/services.sh start` starts a server; it sets
  only `VELT_TEST_PG_URL`.

`src/` uses only public std APIs: velt/net, velt/crypto, at compile time velt/generate, and other std
modules.
