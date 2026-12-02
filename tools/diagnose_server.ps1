<#
  Collects everything needed to see why the server does not start, into tools\diagnose_report.txt,
  and opens it. Send that file (or a photo of it) for help. Passwords and secrets are hidden.
#>
. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = "Continue"
$report = Join-Path $ToolsDir "diagnose_report.txt"
$lines = New-Object System.Collections.Generic.List[string]
function W([string]$t) { $lines.Add($t); Write-Host $t }
function H([string]$t) { W ""; W "== $t" }

H "Computer"
W ("Windows: " + [Environment]::OSVersion.VersionString + "   PowerShell: " + $PSVersionTable.PSVersion)
W ("User: " + [Environment]::UserName + "   Administrator: " + (Test-Admin))
W ("Water POS folder: $Root")
try {
    $drive = (Split-Path $Root -Qualifier)
    $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'"
    W ("Drive $drive type: " + @{2="removable (USB)";3="local disk";4="network drive";5="CD"}[[int]$d.DriveType])
} catch { W "Drive type: unknown" }

H "Python"
$py = $null
foreach ($p in @("backend\.venv\Scripts\python.exe")) { $f = Join-Path $Root $p; if (Test-Path $f) { $py = $f } }
if (-not $py) { W "backend\.venv\Scripts\python.exe NOT FOUND" } else {
    W "python: $py"
    $cfg = Join-Path $BackendDir ".venv\pyvenv.cfg"
    if (Test-Path $cfg) { Get-Content $cfg | ForEach-Object { W "  pyvenv.cfg: $_" } }
    $r = Invoke-Native $py @("--version"); W ("version: " + $r.Text)
    $r = Invoke-Native $py @("-c", "import uvicorn, fastapi, asyncpg, pydantic_settings; print('packages ok')"); W ("packages: " + $r.Text)
}

H "backend\.env (secrets hidden)"
if (Test-Path $EnvFile) {
    foreach ($l in Get-Content $EnvFile) {
        if ($l -match '^\s*([A-Za-z_]+)\s*=\s*(.*)$') {
            $k = $Matches[1]; $v = $Matches[2]
            if ($k -match 'SECRET|PASSWORD') { $v = "(hidden, " + $v.Length + " characters)" }
            elseif ($k -eq 'DATABASE_URL') { $v = $v -replace '://([^:]+):[^@]*@', '://$1:****@' }
            W "  $k=$v"
        }
    }
} else { W "backend\.env NOT FOUND" }

H "Database"
$db = Get-DbSettings
W ("PostgreSQL at $($db.Host):$($db.Port) reachable: " + (Wait-Tcp $db.Host $db.Port 5))

H "Screens"
W ("frontend\dist\index.html exists: " + (Test-Path (Join-Path $FrontendDir "dist\index.html")))

H "Port"
$port = Get-ServerPort
$l = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($l) { W ("Port $port is used by: " + (Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue).ProcessName + " (process $($l.OwningProcess))") }
else { W "Nothing listens on port $port" }

H "Windows task '$TaskServer'"
$t = Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue
if ($t) {
    $i = Get-ScheduledTaskInfo -TaskName $TaskServer
    W ("state: $($t.State)   last run: $($i.LastRunTime)   last result: $($i.LastTaskResult)")
    W ("runs: " + $t.Actions[0].Execute + " " + $t.Actions[0].Arguments)
} else { W "task not found" }

H "Logs"
Get-ChildItem (Join-Path $LogDir "*.log") -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3 | ForEach-Object {
    W "--- $($_.Name)"
    Get-Content $_.FullName -Tail 30 | ForEach-Object { W "    $_" }
}

H "Test run in this window (port 8099, 25 seconds)"
if ($py) {
    $out = Join-Path $env:TEMP "waterpos_test_out.txt"; $err = Join-Path $env:TEMP "waterpos_test_err.txt"
    $p = Start-Process -FilePath $py -WorkingDirectory $BackendDir -NoNewWindow -PassThru `
        -ArgumentList @("-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", "8099") `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $health = "no answer"
    for ($n = 0; $n -lt 12; $n++) {
        Start-Sleep 2
        try { $health = (Invoke-WebRequest -Uri "http://127.0.0.1:8099/health" -UseBasicParsing -TimeoutSec 3).Content; break } catch { }
        if ($p.HasExited) { break }
    }
    W ("health: $health")
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 1
    foreach ($f in @($out, $err)) { if (Test-Path $f) { Get-Content $f -Tail 40 | ForEach-Object { W "    $_" } } }
}

$lines | Set-Content -LiteralPath $report -Encoding UTF8
W ""
W "Saved: $report"
if ($OnWindows) { Start-Process notepad.exe $report }
