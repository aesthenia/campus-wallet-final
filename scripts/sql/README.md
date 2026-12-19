# SQL checks

Run any file against the cluster from the project folder (PowerShell or Git Bash):

```
Get-Content scripts/sql/reconcile_totals.sql | docker compose exec -T yb1 bin/ysqlsh -h yb1 -U yugabyte -d yugabyte
```

| File | Step | Expected |
|---|---|---|
| `cluster_members.sql` | B1, B6 | 3 rows with all nodes up |
| `backup_jobs.sql` | B5 | job moves from worker-1 to worker-2, attempts grows |
| `reconcile_totals.sql` | B7 | same total before and after each failure test |
| `ledger_check.sql` | B7 | zero rows |
