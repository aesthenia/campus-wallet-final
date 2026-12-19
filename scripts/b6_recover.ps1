# Bring the cluster back after an interrupted failure test and show its state.
# Run: powershell -ExecutionPolicy Bypass -File scripts\b6_recover.ps1

. "$PSScriptRoot\lib.ps1"
Start-Log 'b6_recover_run.log'
Say 'Container state'
Run 'docker compose --profile cluster ps -a' | Out-Null
Run 'docker compose --profile cluster logs --tail=20 yb2' | Out-Null
Run 'docker compose --profile cluster logs --tail=20 yb3' | Out-Null
Say 'Start every database node'
Run 'docker compose --profile cluster up -d yb1 yb2 yb3' | Out-Null
if (-not (Wait-Nodes 3 300)) {
    Say 'Not all nodes back: restart all three database nodes'
    Run 'docker compose --profile cluster restart yb1 yb2 yb3' | Out-Null
    Wait-Nodes 3 600 | Out-Null
}
Say 'Restart api and workers so they open fresh connections'
Run 'docker compose --profile cluster restart api backup-worker-1 backup-worker-2' | Out-Null
Wait-Healthy 300 | Out-Null
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null
SqlFile 'scripts\sql\reconcile_totals.sql' | Out-Null
SqlFile 'scripts\sql\ledger_check.sql' | Out-Null
Run 'docker compose --profile cluster ps' | Out-Null
Write-Host "`nDone. Evidence: $Log" -ForegroundColor Green
