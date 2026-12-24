# Populate DB and Compare - Inferences

## Estimate vs Actual

||estimate|actual|
|-|-------|------|
|relation_size|12 MB|12 MB|
|pages|1539|1539 (COPY: 1552)|

- the data has no NULLs, so there is no null bitmap: the tuple header is 23 B, rounded up to 24 B
- tuple = 24 B header + 82 B of column data + 7-14 B of alignment padding between columns (depends on the column order) = 120 B after MAXALIGN
- 24 + 65 x (120 + 4) = 8084 <= 8192, so 65 rows fit on a page. a 66th row would need 24 + 66 x 124 = 8208 bytes, which doesn't fit
- 100,000 / 65 = 1538.5, so 1539 pages x 8 KB = ~12 MB

`ckpt_req=0` => no WAL-driven checkpoint was triggered, so the WAL didn't come close to `max_wal_size` for any of the methods.

### Questions
1. Why does COPY result in 1552 pages when all other methods have 1539 pages ?

2. For method 1, shouldn't shared_blks_read be >1 ? After a checkpoint, page that was being written to can be loaded again if it has free space right ?

- the timed checkpoint only flushes the dirty buffers to the disk, not evict them. hence the page being written is still present in the shared buffers even after the checkpoint is performed. no eviction took place - neither by checkpoint nor by clock-sweep algorithm as `shared_buffers` is 128 MB and the relation is 12 MB - it easily fits in

## Methods per Metric Comparison

## stmt_calls | writes | fsyncs

| metric | row-by-row ON | row-by-row OFF | batched commits | multi-row insert | copy |
|--------|---------------|----------------|-----------------|------------------|------|
| stmt_calls | 100000 | 100000 | 100000 | 34 | 1 |
| writes | 100013 | 1 | 96 | 2 | 1593 |
| fsyncs | 100003 | 1 | 94 | 2 | 2 |
| xact_commits | 100004 | 9 | 93 | 3 | 3 |

- `writes` and `fsyncs` come from `pg_stat_io` (`object='wal'`, `backend_type='client backend'`), so they only count what the client backend did itself, not what walwriter wrote
- methods 1, 2, 3 all executed 100_000 statements, i.e., 100_000 INSERT commands. Then 100k round trips were done between client and server
- since batch size was 3000 for multi-row insert, 100,000 / 3000 = 33.3, so 34 statement calls of the type INSERT INTO VALUES were made, each inserting 3000 rows
- COPY is a single statement, hence a single statement call
- for 100k inserts:
    - method 1: each INSERT statement is its own transaction, so ~100k commits, each with its own WAL write + fsync. the ~13 extra writes and ~3 extra fsyncs aren't explained by these metrics.
    - method 2: autocommit is OFF, so all 100k INSERT statements are a single transaction - a single write and fsync at the COMMIT. on these counters method 2 looks best, but that only means the client backend did the least WAL I/O itself - walwriter's share isn't counted
    - method 3: the INSERT statement was executed 100k times, but with a batch size of 1000 there were ~100 transactions, so ~100 writes, fsyncs and commits
- method 4: 34 inserts in one transaction gave 2 writes and 2 fsyncs. the commit record is part of the same WAL stream and goes out with the commit flush, so it doesn't need a write of its own. the second flush is possibly from the 21 MB of WAL crossing a 16 MB WAL segment boundary (segments are 16 MB by default)

### Questions
1. method 3 - batched commits - had 100 transactions executed - but the `writes`, `fsyncs` and `xact_commits` fall short of 100. Why ?
- Earlier when the "before" and "after" snapshots were captures - part of which was calling pg_stat_force_next_flush() and then reading the stat views - they were being read in the same open transaction. Hence the old values were still being read since pg_stat_force_next_flush() reflects after the current transaction ends.
- Fix (done): Explicitly commit right after pg_stat_force_next_flush() before the stats/system views are read.

2. for method 5, what does the 1593 writes for single COPY command indicate ? We are collecting writes from `pg_stat_io` for `object='wal' and backend_type='client backend'`. Which means that the client/application had to evict dirty WAL buffers to write to OS cache 1593 times itself. Does that mean walwriter was not able to keep up with the rate ?

- COPY generates 16.7 MB of WAL in ~1.1 s (~15 MB/s) through 4 MB of `wal_buffers`
- when there is no room in the WAL buffers for a new record, the backend inserting it has to write out the filled buffers itself (`XLogInsertRecord` -> `XLogWrite`). each of these writes is counted against the client backend
- 16.7 MB / 1593 writes = ~10.7 KB per write, i.e. 1-2 WAL pages at a time. these are not full 4 MB buffer flushes and not tiny record appends
- walwriter only wakes every `wal_writer_delay` (200 ms by default), so it gets ~5 wakeups during the ~1.1 s run. on average that is ~3 MB of WAL per wakeup, which is under the 4 MB of buffers, so the average rate alone doesn't explain the writes. WAL isn't produced evenly - whenever the buffers fill up between two wakeups, the backend has to write them out itself
- `pg_stat_wal.wal_buffers_full` counts exactly these "buffers were full" events, but wasn't included in the metrics captured
- of the 2 fsyncs, one is the commit flush. the other is possibly the WAL segment boundary again (16.7 MB is more than one 16 MB segment)

3. Let's take method 2 for example. WAL buffers are 4 MB. The WAL generated is 21 MB. But write is only 1 - flush forced by the client. Does this mean wal writer was clearing it up in the background since we only calculated client forced writes and fsyncs ?

- method 2 generates 21 MB of WAL in a single transaction over 6.66 s of wall-clock time, i.e. ~3 MB/s (COPY: ~15 MB/s)
- walwriter wakes up every 200 ms, so ~33 times in that window. at ~3 MB/s that is enough to keep the 4 MB buffers drained, so the backend never had to write them out itself. walwriter's own writes are not part of the client backend's counters
- at the single COMMIT, the client backend flushes all WAL up to its commit record - that is the 1 write + 1 fsync

4. For `xact_commits`, SELECT queries executed as a part of before and after snapshots are included as well. the baseline is 3 for methods 4 and 5 but 9 for method 2. Why ? 

## time_sec | total_exec_time_sec | write_time_sec | fsync_time_sec

| metric | row-by-row ON | row-by-row OFF | batched commits | multi-row insert | copy |
|--------|---------------|----------------|-----------------|------------------|------|
| stmt_calls | 100000 | 100000 | 100000 | 34 | 1 |
| total_exec_time_sec | 11.48 | 1.67 | 1.56 | 1.14 | 1.11 |
| write_time_sec | 1.763 | 0.0 | 0.008 | 0.0 | 0.005 |
| fsync_time_sec | 385.216 | 0.008 | 0.493 | 0.009 | 0.009 |
| time_sec | 435.978 | 6.66 | 6.768 | 3.866 | 1.12 |

- method 1 takes the maximum amount of time and method 5 the least
- method 1 - committing row-by-row where each insert counts as a transaction - takes around 7.3 mins to finish executing i.e., 100k of insertions + 100k of round trips + 100k of commit flushes
- an fsync costs about 4-5 ms in every method (3.85 ms in method 1, 5.2 ms in method 3, 4.5 ms in methods 4 and 5). method 1 simply pays it 100,000 times
- methods 2 and 3 took nearly the same amount of time to finish
    - method 3 spent ~0.5 s more in fsyncing than method 2
    - both took nearly the same time to execute (each INSERT statement has to be executed regardless of the transaction boundaries in method 3)
    - rather than I/O, majority of the time was taken in round trips for both
- the wall-clock time per statement on an average is (wall clock time/stmt_calls):
    - method 1 ≈ 4.4 ms
    - method 2 ≈ 66.6 µs
    - method 3 ≈ 67.7 µs
    - method 4 ≈ 113.7 ms
    - method 5 = 1.12 s
- method 4 took more time because the executor still inserts its rows one at a time, and each of its 34 statements carries 3000 rows of SQL text that has to be built, sent and parsed. exec time doesn't include parsing, and the time spent on it hasn't been measured separately
- total_exec_time is measured differently for INSERT and COPY: for INSERT it is executor time only (parsing and planning are not in it), for COPY it is the whole command, including reading the input. also, the WAL writes a backend does during methods 2-5 happen inside exec time, so write time overlaps with it and the percentages below are not meant to add up to 100%
- Out of 435.978s, method 1 spent:
    - 2.6% of the time executing the statements
    - 88.8% writing + fsyncing WAL from wal buffers to OS cache to the disk (88.4% is fsync alone)
    - remaining 37.5s (8.6%) is spent on client side processing and server overhead
- Out of 6.66s, method 2 spent:
    - 25% of the time executing the statements
    - 0.12% of the time fsyncing
- Out of 6.768s, method 3 spent:
    - 23% executing the statements in batches
    - 0.12% writing wal from buffers to OS page cache
    - 7.3% fsyncing to pg_wal
- Out of 3.866s, method 4 spent:
    - ~30% executing the multi row insert statements 34 times
    - 0.23% fsyncing
    - remaining ~2.7s might have been spent on parsing, analyzing, planning, server overhead and client side processing
- Out of 1.12s, method 5 spent:
    - 99.1% streaming the data into the table
    - 1.25% writing and fsyncing wal into OS cache and then pg_wal on disk (this happens inside the 99.1%)

- Method 1's fsync time (385s) is ~48,000x Method 2's fsync time (0.008s) because it fsyncs 100,000 times instead of once. going from 100k transactions to 1 made the load ~65x faster. so transaction boundary placement is the dominant performance factor for write-heavy workloads - more than WAL volume. the trade-off: with one big transaction a crash throws away the whole load (what was committed is still durable)

=> Method 1 spent majority of time fsyncing
=> Both methods 2 and 3 took about the same time to execute the statements
=> Methods 2, 4 and 5 all took nearly the same amount of time to fsync wal to the disk
=> Method 5 took the least amount of time to execute

> Method 1 took nearly 389 times more time to finish than Method 5

### Questions
1. Why is `write_time_sec=0.0` for methods 2 and 4 ?
- Earlier when the "before" and "after" snapshots were captures - part of which was calling pg_stat_force_next_flush() and then reading the stat views - they were being read in the same open transaction. Hence the old values were still being read since pg_stat_force_next_flush() reflects after the current transaction ends.
- Fix (done): Explicitly commit right after pg_stat_force_next_flush() before the stats/system views are read.

## shared_blks_dirtied

```sql
SELECT c.relname, b.relfilenode, relforknumber, relblocknumber FROM 
pg_buffercache b JOIN pg_class c
ON b.relfilenode = c.relfilenode
WHERE isdirty='true';
```

this is the number of buffers that are dirty at the time of the snapshot, not the `shared_blks_dirtied` counter from `pg_stat_statements`. it includes every fork of a relation (main, free space map, visibility map) - so it can't be compared 1:1 with the page count. a checkpoint also cleans buffers, so method 1's number is what was left dirty after its checkpoint.

- Common across all methods :
    - vendor_lookup = 1
    - ratecode_lookup = 1
    - payment_type_lookup = 1
    - taxi_zones_lookup = 3
    - trips_trip_id_seq = 1
    - trips_pkey = 276

- Row-by-Row (autocommit ON): total = 1832
    - trips = 1549

- Row-by-Row (autocommit OFF) | Batched Commits | Multi-row INSERT: total = 1823
    - trips = 1540

- COPY: total = 1825
    - trips = 1542

- method 1 has 9 more dirty buffers than the others. trips_pkey is the same in every method, so the extra ones are in `trips` itself - reason is unclear
- COPY has 1552 pages but only 1542 dirty `trips` buffers. that is in the direction of pre-added pages never being written to, but it doesn't match exactly (13 extra pages vs ~10 not dirty) - the count also includes the other forks, and the pre-added pages are entered into the free space map, which probably dirties some of its buffers too

## wal_records | wal_bytes | wal_fpi

| metric | row-by-row ON | row-by-row OFF | batched commits | multi-row insert | copy |
|--------|---------------|----------------|-----------------|------------------|------|
| wal_records | 797764 | 203583 | 197645 | 203605 | 105307 |
| wal_bytes | 49.8 MB | 21 MB | 19.8 MB | 21 MB | 16.7 MB |
| wal_fpi | 22 | 8 | 12 | 12 | 14 |
| ckpt_timed | 1 | 0 | 0 | 0 | 0 |
| records / row | 7.98 | 2.04 | 1.98 | 2.04 | 1.05 |

- method 1 took 7.3 mins to finish and `checkpoint_timeout = 5min`. So a timed checkpoint was triggered during the run. FPI are written when the first modification to a page is made after the last checkpoint
- the first insert on a brand new heap page is logged in a way that lets redo rebuild the whole page, so new heap pages don't need an FPI. the FPIs most likely come from pages that already existed - btree, sequence and lookup table pages
- method 2 generated 21 MB of WAL. 21 MB through a 4 MB `wal_buffers` means the buffers were written out several times, mostly not by the client backend
- COPY generated the least amount of WAL (16.7 MB vs 21 MB)
    - `heap_insert()` (methods 1 to 4) writes one heap WAL record per row. `heap_multi_insert()` (COPY) writes one record per page, covering all the tuples that fit on it
    - that is ~100,000 heap records vs ~1,500 for COPY (plus about one extra per flush). ~98,000 fewer records saving 4.3 MB is roughly 45 B per record
    - what is left after taking out the heap records is about the same in both (~103.6k records) - presumably the per-row index and other records
    - COPY's records are bigger on average (~160 B vs ~105 B) because each one carries many tuples. it isn't FPIs: 14 FPIs are only ~112 KB, under 1% of 16.7 MB
- method 1 generated 2.4x the WAL of method 2: ~5.9 more records per row. one of them is the commit record of that row's transaction; the other ~5 are not explained by these metrics. per-row index inserts happen in every method, so they don't explain the gap
- batched commits (19.8 MB) vs multi-row insert (21 MB): batched commits' own `wal_records` varied by 8,694 between rounds, more than the 5,960 gap between the two, so the gap isn't meaningful

### Questions
1. Why is COPY faster than Multi-row insert ?
- Multi-row insert took 3.87s and COPY took 1.12s
- Multi-row insert batches 3000 rows in a single statement and COPY uses `heap_multi_insert` which flushes in 1000-tuple batches, so shouldn't method 4 be faster than method 5 ?
- the 3000 rows are only batched in the SQL text. inside the server the executor still inserts every row one at a time (no `BulkInsertState`, one heap WAL record per row). COPY collects rows and flushes them after 1000 tuples or ~64 KB of input, inserting them a page at a time
- the exec times look the same (1.14s vs 1.11s) but they are measured differently: for INSERT, `pg_stat_statements` counts only the executor time (parsing and planning are not in it), while for COPY it counts the whole command, including reading the input. so ~2.7s of method 4's 3.87s is outside its exec time
- COPY still converts and inserts every row (and updates the index). what it saves is the per-statement SQL parsing/planning and the per-row heap insert

2. Does the checkpoint alone explain the FPI counts for each method ?

- method 1 (22): the checkpoint in the middle of the run means pages that were already touched get a full page image again on their next change
- methods 2-5 (8, 12, 12, 14): no checkpoint ran during these. their FPIs are for pages first modified since the last checkpoint before the run, and which pages (btree, sequence, lookup tables) depends on how each method inserts, so the counts differ a little. nothing was evicted, so evictions play no part