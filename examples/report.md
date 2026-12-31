# Settlement drill

PostgreSQL 14.25. Medians over five warm runs.

| Plan | Scan | Execution (ms) | Shared blocks hit + read |
|---|---|---:|---:|
| before | Seq Scan | 21.960 | 2,090 |
| after | Index Only Scan | 0.165 | 4 |

The partial index occupied 1,466,368 bytes. Both queries returned identical rows.

## Recovery

- Snapshot restored 250,000 rows.
- Replay recovered 251,000 rows in total.
- Restore, replay and ordered comparison took 805 ms on an already running target.
- Replaying twice left the data unchanged. Conflicting IDs were refused.
- Removing one trade or changing one amount by one cent failed reconciliation as expected.
