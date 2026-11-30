## Table Of Contents:
0. [Overview](#overview)
1. [Ingestion](#phase-0)

---

## Overview

***Dataset*** = NYC Taxi dataset [Yellow Taxi 2025-26] = yellow_tripdata_2025-06.parquet  
***Link*** = https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page  
***Data Dictionary*** = data_dictionary_trip_records_yellow.pdf

***About the dataset***  
Yellow and green taxi trip records include fields capturing pickup and drop-off dates/times, pickup and drop-off locations (Taxi Zone Lookup), trip distances, itemized fares, rate types, payment types, and driver-reported passenger counts.  
For-Hire Vehicle ("FHV") trip records include fields capturing the dispatching base license number and the pickup date, time, and taxi zone location ID.  
All raw trip data is stored in Parquet file type.  
Parquet is the industry standard for working with big data. Using Parquet format
results in reduced file sizes and increased speeds.  

---
## INGESTION
---
## Phase 0: 

| # | LAB | OBJECTIVE | LINK |
|---|---|---|---|
| 1 | **Understand the Metrics** | Insert 100 rows and observe Fsyncs, Writes, Commits, Exec time, etc. and WAL breakdown | <br>[IN-01 Observations](./phase-0/IN-01/observations.md)<br>[IN-01 Inferences](./phase-0/IN-01/inferences.md) |
| 2 | **Compare 5 Insertion Methods** | Compare Row-by-Row (autocommit ON), Row-by-Row (autocommit OFF), Batched Commits, Multi-row INSERT and COPY | <br>[IN-02 Observations](./phase-0/IN-02/observations.md)<br>[IN-02 Inferences](./phase-0/IN-02/inferences.md) |
| 3 |  |  | [IN-03](./) |

---
## WRITE PATHS (checkpointer, WAL, bgwriter, backends)
---

## Phase 1 (Checkpointing and Pacing): 

| # | LAB | OBJECTIVE | LINK |
|---|---|---|---|
| 1 | **Idle Server** | Check the settings, log location, log format of an idle checkpoint | [WP-01](./phase-1/WP-01.md) |
| 2 | **Manual Checkpoint with Dirty Pages** | Observe :<br>- dirty buffers accumulate in shmem<br>- checkpoint flush them to disk<br>- REDO point advance in control file | [WP-02](./phase-1/WP-02.md) |
| 3 | **Timed Checkpoint** | Compare an immediate checkpoint with a paced (timed) one. Read write, sync and total in the log | [WP-03](./phase-1/WP-03.md) |

## Phase 2 (WAL Mechanics)

| # | LAB | OBJECTIVE | LINK |
|---|---|---|---|
| 1 | **WAL segment lifecycle** | Watch segments with `pg_ls_waldir()`. See recycle vs remove after checkpoints, what `min_wal_size`/`max_wal_size` do, and what pins old WAL (REDO point, failing archive, slots). Decode a segment with `pg_waldump`: record sizes, page padding. In `pg_stat_io` look at the `wal` rows: which backend type writes and syncs WAL | [WP-04](./phase-2/WP-04.md) |
| 2 | **Timed vs WAL-triggered checkpoints** | Set a small `max_wal_size`, write until the "checkpoints are occurring too frequently" warning appears. Compare `num_timed`, `num_requested` and `num_done` in `pg_stat_checkpointer`. Check whether WAL-forced checkpoints are still paced | [WP-05](./phase-2/WP-05.md) |
| 3 | **Load taxi data** | Observe bulk-load WAL volume (`pg_stat_wal.wal_bytes`) and the bulkwrite ring buffer in `pg_stat_io`. Look at who wrote the WAL (`wal` rows) | [WP-06](./phase-2/WP-06.md) |
