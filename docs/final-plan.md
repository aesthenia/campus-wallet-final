# Final project plan (Part B)

Endterm (Part A) is done and tagged `endterm`. The final builds on the same code.

| Step | Task | Evidence to save | Status |
|---|---|---|---|
| B1 | Start yb2, yb3; multi-host DATABASE_URL; backup-worker-2 | `yb_servers()` with 3 nodes | todo |
| B2 | Two accounts, transfer 25.00 | balances, ledger DEBIT + CREDIT, receipt BACKED_UP | todo |
| B3 | Repeat idempotency key; two concurrent 80.00 transfers from 100.00 | same transfer_id; one 201 and one 409; balance 20.00 | todo |
| B4 | Download receipt original and backup | matching SHA-256, receipt JSON | todo |
| B5 | WORKER_DELAY_SECONDS=10, stop worker-1 mid-job | job reclaimed by worker-2, attempts 2 | todo |
| B6 | Stop yb2 under load; stop yb2+yb3; recover | failure table with real timestamps and errors | todo |
| B7 | Reconciliation SQL + full pytest suite | totals unchanged, ledger check 0 rows, 6 passed | todo |
| B8 | Clean clone of the tag, `--profile cluster up -d --build`, redeploy | 7 services up, data survives down/up | todo |
| B9 | load_transfers.py at 1, 5, 10 clients x 50 requests | results table + one graph | todo |

## Deliverables

- Git tag `final-release`
- Report, 5–7 pages
- Slides, 10–12, in the order from the lab document
- 10-minute live demo + individual viva

## Notes

- The full stack needs about 8 GB free RAM; give Docker Desktop at least 6–8 GB.
- Never use `docker compose down -v`: it deletes the database and MinIO volumes.
- Every number in the report must come from my own runs, saved under `evidence/`.
