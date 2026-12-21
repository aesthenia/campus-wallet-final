# Stop every Campus Wallet container (development stack and the B8 deployment).
# Data volumes are kept. Run: powershell -ExecutionPolicy Bypass -File scripts\stop.ps1

$ErrorActionPreference = 'Continue'
$root = Split-Path $PSScriptRoot -Parent
foreach ($dir in @($root, 'D:\campus-wallet-deploy')) {
    if (Test-Path (Join-Path $dir 'docker-compose.yml')) {
        Write-Host "Stopping the stack in $dir" -ForegroundColor Cyan
        Push-Location $dir
        cmd /c "docker compose --profile cluster down 2>&1"
        Pop-Location
    }
}
Write-Host "`nRunning Campus Wallet containers left:" -ForegroundColor Cyan
cmd /c "docker ps --filter name=campus-wallet --format ""{{.Names}}  {{.Status}}"" 2>&1"
Write-Host 'All stopped (volumes and data are kept).' -ForegroundColor Green
