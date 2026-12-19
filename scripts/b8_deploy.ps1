# B8: deploy the integrated system from a clean clone of the final-release tag,
# run smoke tests, redeploy (down/up) and check that wallet and catalogue data survive.
# Before running: commit everything, then  git tag -f final-release ; git push -f origin final-release
# Run from the project folder: powershell -ExecutionPolicy Bypass -File scripts\b8_deploy.ps1

param(
    [string]$Repo = 'https://github.com/aesthenia/campus-wallet-final.git',
    [string]$Tag = 'final-release',
    [string]$Target = 'D:\campus-wallet-deploy'
)
. "$PSScriptRoot\lib.ps1"
Start-Log 'b8_deploy_run.log'
$runTag = Get-Date -Format 'HHmmss'

if (Test-Path $Target) { Log "$Target already exists: delete or rename it, then run again."; exit 1 }

Say 'Stop the development stack (volumes are kept)'
Run 'docker compose --profile cluster down' | Out-Null

Say "Clean clone of $Repo at tag $Tag"
Run "git clone --quiet $Repo $Target" | Out-Null
Push-Location $Target
$co = Run "git checkout --quiet $Tag"
if ($LASTEXITCODE -ne 0 -or $co -match 'error') { Log "Tag $Tag not found on GitHub: push it first (git push -f origin $Tag)."; Pop-Location; exit 1 }
Run 'git log -1 --oneline' | Out-Null
Run 'git status --short' | Out-Null
# Real values are never in Git: the deployment gets its .env from the operator's local copy.
Copy-Item (Join-Path $ProjectRoot '.env') '.env'
Log '.env copied from the local, uncommitted file (not from Git)'
Run 'git check-ignore .env' | Out-Null

Say 'Deploy the full topology: docker compose --profile cluster up -d --build'
Run 'docker compose --profile cluster up -d --build' | Out-Null
Wait-Nodes 3 600 | Out-Null
Start-Sleep 5
docker compose exec -T api python -c "from app.storage import s3; from app.config import settings; import botocore; b=settings.s3_bucket;`ntry: s3.create_bucket(Bucket=b); print('created private bucket', b)`nexcept botocore.exceptions.ClientError as e: print('bucket:', e.response['Error']['Code'])" 2>&1 | ForEach-Object { Log $_ }
Wait-Healthy 300 | Out-Null
Run 'docker compose --profile cluster ps' | Out-Null
Run 'docker volume ls --filter name=campus-wallet-deploy' | Out-Null

Say 'Smoke test 1: health'
Call GET '/health' | Out-Null

Say 'Smoke test 2: accounts and an atomic transfer'
$a = (Call POST '/accounts' @{ owner_name = "Deploy-Alice-$runTag"; initial_balance = '500.00' }).Body.account_id
$b = (Call POST '/accounts' @{ owner_name = "Deploy-Bob-$runTag"; initial_balance = '50.00' }).Body.account_id
$t = (Call POST '/transfers' @{ from_account = $a; to_account = $b; amount = '10.00' } "deploy-$runTag").Body
Call GET "/ledger/$($t.transfer_id)" | Out-Null

Say 'Smoke test 3: receipt generated and backed up'
for ($i = 0; $i -lt 30; $i++) {
    $f = (Call GET "/files/$($t.receipt.file_id)").Body
    if ($f.file.status -eq 'BACKED_UP') { break }
    Start-Sleep 2
}

Say 'Smoke test 4: upload, verified backup, loss and restore'
$sample = Join-Path $Ev 'deploy-sample.txt'
[IO.File]::WriteAllText($sample, "Deployment smoke test for $env:RUN_ID at $(Get-Date -Format o)`n")
$up = & curl.exe -s -X POST "$Api/files?owner_name=deploy-test" -H "X-Admin-Token: $env:ADMIN_TOKEN" -F "file=@$sample"
Log $up
$fileId = ($up | ConvertFrom-Json).file_id
for ($i = 0; $i -lt 30; $i++) {
    $f = (Call GET "/files/$fileId").Body
    if ($f.file.status -eq 'BACKED_UP') { break }
    Start-Sleep 2
}
Run "docker compose exec -T api python scripts/simulate_loss.py originals/$env:RUN_ID/$fileId/deploy-sample.txt" | Out-Null
Call POST "/files/$fileId/restore" | Out-Null
$restored = Join-Path $Ev 'deploy-restored.txt'
& curl.exe -s "$Api/files/$fileId/download/restored" -o $restored
$h1 = (Get-FileHash $sample -Algorithm SHA256).Hash.ToLower()
$h2 = (Get-FileHash $restored -Algorithm SHA256).Hash.ToLower()
Log "sample   $h1"
Log "restored $h2"
Log ("Restore hashes match: " + ($h1 -eq $h2))

Say 'Before redeploy: wallet and catalogue state'
$before = Sql "SELECT (SELECT count(*) FROM accounts) AS accounts, (SELECT sum(balance) FROM accounts) AS total, (SELECT count(*) FROM transfers) AS transfers, (SELECT count(*) FROM files) AS files;"

Say 'Redeploy: down, then up again (volumes kept)'
Run 'docker compose --profile cluster down' | Out-Null
Run 'docker compose --profile cluster up -d' | Out-Null
Wait-Nodes 3 600 | Out-Null
Wait-Healthy 300 | Out-Null

Say 'After redeploy: the same data must still be there'
$after = Sql "SELECT (SELECT count(*) FROM accounts) AS accounts, (SELECT sum(balance) FROM accounts) AS total, (SELECT count(*) FROM transfers) AS transfers, (SELECT count(*) FROM files) AS files;"
Log ("Data unchanged after redeploy: " + ($before -eq $after))
Call GET "/transfers/$($t.transfer_id)" | Out-Null
Call GET "/files/$fileId" | Out-Null
Call POST '/transfers' @{ from_account = $a; to_account = $b; amount = '1.00' } "deploy-after-$runTag" | Out-Null
SqlFile (Join-Path $ProjectRoot 'scripts\sql\ledger_check.sql') | Out-Null

Say 'Deployment logs (excerpts)'
Run 'docker compose --profile cluster logs --tail=5 api backup-worker-1 backup-worker-2' | Out-Null
Pop-Location
Write-Host "`nDone. Evidence: $Log  (the deployed stack keeps running from $Target)" -ForegroundColor Green
