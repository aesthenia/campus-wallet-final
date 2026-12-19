# Work log

| Date | Work |
|---|---|
| 2026-12-07 | Set up the repository from the lab reference code (Part C), Compose stack with MinIO, yb1, API and backup-worker-1 |
| 2026-12-07 | Fixed YugabyteDB restart loop: named volume owned by root, yugabyted runs as non-root; added `user: root` |
| 2026-12-07 | Endterm run CWFB-UMIROV-RUN01: upload, verified backup, loss, restore, integration test passed; tagged `endterm` |
| 2026-12-10 | Endterm pre-defense demo; recreated the bucket after the MinIO volume was reset |
| 2026-12-14 | Planned Part B (docs/final-plan.md), added SQL checks for cluster, lease and reconciliation, multi-host DATABASE_URL in .env.example |
| 2026-12-19 | Transfers: replay with the same Idempotency-Key now returns 200; serialization conflicts are retried so the last-balance race ends in 409, not 500. Added race_test.py and final_steps.ps1 for B1-B4 and B7 |
| 2026-12-19 | Ran B1-B4 and B7 on the 3-node cluster: transfer, idempotent retry (200, same id), race 201/409 with balance 20.00, receipt hashes match, ledger check 0 rows, 6 tests passed. Added scripts for B5 lease recovery, B6 Raft failures and B9 load |
| 2026-12-19 | B5: worker-1 killed mid-job, worker-2 reclaimed after the 15 s lease (attempts 2, VERIFIED) |
| 2026-12-19 | B6: first run hung during recovery (scripts had no query timeouts); fixed timeouts, stop the actual tablet leader, recovery fallback. Rerun: leaders moved yb2 -> yb3/yb1, majority loss gave 503/500, recovery in ~10 s, totals unchanged |
| 2026-12-19 | load_transfers.py now counts timeouts instead of crashing; B9 at 1/5/10 clients, 0 errors; added B8 deploy script |
| 2026-12-19 | B8: first deploy checked out the wrong ref (PowerShell variable names are case-insensitive: $tag overwrote $Tag); fixed and redeployed from final-release (3df1434): 7 services, smoke tests, restore hashes match, data unchanged after down/up |
