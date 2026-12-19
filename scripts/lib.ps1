# Shared helpers for the final-project PowerShell scripts (dot-source this file).
# Loads .env, writes every step to a log file, never logs the admin token.

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Test-Path .env)) { Write-Host 'Create .env first (copy .env.example)'; exit 1 }
Get-Content .env | ForEach-Object {
    if ($_ -match '^\s*([^#=]+)=(.*)$') { Set-Item "env:$($matches[1].Trim())" $matches[2].Trim() }
}

$Api = 'http://localhost:8000'
$ProjectRoot = (Get-Location).Path
$Ev = Join-Path $ProjectRoot "evidence\$env:RUN_ID\final"
New-Item -ItemType Directory -Force $Ev | Out-Null

function Start-Log([string]$name) {
    $script:Log = "$Ev\$name"
    # keep an earlier run's log instead of overwriting it
    if (Test-Path $script:Log) {
        $stamp = (Get-Item $script:Log).LastWriteTime.ToString('HHmmss')
        Rename-Item $script:Log ($name -replace '\.log$', "-$stamp.log")
    }
    Set-Content $script:Log "$name - run $env:RUN_ID started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
}
function Now { Get-Date -Format 'HH:mm:ss' }
function Say($t) { $l = "`n=== [$(Now)] $t ==="; Write-Host $l -ForegroundColor Cyan; Add-Content $script:Log $l }
function Log($t) { Write-Host $t; Add-Content $script:Log $t }
# cmd /c keeps docker's progress output on stderr from turning into PowerShell errors
function Run([string]$cmd) {
    Log "> $cmd"
    $out = (cmd /c "$cmd 2>&1" | Out-String).TrimEnd()
    Log $out
    return $out
}
# SQL goes through $SqlNode (yb1 unless a test stops yb1). A connect timeout and a statement
# timeout stop a query that hangs while the cluster has no majority, so a script never freezes.
$SqlNode = 'yb1'
function Sql([string]$query, [int]$seconds = 30) {
    $out = ($query | docker compose exec -T -e PGCONNECT_TIMEOUT=10 -e "PGOPTIONS=-c statement_timeout=$($seconds * 1000)" $SqlNode bin/ysqlsh -h $SqlNode -U yugabyte -d yugabyte 2>&1 | Out-String).TrimEnd()
    Log $out
    return $out
}
function SqlFile([string]$file) { Log "> $file"; return Sql (Get-Content $file -Raw) }
function NodeCount {
    $raw = ('SELECT count(*) FROM yb_servers();' | docker compose exec -T -e PGCONNECT_TIMEOUT=10 -e 'PGOPTIONS=-c statement_timeout=10000' $SqlNode bin/ysqlsh -h $SqlNode -U yugabyte -d yugabyte -t 2>&1 | Out-String).Trim()
    if ($raw -match '^\d+$') { return [int]$raw }
    $script:LastNodeError = $raw
    return 0
}
function Wait-Nodes([int]$want, [int]$seconds = 300) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $n = NodeCount
        if ($n -eq $want) { Log "[$(Now)] cluster members: $n"; return $true }
        $why = if ($n -eq 0 -and $script:LastNodeError) { " ($($script:LastNodeError -split "`n" | Select-Object -Last 1))" } else { '' }
        Write-Host "waiting for $want nodes, now $n$why"; Start-Sleep 5
    }
    Log "[$(Now)] cluster did not reach $want nodes in $seconds s"; return $false
}
function Leaders([string]$table) {
    Log "> yb-admin list_tablets ysql.yugabyte $table (leader of each tablet)"
    $out = (cmd /c "docker compose exec -T $SqlNode bin/yb-admin -master_addresses yb1:7100,yb2:7100,yb3:7100 -timeout_ms 15000 list_tablets ysql.yugabyte $table 0 2>&1" | Out-String).TrimEnd()
    Log $out
    return $out
}
function LeaderNode([string]$table) {
    $out = Leaders $table
    if ($out -match '(yb[123]):9100') { return $matches[1] } else { return $null }
}
function Wait-Healthy([int]$seconds = 600) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $h = & curl.exe -s -o NUL --max-time 10 -w '%{http_code}' "$Api/health"
        if ($h -eq '200') { Log "[$(Now)] API healthy"; return $true }
        Write-Host "waiting for API health, last HTTP $h"; Start-Sleep 5
    }
    Log "[$(Now)] API not healthy after $seconds s"; return $false
}
function Call([string]$method, [string]$path, $body = $null, [string]$key = $null, [int]$timeout = 30) {
    $outFile = [IO.Path]::GetTempFileName()
    $a = @('-s', '--max-time', "$timeout", '-o', $outFile, '-w', '%{http_code} %{time_total}', '-X', $method, "$Api$path", '-H', "X-Admin-Token: $env:ADMIN_TOKEN")
    if ($key) { $a += @('-H', "Idempotency-Key: $key") }
    if ($body) {
        $inFile = [IO.Path]::GetTempFileName()
        [IO.File]::WriteAllText($inFile, ($body | ConvertTo-Json -Compress))
        $a += @('-H', 'Content-Type: application/json', '--data-binary', "@$inFile")
    }
    $res = (& curl.exe @a) -split ' '
    $code = $res[0]; $secs = $res[1]
    $text = [IO.File]::ReadAllText($outFile)
    if ($code -eq '000') { $text = "(no response within $timeout s)" }
    Log "[$(Now)] $method $path -> HTTP $code in $secs s"
    Log $text
    $obj = $null
    try { $obj = $text | ConvertFrom-Json } catch {}
    return [pscustomobject]@{ Status = [int]$code; Seconds = $secs; Body = $obj }
}
function Ids { Get-Content "$Ev\ids.json" -Raw | ConvertFrom-Json }
