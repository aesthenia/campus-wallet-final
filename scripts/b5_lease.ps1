# B5: backup-worker lease recovery.
# worker-1 claims a job, crashes mid-job, the 15 s lease expires, worker-2 reclaims and finishes it.
# Run: powershell -ExecutionPolicy Bypass -File scripts\b5_lease.ps1

. "$PSScriptRoot\lib.ps1"
Start-Log 'b5_lease_run.log'

# Compose takes these from the shell before .env, so .env itself stays unchanged.
$env:WORKER_DELAY_SECONDS = '10'
$env:LEASE_SECONDS = '15'

Say 'Recreate both workers with WORKER_DELAY_SECONDS=10 and LEASE_SECONDS=15'
Run 'docker compose --profile cluster up -d --force-recreate backup-worker-1 backup-worker-2' | Out-Null
Say 'Pause worker-2 so that worker-1 is the one that claims the next job'
Run 'docker compose --profile cluster stop backup-worker-2' | Out-Null
Start-Sleep 3

Say 'Upload a new file'
$sample = "$Ev\lease-sample.txt"
[IO.File]::WriteAllText((Join-Path (Get-Location) $sample), "Lease recovery evidence for $env:RUN_ID at $(Get-Date -Format o)`n")
$resp = & curl.exe -s -X POST "$Api/files?owner_name=lease-test" -H "X-Admin-Token: $env:ADMIN_TOKEN" -F "file=@$sample"
Log $resp
$fileId = ($resp | ConvertFrom-Json).file_id
$q = "SELECT status, worker_id, attempts, lease_until, now() AS db_time, last_error FROM backup_jobs WHERE file_id='$fileId';"

Say 'Wait until worker-1 has claimed the job (RUNNING / worker-1)'
for ($i = 0; $i -lt 20; $i++) {
    $o = Sql $q
    if ($o -match 'RUNNING' -and $o -match 'worker-1') { break }
    Start-Sleep 1
}

Say 'Start worker-2, then crash worker-1 in the middle of the job'
Run 'docker compose --profile cluster start backup-worker-2' | Out-Null
Run 'docker compose --profile cluster stop -t 0 backup-worker-1' | Out-Null
Log "worker-1 killed at $(Now)"
Sql $q | Out-Null

Say 'Wait for the lease to expire and worker-2 to reclaim and verify the job'
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep 3
    $o = Sql $q
    if ($o -match 'VERIFIED') { break }
}

Say 'Catalogue entry of the file'
Call GET "/files/$fileId" | Out-Null
Say 'Worker logs'
Run 'docker compose --profile cluster logs --tail=15 backup-worker-1' | Out-Null
Run 'docker compose --profile cluster logs --tail=15 backup-worker-2' | Out-Null

Say 'Reset: WORKER_DELAY_SECONDS=0 and both workers running again'
$env:WORKER_DELAY_SECONDS = '0'
Run 'docker compose --profile cluster up -d --force-recreate backup-worker-1 backup-worker-2' | Out-Null
Write-Host "`nDone. Evidence: $Log" -ForegroundColor Green
