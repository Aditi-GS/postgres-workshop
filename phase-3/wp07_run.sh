#!/bin/sh
# usage: sh /tmp/wp07_run.sh <label>
P="psql -U postgres -d nyc_taxi -X"
echo "=== $1 ==="
if [ "$($P -Atc "SELECT count(*) FROM pg_indexes WHERE indexname = 'bgw_test_pkey'")" != "1" ]; then
  echo "STOP: bgw_test_pkey is missing"; exit 1
fi
$P -c "SELECT current_setting('bgwriter_lru_maxpages') AS bgwriter_lru_maxpages;"
$P -c "SELECT pid, query FROM pg_stat_activity WHERE backend_type = 'autovacuum worker';"
$P -c "CHECKPOINT;"
$P -c "SELECT * FROM pg_buffercache_evict_all();"
$P -c "SELECT pg_stat_reset_shared('bgwriter');"
$P -c "SELECT pg_stat_reset_shared('io');"
$P -c "SELECT clock_timestamp() AS t0, pg_current_wal_lsn() AS lsn0, n_tup_upd, n_tup_hot_upd FROM pg_stat_user_tables WHERE relname = 'bgw_test';"
pgbench -n -f /tmp/bgw.sql -c 4 -j 2 -T 60 -U postgres nyc_taxi
sleep 15
$P -c "SELECT clock_timestamp() AS t1, pg_current_wal_lsn() AS lsn1, n_tup_upd, n_tup_hot_upd FROM pg_stat_user_tables WHERE relname = 'bgw_test';"
$P -c "SELECT * FROM pg_stat_bgwriter;"
$P -c "SELECT backend_type, context, reads, writes, write_bytes, evictions, reuses, hits FROM pg_stat_io WHERE object = 'relation' AND backend_type IN ('background writer','checkpointer','client backend') AND (reads > 0 OR writes > 0 OR evictions > 0 OR hits > 0) ORDER BY backend_type, context;"
$P -c "SELECT count(*) FILTER (WHERE isdirty) AS dirty, count(*) FILTER (WHERE relfilenode IS NOT NULL) AS used FROM pg_buffercache;"