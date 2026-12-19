# B6: YugabyteDB / Raft failure experiment, with reconciliation (B7) after recovery.
#   Test 1: stop the node that leads the accounts tablet during a transfer workload
#           (one node down: RF3 keeps a majority, leadership moves to another node)
#   Test 2: stop two nodes (majority lost: writes must fail, never fake success)
#   Recovery: start them, check membership, leaders, balances and ledger.
# Run: powershell -ExecutionPolicy Bypass -File scripts\b6_raft.ps1   (about 10-20 minutes)

. "$PSScriptRoot\lib.ps1"
Start-Log 'b6_raft_run.log'
$ids = Ids
$tag = Get-Date -Format 'HHmmss'
$tables = 'accounts', 'transfers', 'ledger_entries'

Say 'Before: membership, tablet leaders, total balance'
Wait-Nodes 3 | Out-Null
Wait-Healthy | Out-Null
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null
$leader = LeaderNode 'accounts'
foreach ($t in 'transfers', 'ledger_entries') { Leaders $t | Out-Null }
SqlFile 'scripts\sql\reconcile_totals.sql' | Out-Null

# Stop the node that leads the accounts tablet, so the leader really has to move.
$victim = if ($leader) { $leader } else { 'yb2' }
if ($victim -eq 'yb1') { $script:SqlNode = 'yb2' }
Log "accounts tablet leader before Test 1: $leader -> node to stop: $victim (SQL via $SqlNode)"

Say "Test 1: workload of 100 transfers (1.00 each, 5 clients), stop $victim during it"
$job = Start-Job -ArgumentList (Get-Location).Path, $env:ADMIN_TOKEN, $ids.SENDER_ID, $ids.RECEIVER_ID -ScriptBlock {
    param($dir, $token, $sender, $receiver)
    Set-Location $dir
    cmd /c "docker compose exec -T -e API_URL=http://localhost:8000 -e ADMIN_TOKEN=$token -e SENDER_ID=$sender -e RECEIVER_ID=$receiver -e REQUEST_COUNT=100 -e CONCURRENCY=5 api python scripts/load_transfers.py 2>&1"
}
Start-Sleep 4
Run "docker compose --profile cluster stop $victim" | Out-Null
Log "$victim stopped at $(Now)"
Wait-Job $job -Timeout 900 | Out-Null
Log "Workload result with $victim stopped during the run:"
Log ((Receive-Job $job | Out-String).Trim())
Remove-Job $job -Force

Say 'Test 1: state with one node down (leaders should now be on the two remaining nodes)'
Wait-Nodes 2 180 | Out-Null
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null
foreach ($t in $tables) { Leaders $t | Out-Null }
Call GET '/health' | Out-Null
Call POST '/transfers' @{ from_account = $ids.SENDER_ID; to_account = $ids.RECEIVER_ID; amount = '1.00' } "b6-one-down-$tag" | Out-Null

Say "Recover $victim"
Run "docker compose --profile cluster start $victim" | Out-Null
Wait-Nodes 3 600 | Out-Null
Wait-Healthy | Out-Null
$script:SqlNode = 'yb1'
foreach ($t in $tables) { Leaders $t | Out-Null }

Say 'Test 2: stop yb2 and yb3 (RF3 majority lost)'
Run 'docker compose --profile cluster stop yb2 yb3' | Out-Null
Log "yb2 and yb3 stopped at $(Now)"
Start-Sleep 10
Call GET '/health' $null $null 20 | Out-Null
Call POST '/transfers' @{ from_account = $ids.SENDER_ID; to_account = $ids.RECEIVER_ID; amount = '1.00' } "b6-two-down-$tag" 30 | Out-Null
Call GET '/accounts' $null $null 30 | Out-Null

Say 'Recovery: start yb2 and yb3'
Run 'docker compose --profile cluster start yb2 yb3' | Out-Null
$ok = Wait-Nodes 3 600
if (-not $ok) {
    Say 'Cluster still incomplete: restart all three database nodes'
    Run 'docker compose --profile cluster restart yb1 yb2 yb3' | Out-Null
    Wait-Nodes 3 600 | Out-Null
}
if (-not (Wait-Healthy 600)) { Run 'docker compose --profile cluster restart api backup-worker-1 backup-worker-2' | Out-Null; Wait-Healthy 300 | Out-Null }
Call GET '/health' | Out-Null
Call POST '/transfers' @{ from_account = $ids.SENDER_ID; to_account = $ids.RECEIVER_ID; amount = '1.00' } "b6-after-recovery-$tag" | Out-Null
foreach ($t in $tables) { Leaders $t | Out-Null }
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null

Say 'B7 after the failure tests: total balance must be unchanged, ledger check must return 0 rows'
SqlFile 'scripts\sql\reconcile_totals.sql' | Out-Null
SqlFile 'scripts\sql\ledger_check.sql' | Out-Null
Write-Host "`nDone. Evidence: $Log" -ForegroundColor Green
