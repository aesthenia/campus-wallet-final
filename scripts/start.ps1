# Start the whole Campus Wallet system: 3 YugabyteDB nodes, MinIO, API and 2 backup workers.
# Stops any old stack first, waits until everything is healthy, creates the private bucket if missing.
# Run from the project folder: powershell -ExecutionPolicy Bypass -File scripts\start.ps1

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

# 1. Docker must be running
cmd /c "docker info >NUL 2>&1"
if ($LASTEXITCODE -ne 0) { Write-Host 'Docker Desktop is not running: start it and run this again.' -ForegroundColor Red; exit 1 }

# 2. .env must exist and point at all three nodes
if (-not (Test-Path .env)) { Write-Host 'No .env: copy .env.example to .env and fill in your values.' -ForegroundColor Red; exit 1 }
if ((Get-Content .env -Raw) -notmatch 'yb2:5433') {
    Write-Host 'In .env set DATABASE_URL=postgresql://yugabyte:yugabyte@yb1:5433,yb2:5433,yb3:5433/yugabyte?target_session_attrs=any' -ForegroundColor Red
    exit 1
}

# 3. Stop anything that is already running (both folders), keep the data
& powershell -ExecutionPolicy Bypass -File "$PSScriptRoot\stop.ps1"

# 4. Start everything and wait
. "$PSScriptRoot\lib.ps1"
Start-Log 'start_run.log'
Say 'Starting all services'
Run 'docker compose --profile cluster up -d --build' | Out-Null
Wait-Nodes 3 600 | Out-Null
Start-Sleep 3
# MinIO starts empty after its volume is removed: create the private bucket, retrying until the API container answers.
$bucketPy = "from app.storage import s3; from app.config import settings; b=settings.s3_bucket; names=[x['Name'] for x in s3.list_buckets().get('Buckets', [])]; (b in names) or s3.create_bucket(Bucket=b); print('bucket ready:', b)"
for ($i = 1; $i -le 10; $i++) {
    $out = (docker compose exec -T api python -c $bucketPy 2>&1 | Out-String).Trim()
    Log "[$(Now)] bucket check $i`: $out"
    if ($out -match 'bucket ready') { break }
    Start-Sleep 5
}
$ok = Wait-Healthy 300

Say 'Status'
Run 'docker compose --profile cluster ps --format "table {{.Service}}\t{{.Status}}"' | Out-Null
SqlFile 'scripts\sql\cluster_members.sql' | Out-Null
Call GET '/health' | Out-Null

if ($ok) {
    Write-Host "`nCampus Wallet is running." -ForegroundColor Green
    Write-Host '  API (Swagger):   http://localhost:8000/docs'
    Write-Host '  MinIO console:   http://localhost:9001'
    Write-Host '  Live demo:       powershell -ExecutionPolicy Bypass -File scripts\demo.ps1'
    Write-Host '  Stop everything: powershell -ExecutionPolicy Bypass -File scripts\stop.ps1'
} else {
    Write-Host "`nSomething is not healthy yet: see $Log or run  docker compose --profile cluster logs --tail=30 api" -ForegroundColor Red
}
