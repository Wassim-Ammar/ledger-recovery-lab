#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
export PATH="$(pg_config --bindir):$PATH"
# Ignore inherited connection settings and use two isolated Unix socket paths.
unset PGHOST PGHOSTADDR PGSERVICE PGSERVICEFILE PGDATABASE PGUSER PGOPTIONS PGPASSWORD PGPASSFILE PGPORT
export LC_ALL=C
mkdir -p runs
out=$(mktemp -d runs/drill.XXXXXXXX)
tmp=$(mktemp -d /tmp/ledger.XXXXXXXX)
echo "Writing evidence to $out"
cleanup() {
  for site in primary recovery; do
    if [[ -f "$tmp/$site/postmaster.pid" ]]; then
      pg_ctl -D "$tmp/$site" -m fast -w stop >/dev/null || return 1
    fi
  done
  if [[ $tmp == /tmp/ledger.???????? ]]; then rm -rf -- "$tmp"; fi
}
trap cleanup EXIT
for site in primary recovery; do
  initdb -D "$tmp/$site" --auth-local=peer --auth-host=reject --encoding=UTF8 --locale=C >/dev/null
  pg_ctl -D "$tmp/$site" -l "$tmp/$site.log" \
    -o "-c listen_addresses='' -c unix_socket_directories=$tmp/$site -c jit=off -c max_parallel_workers_per_gather=0" \
    -w start >/dev/null || { cat "$tmp/$site.log" >&2; exit 1; }
done
source_db() { psql -XqAt -v ON_ERROR_STOP=1 -h "$tmp/primary" -d postgres "$@"; }
target_db() { psql -XqAt -v ON_ERROR_STOP=1 -h "$tmp/recovery" -d postgres "$@"; }
export_rows='COPY (SELECT * FROM trades ORDER BY trade_id) TO STDOUT WITH CSV'
source_db -f sql/seed.sql
source_db -c "SHOW server_version" > "$out/version.txt"
query=$(cat sql/settlement.sql)
for stage in before after; do
  if [[ $stage == after ]]; then
    source_db -f sql/index.sql
    source_db -c "SELECT pg_relation_size('pending_by_book_date')" > "$out/index-bytes.txt"
  fi
  source_db -c "$query" > "$out/$stage.rows"
  for n in {1..5}; do
    source_db -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $query" > "$out/$stage-$n.json"
  done
done
cmp "$out/before.rows" "$out/after.rows"
test -s "$out/after.rows"
pg_dump -h "$tmp/primary" -d postgres -Fc -f "$tmp/base.dump"
source_db -c 'INSERT INTO trades SELECT * FROM batch(250001, 251000)'
source_db -c 'COPY (SELECT * FROM trades WHERE trade_id > 250000 ORDER BY trade_id) TO STDOUT WITH CSV' > "$tmp/journal.csv"
source_db -c "$export_rows" > "$tmp/expected.csv"
# Stop the source. Recovery can only use the archive and journal.
pg_ctl -D "$tmp/primary" -m fast -w stop >/dev/null
start=$(date +%s%N)
pg_restore --exit-on-error --single-transaction -h "$tmp/recovery" -d postgres "$tmp/base.dump"
target_db -c 'SELECT count(*) FROM trades' > "$out/restored.txt"
test "$(cat "$out/restored.txt")" = 250000
replay() { target_db -f sql/replay.sql < "$1"; }
verify() {
  target_db -c "$export_rows" > "$tmp/actual.csv" || return 2
  cmp -s "$tmp/expected.csv" "$tmp/actual.csv"
}
replay "$tmp/journal.csv"
verify
echo "$(( ($(date +%s%N) - start) / 1000000 ))" > "$out/recovery-ms.txt"
target_db -c 'SELECT count(*) FROM trades' > "$out/final.txt"
# Exercise retry, conflicting duplicate, missing row and silent value drift.
replay "$tmp/journal.csv"
verify
awk -F, 'BEGIN{OFS=","} NR==1{$5++} {print}' "$tmp/journal.csv" > "$tmp/conflict.csv"
if replay "$tmp/conflict.csv" 2>"$tmp/replay-error"; then exit 1; fi
grep -q 'Conflicting payload' "$tmp/replay-error"
verify
expect_mismatch() {
  if verify; then echo "Undetected inconsistency" >&2; exit 1; else test "$?" -eq 1; fi
}
target_db -c 'DELETE FROM trades WHERE trade_id=250500'
expect_mismatch
replay "$tmp/journal.csv"
verify
target_db -c 'UPDATE trades SET cents=cents+1 WHERE trade_id=42'
expect_mismatch
target_db -c 'UPDATE trades SET cents=cents-1 WHERE trade_id=42'
verify
echo 'retry conflict gap drift' > "$out/checks.txt"
python3 report.py "$out"
