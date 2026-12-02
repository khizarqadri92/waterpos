# Shared helpers for the Water POS tools. Dot-source it:  . "$PSScriptRoot\common.ps1"
$ErrorActionPreference = "Stop"
$ToolsDir   = $PSScriptRoot
$Root       = Split-Path $ToolsDir -Parent
$BackendDir = Join-Path $Root "backend"
$FrontendDir = Join-Path $Root "frontend"
$DatabaseDir = Join-Path $Root "database"
$EnvFile    = Join-Path $BackendDir ".env"
$LogDir     = Join-Path $Root "logs"
$SecretsDir = Join-Path $ToolsDir "secrets"
$BackupConfigFile = Join-Path $ToolsDir "backup_config.json"
$OnWindows  = $env:OS -eq "Windows_NT"
$TaskServer = "WaterPOS Server"
$TaskBackup = "WaterPOS Backup"
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
$env:PGCLIENTENCODING = "UTF8"

function Say([string]$msg, [string]$color = "Gray") { Write-Host $msg -ForegroundColor $color }
function Step([string]$msg) { Write-Host ""; Write-Host "== $msg" -ForegroundColor Cyan }
function Ok([string]$msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Warn([string]$msg) { Write-Host "  [!]  $msg" -ForegroundColor Yellow }
function Fail([string]$msg) {
    Write-Host ""
    Write-Host "STOPPED: $msg" -ForegroundColor Red
    Pause-IfElevated
    exit 1
}

function Test-Admin {
    if (-not $OnWindows) { return $true }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Re-run the calling script as administrator (Windows asks for permission).
function Ensure-Admin([string]$scriptPath) {
    if (Test-Admin) { return }
    Say "This step needs administrator rights. Windows will ask for permission..." "Yellow"
    Start-Process powershell.exe -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$scriptPath`"", "-Elevated")
    exit 0
}
$script:WasElevated = $false
function Pause-IfElevated { if ($script:WasElevated) { Read-Host "Press Enter to close this window" | Out-Null } }

# ---------- .env ----------
function Read-EnvFile {
    $h = [ordered]@{}
    if (Test-Path $EnvFile) {
        foreach ($line in Get-Content -LiteralPath $EnvFile) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
                $h[$Matches[1].ToUpper()] = $Matches[2].Trim().Trim('"').Trim("'")
            }
        }
    }
    return $h
}

function Set-EnvValues([hashtable]$values) {
    $lines = @()
    if (Test-Path $EnvFile) {
        $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
        Copy-Item -LiteralPath $EnvFile -Destination "$EnvFile.bak-$stamp" -Force
        $lines = @(Get-Content -LiteralPath $EnvFile)
    }
    $done = @{}
    $out = foreach ($line in $lines) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=') {
            $k = $Matches[1].ToUpper()
            if ($values.ContainsKey($k)) { $done[$k] = $true; "$k=$($values[$k])"; continue }
        }
        $line
    }
    foreach ($k in $values.Keys) { if (-not $done[$k]) { $out += "$k=$($values[$k])" } }
    Set-Content -LiteralPath $EnvFile -Value $out -Encoding ASCII
}

# postgresql://user:pass@host:port/db
function Get-DbSettings {
    $envs = Read-EnvFile
    $url = $envs["DATABASE_URL"]
    $r = @{ User = "water_app"; Password = ""; Host = "localhost"; Port = 5432; Name = "water_pos" }
    if ($url -and $url -match '^postgres(?:ql)?://([^:@/]+)(?::([^@/]*))?@([^:/]+)(?::(\d+))?/([^?]+)') {
        $r.User = $Matches[1]; $r.Password = $Matches[2]; $r.Host = $Matches[3]
        if ($Matches[4]) { $r.Port = [int]$Matches[4] }
        $r.Name = $Matches[5]
    }
    return $r
}

function Get-ServerPort {
    $p = (Read-EnvFile)["SERVER_PORT"]
    if ($p -match '^\d+$') { return [int]$p }
    return 8080
}

# ---------- tools ----------
function Find-PgTool([string]$name) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $hit = Get-ChildItem "C:\Program Files\PostgreSQL\*\bin\$name.exe" -ErrorAction SilentlyContinue |
           Sort-Object { [int](($_.FullName -split '\\')[3] -replace '\D', '') } -Descending | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    Fail "$name was not found. Install PostgreSQL or add its bin folder to PATH."
}

function Get-PythonExe {
    foreach ($p in @("backend\.venv\Scripts\python.exe", "backend/.venv/bin/python")) {
        $full = Join-Path $Root $p
        if (Test-Path $full) { return $full }
    }
    Fail "backend\.venv was not found. Create it first (python -m venv .venv, then pip install -r requirements.txt)."
}

# Run a program; returns @{ Ok; Text }. Native stderr must not become a terminating error.
function Invoke-Native([string]$exe, [string[]]$arguments, [string]$stdin = $null) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        if ($null -ne $stdin) { $out = $stdin | & $exe @arguments 2>&1 } else { $out = & $exe @arguments 2>&1 }
        $text = ($out | ForEach-Object { "$_" }) -join "`n"
        return @{ Ok = ($LASTEXITCODE -eq 0); Text = $text.Trim() }
    } finally { $ErrorActionPreference = $old }
}

# Run SQL as the postgres superuser (password in $env:PGPASSWORD). SQL goes through stdin, not the command line.
function Invoke-SuperSql([string]$sql, [string]$database = "postgres", [switch]$Quiet) {
    $db = Get-DbSettings
    $psql = Find-PgTool "psql"
    $r = Invoke-Native $psql @("-h", $db.Host, "-p", "$($db.Port)", "-U", $script:SuperUser, "-d", $database,
                               "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-f", "-") $sql
    if (-not $r.Ok -and -not $Quiet) { Fail "Database command failed:`n$($r.Text)" }
    return $r
}
$script:SuperUser = "postgres"

function Ask-SuperPassword {
    if ($env:PGPASSWORD) { return }
    $env:PGPASSWORD = Read-Secret "PostgreSQL password for user 'postgres'"
    $r = Invoke-SuperSql "SELECT 1;" -Quiet
    if (-not $r.Ok) { Remove-Item Env:\PGPASSWORD; Fail "Cannot connect as postgres. Wrong password, or PostgreSQL is not running.`n$($r.Text)" }
}

# Hidden typing; falls back to a normal read when input is piped in (scripted runs)
function Read-Secret([string]$prompt) {
    if ([Console]::IsInputRedirected) { return [Console]::In.ReadLine() }
    return Unprotect-Secure (Read-Host $prompt -AsSecureString)
}

function Unprotect-Secure($sec) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Read-NewPassword([string]$prompt) {
    while ($true) {
        $a = Read-Secret $prompt
        if ($a.Length -lt 8) { Warn "Use at least 8 characters."; continue }
        $b = Read-Secret "Type it again"
        if ($a -ne $b) { Warn "The two passwords are different. Try again."; continue }
        return $a
    }
}

function Read-Line([string]$prompt) {
    if ([Console]::IsInputRedirected) { Write-Host "${prompt}: " -NoNewline; return [Console]::In.ReadLine() }
    return Read-Host $prompt
}

function Read-Default([string]$prompt, [string]$default) {
    $v = Read-Line "$prompt [$default]"
    if ([string]::IsNullOrWhiteSpace($v)) { return $default }
    return $v.Trim()
}

# Letters and digits only, so it is safe inside a URL and a .env file
function New-Secret([int]$length = 32) {
    $chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789".ToCharArray()
    $bytes = New-Object byte[] $length
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Sql-Literal([string]$s) { return "'" + $s.Replace("'", "''") + "'" }

function Wait-Tcp([string]$hostName, [int]$port, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $c.Connect($hostName, $port); $c.Close(); return $true
        } catch { Start-Sleep -Seconds 3 }
    }
    return $false
}

function Test-ServerHealth([int]$seconds = 30) {
    $port = Get-ServerPort
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri "http://localhost:$port/health" -UseBasicParsing -TimeoutSec 5
            if ($r.StatusCode -eq 200 -and $r.Content -match '"db":\s*true') { return $true }
        } catch { }
        Start-Sleep -Seconds 2
    }
    return $false
}

function Get-LanAddresses {
    if (-not $OnWindows) { return @() }
    return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
             Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } |
             ForEach-Object { $_.IPAddress })
}

function Stop-WaterPosServer {
    if ($OnWindows -and (Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue)) {
        Stop-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue
    }
    if ($OnWindows) {
        Get-CimInstance Win32_Process -Filter "Name = 'python.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like "*uvicorn*app.main:app*" } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
}


# Why did the server not start? Print what we know.
function Show-ServerProblem {
    $port = Get-ServerPort
    Step "What went wrong"
    $t = Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue
    if ($t) {
        $info = Get-ScheduledTaskInfo -TaskName $TaskServer -ErrorAction SilentlyContinue
        Say "  Task state: $($t.State), last result: $($info.LastTaskResult)" "White"
    }
    $listen = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listen) { Say "  Something is listening on port $port (process $($listen.OwningProcess))" "White" }
    else { Say "  Nothing is listening on port $port" "White" }
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$port/health" -UseBasicParsing -TimeoutSec 5
        Say "  /health answered: $($r.Content)   (db false = the server cannot reach the database: check DATABASE_URL in backend\.env)" "White"
    } catch { }
    $logs = @(Get-ChildItem (Join-Path $LogDir "server_*.log") -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1) +
            @(Get-ChildItem (Join-Path $LogDir "run_*.log") -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2)
    $logs = @($logs | Where-Object { $_ })
    if ($logs.Count) {
        foreach ($log in $logs) {
            Say "  Last lines of logs\$($log.Name):" "White"
            Get-Content -LiteralPath $log.FullName -Tail 25 | ForEach-Object { Say "    $_" "DarkGray" }
        }
    } else {
        Say "  No log file yet: the task did not even start PowerShell. Try start_server_here.bat to see the error." "Yellow"
    }
    Say "  Tip: start_server_here.bat runs the server in a window so you can read any error directly." "Yellow"
}
