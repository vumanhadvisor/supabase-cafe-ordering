#!/bin/sh
# Needs Postgres 15 or newer on the PATH. Makes a database cluster in a temporary folder and removes it afterwards.
set -e
export LC_ALL=C
cd "$(dirname "$0")/.."
D=$(mktemp -d /tmp/cafe.XXXXXX)   # short on purpose: a socket path has a length limit
trap 'pg_ctl -D "$D/data" -m immediate stop >/dev/null 2>&1; rm -rf "$D"' EXIT
initdb -D "$D/data" -U postgres -A trust --locale=C -E UTF8 >/dev/null
pg_ctl -D "$D/data" -o "-k $D -c listen_addresses=''" -l "$D/log" -w start >/dev/null || { cat "$D/log"; exit 1; }
psql -h "$D" -U postgres -qtA -v ON_ERROR_STOP=1 -o /dev/null -f test/supabase-stub.sql -f schema.sql -f seed.sql -f test/test.sql
echo "all good"
