#!/usr/bin/env bash
# Starts or stops the servers the packages' tests need, on ports of their own, with their data in
# target/services: PostgreSQL, Redis, and Redis over TLS with a throwaway certificate.
#
#   scripts/services.sh start   starts them and writes target/services/env.sh (VELT_TEST_* URLs)
#   scripts/services.sh stop    stops the ones it started
#
# Needs initdb and pg_ctl (PostgreSQL), redis-server and redis-cli, and openssl on PATH. On Debian
# and Ubuntu, PostgreSQL's own programs are in /usr/lib/postgresql/<version>/bin.
set -euo pipefail

cd "$(dirname "$0")/.."
dir="$PWD/target/services"
pg_port="${VELT_DB_PG_PORT:-55432}"
redis_port="${VELT_DB_REDIS_PORT:-56379}"
rediss_port="${VELT_DB_REDISS_PORT:-56380}"

stop() {
    if [ -f "$dir/pg/postmaster.pid" ]; then
        pg_ctl -D "$dir/pg" -m fast -w stop >/dev/null || true
    fi
    for name in redis rediss; do
        if [ -f "$dir/$name.pid" ]; then
            kill "$(cat "$dir/$name.pid")" 2>/dev/null || true
        fi
    done
}

certificates() {
    [ -f "$dir/server.crt" ] && return
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=velt-test-ca \
        -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" \
        -keyout "$dir/ca.key" -out "$dir/ca.crt" 2>/dev/null
    openssl req -newkey rsa:2048 -nodes -subj /CN=localhost \
        -keyout "$dir/server.key" -out "$dir/server.csr" 2>/dev/null
    printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\n' >"$dir/san.ext"
    openssl x509 -req -in "$dir/server.csr" -CA "$dir/ca.crt" -CAkey "$dir/ca.key" -CAcreateserial \
        -days 3650 -extfile "$dir/san.ext" -out "$dir/server.crt" 2>/dev/null
}

start() {
    mkdir -p "$dir"
    stop
    certificates
    if [ ! -d "$dir/pg" ]; then
        printf 'velt' >"$dir/pg-password"
        initdb -D "$dir/pg" -U postgres --pwfile="$dir/pg-password" -A scram-sha-256 -E UTF8 \
            --locale=C >"$dir/initdb.log"
    fi
    # No Unix socket: its path would be too long for a deep checkout.
    pg_ctl -D "$dir/pg" -l "$dir/pg.log" -w \
        -o "-p $pg_port -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" start >/dev/null
    export PGPASSWORD=velt
    if ! psql -h 127.0.0.1 -p "$pg_port" -U postgres -tAc \
        "SELECT 1 FROM pg_database WHERE datname = 'velt_test'" | grep -q 1; then
        psql -h 127.0.0.1 -p "$pg_port" -U postgres -qc "CREATE DATABASE velt_test"
    fi
    redis-server --port "$redis_port" --bind 127.0.0.1 --save "" --daemonize yes \
        --dir "$dir" --pidfile "$dir/redis.pid" --logfile "$dir/redis.log" >/dev/null
    redis-server --port 0 --tls-port "$rediss_port" --bind 127.0.0.1 --save "" --daemonize yes \
        --dir "$dir" --pidfile "$dir/rediss.pid" --logfile "$dir/rediss.log" \
        --tls-cert-file "$dir/server.crt" --tls-key-file "$dir/server.key" \
        --tls-ca-cert-file "$dir/ca.crt" --tls-auth-clients no >/dev/null
    {
        echo "export VELT_TEST_PG_URL=postgres://postgres:velt@127.0.0.1:$pg_port/velt_test"
        echo "export VELT_TEST_REDIS_URL=redis://127.0.0.1:$redis_port"
        echo "export VELT_TEST_REDISS_URL=rediss://localhost:$rediss_port"
        echo "export VELT_TEST_REDISS_CA='$dir/ca.crt'"
    } >"$dir/env.sh"
    echo "started; source target/services/env.sh"
}

case "${1:-}" in
    start) start ;;
    stop) stop ;;
    *)
        echo "usage: scripts/services.sh start|stop" >&2
        exit 2
        ;;
esac
