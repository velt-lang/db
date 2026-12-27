# velt/db/redis

`import { connect, subscribe, psubscribe, RedisClient, RedisError, ZMember } from "velt/db/redis"`. A Redis
client close to ioredis, written in Velt on `velt/net`, with no native code: strings with expiry,
counters, hashes, lists, sets, sorted sets, pipelines, `MULTI`/`EXEC` transactions and pub/sub, over
`redis://` or `rediss://` (TLS). One `RedisClient` is one multiplexed connection: commands from any
number of tasks are pipelined on it in order, so it already works as a connection pool (there is no
separate `createPool`).

```ts ignore
// package.velt
dependencies: {
  // From this repository (there is no public registry yet):
  "velt/db/redis": {
    git: "https://github.com/velt-lang/db",
    branch: "main",
    path: "packages/redis",
  },
  // Or a checkout: "velt/db/redis": { path: "../db/packages/redis" },
},
```

The package has no native code, so it needs neither a Rust toolchain nor `allowNative`.
The full guide: https://veltlang.com/docs/packages/redis/.

- `connect(url, opts: RedisConnectOptions { ca?, connectTimeout?, commandTimeout? } = {}):
  Promise<RedisClient>`: URL `redis://[[user]:password@]host[:port][/db]` (`AUTH` and `SELECT` are
  sent for you); `rediss://` uses TLS, also trusting the PEM CAs in `ca`. The two limits: below.
- `RedisClient` (a handle, many tasks may use it at once; `close()` when done; closing
  again does nothing):
  - Commands that take several keys or values take an array: `del(["a", "b"])`.
  - Values are text or bytes: `set`, `mset`, `hset`, `hmset`, `lpush`, `rpush`, `sadd`, `srem`,
    `sismember`, `publish` and `call` take a `string` or a `u8[]`. To read bytes, use the call
    that ends in `Bytes` (below). A call that returns text throws `RedisError` "ENOTUTF8" for a
    value that is not UTF-8, and names the one to use; the connection stays usable. (`lpop` and
    `rpop` have taken the element off the list by then.) Keys, hash fields, channels and the
    members of sorted sets are text; `call` takes bytes in any place.
  - Strings: `get(key): string | null`, `getBytes(key): u8[] | null`, `set(key, value, opts:
    SetOptions = {}): bool` (false when `nx`/`xx` prevented it) with `SetOptions { ex?, px?, exat?,
    pxat?, keepttl?, nx?, xx? }`, `getdel(key)`, `getdelBytes(key)`, `getex(key, opts: GetExOptions
    { ex?, px?, persist? } = {})`, `getexBytes(key, opts)`, `mget(keys): (string | null)[]`,
    `mgetBytes(keys): (u8[] | null)[]`, `mset(entries: Map<string, string>)` (or `Map<string,
    u8[]>`), `incr(key)`, `incrBy(key, n)`, `decr(key)`, `decrBy(key, n)` (`i64`). `SETNX` is
    `set(key, value, { nx: true })`.
  - Keys: `del(keys): i64`, `exists(keys): i64`, `type(key): string` (`"none"` if missing),
    `rename(key, newKey)`, `renamenx(key, newKey): bool`, `keys(pattern): string[]`. Expiry:
    `expire(key, seconds): bool`, `pexpire(key, ms): bool`, `expireat(key, seconds): bool` and
    `pexpireat(key, ms): bool` (Unix times), `ttl(key)`, `pttl(key)` (-1 no expiry, -2 missing),
    `persist(key): bool`. And `ping(): string`.
  - Hashes: `hget(key, field): string | null`, `hgetBytes(key, field): u8[] | null`, `hmget(key,
    fields): (string | null)[]`, `hmgetBytes(key, fields): (u8[] | null)[]`, `hset(key, field,
    value): i64`, `hmset(key, fields: Map<string, string>): i64`, `hgetall(key): Map<string,
    string>`, `hgetallBytes(key): Map<string, u8[]>`, `hexists(key, field): bool`, `hdel(key,
    fields): i64`, `hincrBy(key, field, n): i64`, `hlen(key): i64`.
  - Lists: `lpush(key, values)`, `rpush(key, values)` (new length), `lpop(key)`, `rpop(key)`
    (`string | null`), `lpopBytes(key)`, `rpopBytes(key)` (`u8[] | null`), `lrange(key, start,
    stop): string[]` (negative indexes count from the end), `lrangeBytes(key, start, stop): u8[][]`,
    `ltrim(key, start, stop)`, `llen(key)`.
  - Lists, waiting for an element: `blpop(keys, seconds): ListElement<string> | null`, `brpop`,
    `blpopBytes`, `brpopBytes` (`ListElement<u8[]>`), with `ListElement { key, value }`: below.
  - Sets: `sadd(key, members)`, `srem(key, members)` (`i64`), `smembers(key): string[]`,
    `smembersBytes(key): u8[][]`, `sismember(key, member): bool`, `scard(key)`.
  - Sorted sets: `zadd(key, members: ZMember[]): i64` with `ZMember { member, score: f64 }`,
    `zrange(key, start, stop): string[]`, `zrangeWithScores(...): ZMember[]`, `zrangebyscore(key,
    min, max, opts: ScoreRangeOptions { offset?, count? } = {}): string[]`,
    `zrangebyscoreWithScores(...): ZMember[]`, `zrank(key, member)`, `zrevrank(key, member)` (`i64 |
    null`), `zscore(key, member): f64 | null`, `zrem(key, members): i64`, `zincrby(key, increment,
    member): f64`, `zcard(key)`. Infinite scores map to `±inf`; `min` and `max` are numbers or as
    Redis writes them (`"(5"` leaves out 5, `"-inf"`).
  - Loops over a large collection, a page at a time: `scan(opts)` (keys), `sscan(key, opts)`
    (members), `sscanBytes(key, opts)` (`u8[]`), `hscan(key, opts)` (`[field, value]`),
    `hscanBytes(key, opts)` (`[string, u8[]]`), `zscan(key, opts)` (`ZMember`), all with `opts:
    ScanOptions { match?, count?, type? } = {}` and for `for await`: below.
  - Streams: `xadd(key, fields, opts: XAddOptions { id?, maxlen?, approximate?, nomkstream? } = {}):
    string | null` (the id), `xrange(key, start, end, count?)`, `xrevrange(key, end, start, count?)`
    (`StreamEntry<string>[]`), `xread(streams, opts: XReadOptions { count?, block? } = {}):
    Map<string, StreamEntry<string>[]>`, `xlen(key)`, `xdel(key, ids)`, `xtrim(key, maxlen,
    approximate?)` (`i64`). Groups: `xgroupCreate(key, group, start, mkstream?): bool`,
    `xgroupDestroy(key, group): bool`, `xreadgroup(group, consumer, streams, opts: XReadGroupOptions
    { count?, block?, noack? } = {})`, `xack(key, group, ids): i64`, `xpending(key, group):
    PendingSummary { count, first, last, consumers }`, `xautoclaim(key, group, consumer, minIdleMs,
    start, count?): Claimed<string> { next, entries, deleted }`. The calls that read have a `Bytes`
    form (`StreamEntry<u8[]>`): below.
  - Lua scripts: `eval(script, keys, args): RedisReply`, `evalsha(sha, keys, args)`,
    `scriptLoad(script): string`, and `RedisScript` for one that is used again: below.
  - `call(args): RedisReply` runs any command (`args[0]` is its name); `args` is a `string[]`, or a
    `(string | u8[])[]`.
  - `publish(channel, message): i64` (number of receivers).
  - `pipeline()` / `multi(): RedisPipeline`; `duplicate(): Promise<RedisClient>` (a second
    connection, e.g. for other commands that wait, like `BLMOVE`); `close()`.
- `RedisReply { kind: "nil" | "status" | "error" | "int" | "string" | "array"; text; int;
  items }` with `isNull()`, `isError()`, `asString(): string | null`, `asBytes(): u8[] | null`,
  `asInt(): i64 | null`, `asStrings(): string[]`. It keeps the bytes that came: `text`,
  `asString()` and `asStrings()` throw "ENOTUTF8" for a string that is not UTF-8.
- `RedisPipeline`: queue with `get set getdel mget del exists incr incrBy expire pexpire hget hset
  hmget hgetall hdel lpush rpush lpop rpop lrange ltrim sadd srem smembers zadd zrem zrange zscore
  eval evalsha publish` or `call(args)` (all return nothing), then `exec(): Promise<RedisReply[]>`,
  one reply per command. In a pipeline a rejected command is an `"error"` reply, not a throw; a
  `multi()` transaction the server aborts throws `RedisError` "EXECABORT". `length` counts the
  queued commands.
- `subscribe(target: string | RedisClient, channels, opts = {}): Promise<RedisSubscriber>` and
  `psubscribe(target, patterns, opts = {})` (glob patterns) open a dedicated connection (to the
  URL, or to the server and database a client uses) and resolve once the server confirmed.
- `RedisSubscriber` (a handle): `next(ms?): Promise<RedisMessage | null>` (null after `close()`;
  with `ms`, "ENOMSG" if none came in that many milliseconds), `subscribe(channels)`,
  `unsubscribe(channels)`, `psubscribe(patterns)`, `punsubscribe(patterns)`, `resubscribed():
  Promise<bool>`, `close()` (from any task; closing again does nothing). A subscriber is an
  `AsyncIterable<RedisMessage, RedisError>`: `for await (const m of sub)` receives messages until
  `close()`; leaving the loop early keeps the subscription. Tasks may share one: each message goes
  to one of them. To stop waiting use `next(ms)`: a `timeout(sub.next(), ms)` goes on waiting unseen
  and takes the next message with it. A call whose task is dropped, such as a request whose client
  left, takes none. What it does about a lost connection: below.
- `RedisMessage { channel; message; pattern: string | null; afterGap: bool }` with `messageBytes():
  u8[]` and `channelBytes(): u8[]`; `message` and `channel` throw "ENOTUTF8" when they are not
  UTF-8.
- `RedisError { code, message }`: `code` is the server's error code for error replies
  (`"WRONGTYPE"`, `"ERR"`, `"NOAUTH"`, `"WRONGPASS"`, `"EXECABORT"`, …), an I/O code
  (`"ECONNREFUSED"`, `"ECONNRESET"`, `"ETIMEDOUT"`, `"EINVAL"` for a bad URL or argument), or
  `"ENOTUTF8"` for bytes read as text, or `"ENOMSG"` (`next(ms)`).

```ts
import { connect, subscribe } from "velt/db/redis";

async function main() {
  const redis = await connect("redis://127.0.0.1:6379/0");
  await redis.set("greeting", "hello", { ex: 60 });
  console.log(await redis.get("greeting")); // hello
  console.log(await redis.incr("visits")); // 1, 2, …

  await redis.set("icon", [137u8, 80u8, 78u8, 71u8]);
  console.log((await redis.getBytes("icon"))?.length); // 4

  const p = redis.pipeline();
  p.hset("user:1", "name", "Ada");
  p.hget("user:1", "name");
  const replies = await p.exec();
  console.log(replies[1].asString()); // Ada

  const sub = await subscribe(redis, ["chat"]);
  await redis.publish("chat", "hi");
  for await (const m of sub) {
    console.log(`${m.channel}: ${m.message}`); // chat: hi
    sub.close(); // the loop ends: the next `next()` returns null
  }
  redis.close();
}
```

Notes: the protocol is RESP2, written in Velt; sockets and TLS come from `velt/net`. A lost
connection is reopened automatically: commands already sent on it throw `RedisError` "ECONNRESET"
(they may have run, so they are not resent); later commands wait while the client reconnects with
exponential backoff (50 ms doubling to 2 s, for up to 10 s; then they throw the connect error and
the next command tries again). Messages are pulled with `next()` or `for await`. The text of status
and error replies is always a string (invalid bytes there read as U+FFFD). `getdel`, `getex`,
`exat`, `pxat`, `nomkstream` and `xautoclaim` need Redis 6.2; everything else works from 6.0 on. Not
available on WebAssembly.

## Time limits

```ts
import { connect, RedisError } from "velt/db/redis";

async function main() {
  const redis = await connect("redis://127.0.0.1:6379", {
    connectTimeout: 2000,
    commandTimeout: 500,
  });
  try {
    console.log(await redis.get("greeting"));
  } catch (e) {
    if (e instanceof RedisError) {
      console.log(e.code); // "ETIMEDOUT": no reply in half a second
    }
  }
  redis.close();
}
```

Both are in milliseconds and throw `"ETIMEDOUT"`. `connectTimeout` (10,000 if left out) is for one
attempt to connect: TCP, TLS and the login. `commandTimeout` (no limit if left out) is for a
command, a pipeline or a transaction, the time it waits for a new connection included. A command
whose time is up may have run all the same, unless it was still waiting for a connection: then it is
not sent any more. A reply that comes late is thrown away.

If not one byte came from the server in all that time, the other side is probably gone without a
word. The connection then counts as lost: other commands on it throw `"ECONNRESET"`, and the next
one opens another. A script that keeps the server busy for longer than `commandTimeout` looks the
same, so choose a limit above what your slowest command takes.

`blpop`, `brpop` and `xread` or `xreadgroup` with `block` have `commandTimeout` on top of their own
time, and no limit if they wait for ever. `duplicate()` and subscribers opened from a client take
over its limits; a subscriber has no use for `commandTimeout`.

## Waiting for an element of a list

`blpop` takes the first element off the first list that has one, and waits for one to be pushed:

```ts
import { connect } from "velt/db/redis";

async function main() {
  const redis = await connect("redis://127.0.0.1:6379");
  while (true) {
    const job = await redis.blpop(["jobs:urgent", "jobs"], 30);
    if (job == null) {
      break; // nothing for 30 seconds
    }
    console.log(`${job.key}: ${job.value}`);
  }
  redis.close();
}
```

`seconds` is how long to wait, a fraction too; `0` waits for ever, as in Redis. A command that waits
would hold up all that come after it on its connection, so each call that waits has a connection of
its own, open as long as it waits. The client keeps up to four of them for later calls and closes
the others. `close()` ends the calls that wait with `"EBADF"`.

**An element can be lost.** Redis takes it off the list before it sends it: if the connection breaks
then (`"ECONNRESET"`), no one has it. Work that must not be lost goes through a stream, or through
`LMOVE`, which puts the element on a second list until the work is done.

To stop waiting, use `seconds`. A `timeout(redis.blpop(…), ms)` leaves the call running unseen, and
it takes the next element with it. A call whose task is dropped, such as a request whose client
left, ends: its connection is closed and the next element stays on the list.

## Streams

A stream keeps its entries, and a group shares them out among consumers: work that must not be lost.

```ts
import { connect } from "velt/db/redis";

async function main() {
  const redis = await connect("redis://127.0.0.1:6379");
  await redis.xgroupCreate("orders", "billing", "0", true); // false if it is there already
  await redis.xadd("orders", new Map([["item", "book"]]));

  const news = new Map([["orders", ">"]]); // what no consumer has got yet
  const got = await redis.xreadgroup("billing", "worker-1", news, { count: 10, block: 5000 });
  for (const entry of got.get("orders") ?? []) {
    console.log(`${entry.id}: ${entry.fields?.get("item")}`);
    await redis.xack("orders", "billing", [entry.id]);
  }
  redis.close();
}
```

An entry stays pending for its consumer until `xack`. So one that got lost on the way is not gone:
`xreadgroup` with the id `"0"` instead of `">"` gives a consumer what is pending for it, and
`xautoclaim` takes over what a consumer that is gone left behind. With `block` (milliseconds, `0`
for ever) a call waits on a connection of its own, as `blpop` does.

`StreamEntry { id; fields }`: `fields` is null for an entry that was deleted while it was pending.
Redis allows a field name twice in one entry; the `Map` keeps the last value of it. `call(["XRANGE",
…])` gives them all.

## Going through a large collection

`keys`, `hgetall` and `smembers` give everything at once and hold up the server meanwhile. The scan
loops ask for a page at a time, and commands of other tasks go in between:

```ts
import { connect } from "velt/db/redis";

async function main() {
  const redis = await connect("redis://127.0.0.1:6379");
  for await (const key of redis.scan({ match: "session:*", count: 500 })) {
    if (await redis.ttl(key) == -1) {
      await redis.expire(key, 3600);
    }
  }
  for await (const [field, value] of redis.hscan("user:1")) {
    console.log(`${field}: ${value}`);
  }
  redis.close();
}
```

`match` is a glob pattern, `count` about how many elements a page looks at (10 if left out), `type`
(for `scan` only) the type of the keys. What is there from start to end comes at least once and may
come twice; what is added or removed meanwhile may come or not. The next page is asked for once the
one before is used up, and leaving the loop early leaves nothing behind. An error comes out of the
loop, `"ECONNRESET"` too if the connection is lost while a page is on its way.

## Lua scripts

A script runs atomically on the server. One that is used again is a `RedisScript`:

```ts
import { connect, RedisScript } from "velt/db/redis";

const TAKE = new RedisScript(`
  local left = tonumber(redis.call("GET", KEYS[1]) or "0")
  if left < tonumber(ARGV[1]) then return -1 end
  return redis.call("DECRBY", KEYS[1], ARGV[1])
`);

async function main() {
  const redis = await connect("redis://127.0.0.1:6379");
  await redis.set("stock", "10");
  const left = await TAKE.run(redis, ["stock"], ["3"]);
  console.log(left.asInt()); // 7
  redis.close();
}
```

`run` sends only the script's hash, and its text just when the server answers that it doesn't have
it (`"NOSCRIPT"`: the first time, or after a restart). Nothing ran then, so sending it again is
safe. A script whose connection is lost throws `"ECONNRESET"` and is not sent again, since it may
have run. Arguments are text or bytes, and so are the replies (`asBytes()`). In a pipeline `evalsha`
of a script the server doesn't have is an `"error"` reply, and the other commands run all the same:
load it before with `scriptLoad`.

## A subscriber whose connection is lost

It opens another with the same backoff and subscribes to every channel and pattern again. `next()`
and `for await` just keep waiting. Redis keeps nothing for a subscriber that is away, so messages
published in between are missed, and the subscriber says so:

- The first message after it has `afterGap` set.
- `resubscribed()` resolves to `true` as soon as the subscriber is back, or at once if it came back
  since the last call; to `false` after `close()`. It is for a program that can't wait for the next
  message, such as one that must drop a cache.

```ts
import { RedisSubscriber, subscribe } from "velt/db/redis";

async function dropStale(sub: RedisSubscriber, cache: shared<Mutex<Map<string, string>>>) {
  while (await sub.resubscribed()) {
    cache.with((c) => c.clear()); // keys may have changed while nobody listened
  }
}

async function main() {
  const cache = shared(new Mutex(new Map<string, string>()));
  const sub = await subscribe("redis://127.0.0.1:6379", ["changed"]);
  spawn(dropStale(sub, cache));
  for await (const m of sub) {
    const key = m.message;
    cache.with((c) => c.delete(key));
  }
}
```

After 10 s without a connection every `next()` that waits throws the connect error
(`"ECONNREFUSED"`), and calling it again tries again. If the server refuses the password or the
names (`"NOPERM"`), it throws that at once. `subscribe()`, `unsubscribe()` and the two for patterns
wait while there is no connection; one the server had not confirmed when the connection was lost
throws `"ECONNRESET"` and changed nothing.

## Layout and tests

- `src/lib.velt`: the API (re-exports); `src/client.velt`, `subscriber.velt`, `pipeline.velt`,
  `reply.velt`, `message.velt`, `script.velt`, `errors.velt`, `redis_connect_options.velt`,
  `set_options.velt`, `get_ex_options.velt`, `scan_options.velt`, `score_range.velt`,
  `list_element.velt`, `z_member.velt`: one type each (`src/types.velt` re-exports the last seven).
- `src/resp.velt` and `raw_reply.velt`: the wire protocol; `src/url.velt` and `endpoint.velt`:
  connection URLs; `src/encoder.velt`: commands with values, text or bytes, as a `src/payload.velt`;
  `src/args.velt`: commands with options; `src/text.velt`: a string from the server, which may not
  be UTF-8; `src/connection.velt`: TCP or TLS, the handshake and reconnecting;
  `src/read_buffer.velt`: what has arrived; `src/multiplex.velt`, `line.velt`, `reader.velt`,
  `slot.velt`, `waiting.velt`, `outcome.velt`, `failure.velt`: one connection shared by every task;
  `src/run.velt`: one command; `src/blocking.velt`: commands that wait; `src/stream_types.velt`,
  `stream_args.velt`, `stream_reply.velt`: streams; `src/scan.velt`: the scan loops;
  `src/subscription.velt`: a subscriber's names and the changes to them; `src/inbox.velt`: its
  messages; `src/waiting_next.velt`: a call that waits for one; `src/backoff.velt`: the waits
  between attempts.
- `tests/`: `velt test` in this directory. `bytes.test.velt` has the values that are bytes,
  `resubscribe.test.velt` lost subscribers, `timeouts.test.velt` the time limits. Most need a
  server: set `VELT_TEST_REDIS_URL` (`redis://host:6379`), and for TLS `VELT_TEST_REDISS_URL` and
  `VELT_TEST_REDISS_CA` (a PEM file); without them those tests do nothing. The repository's
  `scripts/services.sh start` starts both servers. `reconnect.test.velt`, `client_edges.test.velt`,
  `resp.test.velt` and `url.test.velt` need none. `tests/ends/` are programs that must end once they
  have closed their client or subscribers; `scripts/check.sh` runs them.

The package uses only public std APIs (velt/net, velt/sync, velt/encoding, velt/crypto, velt/task,
velt/io).
