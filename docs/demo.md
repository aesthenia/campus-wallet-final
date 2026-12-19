# Live demo

## Before the defense (10-15 min early)

```powershell
cd D:\campus-wallet-deploy; docker compose --profile cluster down   # only if the B8 stack still runs
cd D:\campus-wallet-backup\campus-wallet-backup
docker compose --profile cluster up -d
```

Open: PowerShell in the project folder, MinIO console http://localhost:9001,
VS Code with `app/main.py` and `app/worker.py`, the slides.

## Run

```powershell
powershell -ExecutionPolicy Bypass -File scripts\demo.ps1
```

The script runs one step, then waits for Enter.

| Step | What it shows | What to say | Code to point at |
|---|---|---|---|
| 1 | Transfer 10.00, ledger, balances | One transaction: balance check, two updates, transfer, DEBIT + CREDIT. All or nothing. | `main.py` `_transfer_once` |
| 2 | Same key again: HTTP 200, same transfer_id | `UNIQUE(run_id, idempotency_key)`; a replay returns the stored transfer. | `main.py` first `SELECT` in `_transfer_once` |
| 3 | Receipt hashes equal, receipt JSON | Built only from committed data, sorted keys: same input, same bytes. Show `originals/` and `backups/` in MinIO. | `worker.py` `generate_one_receipt` |
| 4 | Job: worker-1, killed, worker-2, attempts 2, VERIFIED | 15 s lease; expired lease lets another worker claim it; finish only `WHERE worker_id = me`. | `worker.py` `claim_job` |
| 5 | Leader of `accounts` moves, transfer still works | RF3: every tablet needs 2 of 3 replicas; the remaining two elect a new leader. Two nodes down: see the slide. | slide "One node down: works" |
| 6 | Balances equal before and after down/up | Named Docker volumes keep the data; ledger check 0 rows. | `docker-compose.yml` volumes |

If a step fails live: show the same step in `evidence/CWFB-UMIROV-RUN01/final/` and on the slides.
