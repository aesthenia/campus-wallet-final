# Final project steps B1-B4 and B7 in one run (Windows PowerShell 5.1+).
# Run from the project folder:  powershell -ExecutionPolicy Bypass -File scripts\final_steps.ps1
# Everything printed is also saved to evidence\<RUN_ID>\final\final_run.log.
# The admin token is never written to the log.

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

# ---------- settings from .env ----------
if (-not (Test-Path .env)) { Write-Host 'Create .env first (copy .env.example)'; exit 1 }
Get-Content .env | ForEach-Object {
    if ($_ -match '^\s*([^#=]+)=(.*)$') { Set-Item "env:$($matches[1].Trim())" $matches[2].Trim() }
}
if ($env:DATABASE_URL -notmatch 'yb2') {
    Write-Host 'In .env set the three-node DATABASE_URL (see the commented line in .env.example), then run again.'
    exit 1
}

$Ev = "evidence\$env:RUN_ID\final"
New-Item -ItemType Directory -Force $Ev | Out-Null
$Log = "$Ev\final_run.log"
Set-Content $Log "Final run $env:RUN_ID started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
$Api = 'http://localhost:8000'
$Suffix = Get-Date -Format 'HHmmss'

function Say($t) { $l = "`n=== $t ==="; Write-Host $l -ForegroundColor Cyan; Add-Content $Log $l }
function Log($t) { Write-Host $t; Add-Content $Log $t }
function Run([string]$cmd) {
    Log "> $cmd"
    $out = (cmd /c "$cmd 2>&1" | Out-String).TrimEnd()
    Log $out
    return $out
}
function Sql([string]$query) {
    $out = ($query | docker compose exec -T yb1 bin/ysqlsh -h yb1 -U yugabyte -d yugabyte 2>&1 | Out-String).TrimEnd()
    Log $out
    return $out
}
function SqlFile([string]$file) { Log "> $file"; return Sql (Get-Content $file -Raw) }
function Call([string]$method, [string]$path, $body = $null, [string]$key = $null) {
    $outFile = [IO.Path]::GetTempFileName()
    $a = @('-s', '-o', $outFile, '-w', '%{http_code}', '-X', $method, "$Api$path", '-H', "X-Admin-Token: $env:ADMIN_TOKEN")
    if ($key) { $a += @('-H', "Idempotency-Key: $key") }
    if ($body) {
        $inFile = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($inFile, ($body | ConvertTo-Json -Compress))
        $a += @('-H', 'Content-Type: application/json', '--data-binary', "@$inFile")
    }
    $code = & curl.exe @a
    $text = [IO.File]::ReadAllText($outFile)
    $keyNote = if ($key) { " (Idempotency-Key: $key)" } else { '' }
    Log "$method $path$keyNote -> HTTP $code"
    Log $text
    $obj = $null
    try { $obj = $text | ConvertFrom-Json } catch {}
    return [pscustomobject]@{ Status = [int]$code; Body = $obj }
}
function Balance($id) { ((Call GET '/accounts').Body | Where-Object { $_.account_id -eq $id }).balance }

# ---------- B1: three-node cluster ----------
Say 'B1. Start yb1, yb2, yb3 and MinIO'
Run 'docker compose --profile cluster up -d minio yb1 yb2 yb3' | Out-Null
$nodes = 0
for ($i = 0; $i -lt 60 -and $nodes -lt 3; $i++) {
    $raw = ('SELECT count(*) FROM yb_servers();' | docker compose exec -T yb1 bin/ysqlsh -h yb1 -U yugabyte -d yugabyte -t 2>$null | Out-String).Trim()
    if ($raw -match '^\d+$') { $nodes = [int]$raw }
    if ($nodes -lt 3) { Write-Host "waiting for cluster: $nodes/3 nodes"; Start-Sleep 5 }
}
Log "Cluster members: $nodes"
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null

Say 'B1. Start api and both backup workers'
Run 'docker compose --profile cluster up -d --build api backup-worker-1 backup-worker-2' | Out-Null
for ($i = 0; $i -lt 30; $i++) {
    $h = & curl.exe -s -o NUL -w '%{http_code}' "$Api/health"
    if ($h -eq '200') { break }
    if ($h -eq '503') {
        docker compose exec -T api python -c "from app.storage import s3; from app.config import settings; import botocore; b=settings.s3_bucket;`ntry: s3.create_bucket(Bucket=b); print('created bucket', b)`nexcept botocore.exceptions.ClientError as e: print('bucket:', e.response['Error']['Code'])" 2>&1 | Out-Null
    }
    Start-Sleep 3
}
Run "curl.exe -s $Api/health" | Out-Null
Run 'docker compose --profile cluster ps' | Out-Null

# ---------- B2: accounts and first transfer ----------
Say 'B2. Create two accounts'
$alice = (Call POST '/accounts' @{ owner_name = "Alice-$env:RUN_ID-$Suffix"; initial_balance = '1000.00' }).Body.account_id
$bob = (Call POST '/accounts' @{ owner_name = "Bob-$env:RUN_ID-$Suffix"; initial_balance = '100.00' }).Body.account_id
Log "SENDER_ID=$alice"
Log "RECEIVER_ID=$bob"

Say 'B2. Transfer 25.00'
$payKey = "pay-$env:RUN_ID-$Suffix"
$first = Call POST '/transfers' @{ from_account = $alice; to_account = $bob; amount = '25.00' } $payKey
$transferId = $first.Body.transfer_id
$receiptId = $first.Body.receipt.file_id
Log "TRANSFER_ID=$transferId"
Log "RECEIPT_FILE_ID=$receiptId"
Log "Alice balance: $(Balance $alice)  (expected 975.00)"
Log "Bob balance:   $(Balance $bob)  (expected 125.00)"
Say 'B2. Ledger entries for the transfer (expected one DEBIT and one CREDIT)'
Call GET "/ledger/$transferId" | Out-Null

Say 'B2/B4. Wait for the receipt to be generated and backed up'
for ($i = 0; $i -lt 30; $i++) {
    $f = (Call GET "/files/$receiptId").Body
    if ($f.file.status -eq 'BACKED_UP') { break }
    Start-Sleep 2
}
Call GET "/transfers/$transferId" | Out-Null

# ---------- B3: idempotency ----------
Say 'B3. Repeat the same transfer with the same Idempotency-Key'
$second = Call POST '/transfers' @{ from_account = $alice; to_account = $bob; amount = '25.00' } $payKey
Log "first transfer_id:  $transferId (HTTP $($first.Status))"
Log "second transfer_id: $($second.Body.transfer_id) (HTTP $($second.Status))"
Log ("Same transfer: " + ($transferId -eq $second.Body.transfer_id))
Log "Alice balance after retry: $(Balance $alice)  (expected still 975.00)"
Sql "SELECT count(*) AS ledger_entries FROM ledger_entries WHERE transfer_id='$transferId';" | Out-Null

# ---------- B3: last-balance race ----------
Say 'B3. Race: two concurrent 80.00 transfers from an account with 100.00'
$poor = (Call POST '/accounts' @{ owner_name = "Poor-$env:RUN_ID-$Suffix"; initial_balance = '100.00' }).Body.account_id
$r1 = (Call POST '/accounts' @{ owner_name = "Receiver1-$env:RUN_ID-$Suffix"; initial_balance = '0.00' }).Body.account_id
$r2 = (Call POST '/accounts' @{ owner_name = "Receiver2-$env:RUN_ID-$Suffix"; initial_balance = '0.00' }).Body.account_id
Run "docker compose exec -T api python scripts/race_test.py $poor $r1 $r2" | Out-Null
Sql "SELECT count(*) AS posted_from_poor FROM transfers WHERE from_account='$poor';" | Out-Null

# ---------- B4: receipt and its backup ----------
Say 'B4. Receipt: catalogue entry, original vs backup'
Call GET "/files/$receiptId" | Out-Null
& curl.exe -s "$Api/files/$receiptId/download/original" -o "$Ev\receipt-original.json"
& curl.exe -s "$Api/files/$receiptId/download/backup" -o "$Ev\receipt-backup.json"
$h1 = (Get-FileHash "$Ev\receipt-original.json" -Algorithm SHA256).Hash.ToLower()
$h2 = (Get-FileHash "$Ev\receipt-backup.json" -Algorithm SHA256).Hash.ToLower()
Log "receipt-original.json  $h1"
Log "receipt-backup.json    $h2"
Log ("Hashes match: " + ($h1 -eq $h2))
Log 'Receipt content:'
Log (Get-Content "$Ev\receipt-original.json" -Raw)

# ---------- B7: reconciliation and tests ----------
Say 'B7. Total balance per run (transfers must not create or destroy money)'
SqlFile 'scripts\sql\reconcile_totals.sql' | Out-Null
Say 'B7. Transfers without exactly one DEBIT and one CREDIT (expected: 0 rows)'
SqlFile 'scripts\sql\ledger_check.sql' | Out-Null
Say 'B7. Full integration suite'
Run 'docker compose exec -T api pytest -q tests/test_integration.py' | Out-Null

# ---------- manifest and ids for the next steps ----------
Say 'Run manifest'
$manifest = @(
    "RUN_ID: $env:RUN_ID",
    "Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
    "Git commit: $(git rev-parse --short HEAD 2>$null)",
    "OS: $((Get-CimInstance Win32_OperatingSystem).Caption)",
    "RAM GB: $([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1))",
    "Docker: $(docker --version)",
    "Compose: $(docker compose version)",
    "Database nodes: $nodes",
    "Workers: backup-worker-1, backup-worker-2",
    "WORKER_DELAY_SECONDS: $env:WORKER_DELAY_SECONDS",
    "LEASE_SECONDS: $env:LEASE_SECONDS"
)
$manifest | Set-Content "$Ev\run_manifest.txt"
$manifest | ForEach-Object { Log $_ }
@{ SENDER_ID = $alice; RECEIVER_ID = $bob; TRANSFER_ID = $transferId; RECEIPT_FILE_ID = $receiptId } |
    ConvertTo-Json | Set-Content "$Ev\ids.json"

Write-Host "`nDone. Evidence: $Log" -ForegroundColor Green
