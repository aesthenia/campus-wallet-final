# Live defense demo: transfer -> idempotent retry -> receipt -> backup ->
# worker crash + recovery -> DB node failure + recovery -> redeploy.
# Each step prints what it does, runs, then waits for Enter.
# Run from the project folder:  powershell -ExecutionPolicy Bypass -File scripts\demo.ps1

. "$PSScriptRoot\lib.ps1"
Start-Log 'demo_run.log'
$s = Get-Date -Format 'HHmmss'

function Pause-Step([string]$next) {
    Write-Host ""
    Read-Host "Enter -> $next" | Out-Null
}
function Balances {
    Sql "SELECT owner_name, balance FROM accounts WHERE account_id IN ('$a','$b') ORDER BY owner_name;" | Out-Null
}

Say '0. Stack check: 3 database nodes, API healthy'
Wait-Nodes 3 | Out-Null
Wait-Healthy | Out-Null
Run 'docker compose --profile cluster ps --format "table {{.Service}}\t{{.Status}}"' | Out-Null
Pause-Step '1. Atomic transfer'

Say '1. Two accounts and a transfer of 10.00 (one transaction, DEBIT + CREDIT)'
$a = (Call POST '/accounts' @{ owner_name = "Demo-A-$s"; initial_balance = '500.00' }).Body.account_id
$b = (Call POST '/accounts' @{ owner_name = "Demo-B-$s"; initial_balance = '50.00' }).Body.account_id
$key = "demo-$s"
$t = Call POST '/transfers' @{ from_account = $a; to_account = $b; amount = '10.00' } $key
Call GET "/ledger/$($t.Body.transfer_id)" | Out-Null
Balances
Pause-Step '2. Same Idempotency-Key again'

Say "2. Repeat the transfer with the same Idempotency-Key ($key)"
$t2 = Call POST '/transfers' @{ from_account = $a; to_account = $b; amount = '10.00' } $key
Log "first:  HTTP $($t.Status)  transfer_id $($t.Body.transfer_id)"
Log "second: HTTP $($t2.Status)  transfer_id $($t2.Body.transfer_id)"
Balances
Pause-Step '3. Receipt and its backup'

Say '3. Receipt: catalogue entry, original vs backup hash'
$r = $t.Body.receipt.file_id
for ($i = 0; $i -lt 15; $i++) {
    $f = (Call GET "/files/$r").Body
    if ($f.file.status -eq 'BACKED_UP') { break }
    Start-Sleep 2
}
$o1 = Join-Path $Ev "demo-receipt-original.json"
$o2 = Join-Path $Ev "demo-receipt-backup.json"
& curl.exe -s "$Api/files/$r/download/original" -o $o1
& curl.exe -s "$Api/files/$r/download/backup" -o $o2
Log ("original " + (Get-FileHash $o1).Hash.ToLower())
Log ("backup   " + (Get-FileHash $o2).Hash.ToLower())
Log (Get-Content $o1 -Raw)
Pause-Step '4. Worker crash and lease recovery'

Say '4. Kill worker-1 mid-job; worker-2 reclaims the job after the 15 s lease'
& powershell -ExecutionPolicy Bypass -File "$PSScriptRoot\b5_lease.ps1"
Pause-Step '5. Stop the database node that leads the accounts tablet'

Say '5. DB node failure: stop the accounts leader, leadership moves, transfers continue'
$leader = LeaderNode 'accounts'
if (-not $leader) { $leader = 'yb2' }
if ($leader -eq 'yb1') { $script:SqlNode = 'yb2' }
Log "accounts leader: $leader -> stopping it"
Run "docker compose --profile cluster stop $leader" | Out-Null
Start-Sleep 5
Leaders 'accounts' | Out-Null
Call POST '/transfers' @{ from_account = $a; to_account = $b; amount = '1.00' } "demo-down-$s" | Out-Null
Balances
Pause-Step "start $leader again"
Run "docker compose --profile cluster start $leader" | Out-Null
Wait-Nodes 3 | Out-Null
$script:SqlNode = 'yb1'
Pause-Step '6. Redeploy (down / up) and check the data'

Say '6. Redeploy: balances before'
Balances
Run 'docker compose --profile cluster down' | Out-Null
Run 'docker compose --profile cluster up -d' | Out-Null
Wait-Nodes 3 | Out-Null
Wait-Healthy | Out-Null
Say '6. Balances after redeploy (must be the same)'
Balances
SqlFile 'scripts\sql\ledger_check.sql' | Out-Null

Write-Host "`nDemo finished. Log: $Log" -ForegroundColor Green
