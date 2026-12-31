# Ledger Recovery Lab

A settlement report is slow. Later, a site outage leaves the recovery database 1,000 trades behind. Can the support team restore the missing trades and prove the amounts are correct before reopening the desk?

This PostgreSQL exercise runs two checks on the same synthetic ledger. It compares a reporting query before and after indexing, then stops the source cluster and rebuilds the ledger from a logical backup and a separate batch of new trades.

## Run locally

Use a non-root Linux account with Bash, GNU coreutils, Python 3.10+ and PostgreSQL server and client utilities. The lab was tested on PostgreSQL 14.25. Check that `pg_config --bindir` contains `initdb`, `pg_ctl`, `psql`, `pg_dump` and `pg_restore`. Allow about 500 MB of temporary disk space.

```bash
./drill.sh
```

The drill creates two temporary clusters with private Unix sockets and peer authentication. TCP listening is disabled. It uses explicit socket directories, stops both clusters and removes its temporary working directory on exit. Plans, timings and verification results remain under `runs/`. Any failed check returns a nonzero exit status.

[Sample report](examples/report.md) · [Baseline plan](examples/before-3.json) · [Indexed plan](examples/after-3.json)

## 1. Investigate the report

The [settlement query](sql/settlement.sql) groups pending trades for book 42 by day and currency. All amounts are integer cents. The seed contains 250,000 rows. The script warms each plan, captures five `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)` runs and compares the ordered output byte for byte.

| Metric from the sample | Baseline | With partial index |
|---|---:|---:|
| Scan | Sequential | Index only |
| Median execution time | 21.960 ms | 0.165 ms |
| Median shared block accesses | 2,090 | 4 |

The [index](sql/index.sql) starts with the book equality filter, then the date range. Including currency and cents lets this plan answer the query from the index when visibility information permits. Filtering to pending trades kept the sample index to 1,466,368 bytes. The cost is extra write work when trades enter or leave pending status.

The measurement uses the root plan's hit and read counters. Child buffers overlap their parents. A hit need not involve disk I/O. The seed is freshly vacuumed, JIT and parallel query are disabled, and the timings describe warm local reads. Test a busy ledger with ongoing updates before recommending this index to a client.

## 2. Rehearse recovery

```text
source    250,000 trades ── pg_dump ───────────────┐
          + 1,000 trades ── ordered CSV journal ───┼──── source stopped
                                                   │
target                          pg_restore ◄───────┘
                                     │
                           transactional replay
                                     │
                           ordered row comparison
```

1. Capture the baseline. Insert the next batch and export the new rows. Save an ordered reference export solely for validation.
2. Stop the primary. Restore the archive on the running recovery cluster. Assert exactly 250,000 rows.
3. [Replay the journal](sql/replay.sql) through a temporary staging table. Reject a duplicate ID whose payload differs. Ignore identical records on retries. The drill assumes a single writer during recovery.
4. Compare all 251,000 ordered records with the reference. Retry the full batch and compare again.
5. Inject a conflicting duplicate, remove a trade, then alter a single amount. Require each failure to be detected. Repair and verify between experiments.

### Recovery decision

The sample took 805 ms from starting the restore through the first successful comparison. All 1,000 post-backup trades were recovered. This timing excludes provisioning, outage detection, network transfer, application restart and traffic cutover.

For this exercise the recovery point objective is zero lost **exported** trades. A crash between commit and journal export could lose unexported data. The two clusters share a host, the journal contains inserts only and the comparison uses a precomputed reference. Real site recovery needs an independent durable record of acknowledged operations, a tested failover procedure and an agreed recovery time objective.

### Client update after a mismatch
Keep booking closed. Preserve the archive, journal and first differing trade ID. Reconcile against the independent source of record before retrying. A matching row count alone would have missed the one-cent discrepancy.
