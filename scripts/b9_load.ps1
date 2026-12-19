# B9: load test at 1, 5 and 10 concurrent clients, 50 transfers of 1.00 each per level.
# Run: powershell -ExecutionPolicy Bypass -File scripts\b9_load.ps1

. "$PSScriptRoot\lib.ps1"
Start-Log 'b9_load_run.log'
$ids = Ids
Run 'docker compose --profile cluster ps' | Out-Null
$rows = @('concurrency,requests,seconds,requests_per_second,median_ms,p95_ms,errors')

foreach ($c in 1, 5, 10) {
    Say "Load level: $c concurrent client(s), 50 requests"
    $cmd = "docker compose exec -T -e API_URL=http://localhost:8000 -e ADMIN_TOKEN=$env:ADMIN_TOKEN -e SENDER_ID=$($ids.SENDER_ID) -e RECEIVER_ID=$($ids.RECEIVER_ID) -e REQUEST_COUNT=50 -e CONCURRENCY=$c api python scripts/load_transfers.py"
    Log "> load_transfers.py REQUEST_COUNT=50 CONCURRENCY=$c"
    $out = (cmd /c "$cmd 2>&1" | Out-String).Trim()
    Log $out
    $v = @{}
    foreach ($k in 'requests', 'concurrency', 'seconds', 'requests_per_second', 'median_ms', 'p95_ms', 'errors') {
        if ($out -match "'$k': ([0-9.]+)") { $v[$k] = $matches[1] }
    }
    $rows += "$($v.concurrency),$($v.requests),$($v.seconds),$($v.requests_per_second),$($v.median_ms),$($v.p95_ms),$($v.errors)"
    Start-Sleep 5
}

$rows | Set-Content "$Ev\load_results.csv"
Say 'Results (also saved to load_results.csv)'
$rows | ForEach-Object { Log $_ }
SqlFile 'scripts\sql\reconcile_totals.sql' | Out-Null
SqlFile 'scripts\sql\ledger_check.sql' | Out-Null
Write-Host "`nDone. Evidence: $Log" -ForegroundColor Green
