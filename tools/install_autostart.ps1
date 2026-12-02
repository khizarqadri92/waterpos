<#
  STEP 3 - Start the server automatically when this computer starts (no one needs to sign in),
  restart it if it stops, and let tills and phones on the shop Wi-Fi reach it.
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath

Step "Checks"
if (-not $OnWindows) { Fail "This step is for Windows." }
if (-not (Test-Path (Join-Path $FrontendDir "dist\index.html"))) { Fail "Run 2_build_app.bat first." }
if ((Read-EnvFile)["SERVE_FRONTEND"] -ne "true") { Fail "backend\.env must have SERVE_FRONTEND=true (run 2_build_app.bat)." }
$py = Get-PythonExe
$port = Get-ServerPort

# The task runs as SYSTEM (no one signed in). A Python from the Microsoft Store only works for
# the person who installed it, so the server could not start that way.
$cfg = Join-Path (Split-Path (Split-Path $py -Parent) -Parent) "pyvenv.cfg"
if ((Test-Path $cfg) -and ((Get-Content $cfg -Raw) -match "WindowsApps")) {
    Fail ("backend\.venv was made with the Microsoft Store Python, which cannot run as a Windows task.`n" +
          "  Install Python from https://www.python.org/downloads/ (tick 'Install for all users' and 'Add to PATH'),`n" +
          "  then in backend:  rmdir /s /q .venv  ->  py -m venv .venv  ->  .venv\Scripts\pip install -r requirements.txt")
}
$check = Invoke-Native $py @("-c", "import uvicorn, fastapi, asyncpg; print('ok')")
if (-not $check.Ok) { Fail "backend\.venv is missing packages. In backend run: .venv\Scripts\pip install -r requirements.txt`n$($check.Text)" }
Ok "Ready (port $port)"

Step "Stopping any running copy"
Stop-WaterPosServer
Start-Sleep -Seconds 2
Ok "Stopped"

# something else already using the port?
$busy = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($busy) {
    $who = (Get-Process -Id $busy.OwningProcess -ErrorAction SilentlyContinue).ProcessName
    Fail ("Port $port is already used by '$who' (process $($busy.OwningProcess)).`n" +
          "  Close that program, or use another port: add  SERVER_PORT=8090  to backend\.env  and run this again.")
}

Step "Creating the '$TaskServer' task"
$ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$action = New-ScheduledTaskAction -Execute $ps -WorkingDirectory $Root `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ToolsDir\start_server.ps1`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 `
    -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $TaskServer -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Description "Water POS server (API and screens) on port $port" -Force | Out-Null
Ok "Starts automatically with Windows and restarts if it stops"

Step "Firewall"
Get-NetFirewallRule -DisplayName "Water POS ($port)" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName "Water POS ($port)" -Direction Inbound -Protocol TCP -LocalPort $port `
    -Action Allow -Profile Private, Domain | Out-Null
Ok "Port $port open for the shop network (not for public networks)"
$cat = Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.NetworkCategory -eq "Public" }
if ($cat) { Warn "Your network '$($cat.Name)' is set to Public. Set it to Private in Windows Settings > Network so other devices can connect." }

Step "Starting"
Start-ScheduledTask -TaskName $TaskServer
if (Test-ServerHealth 90) { Ok "Server is running" } else { Show-ServerProblem; Fail "Server did not start (details above)." }

Step "Open the POS"
Say "  On this computer:   http://localhost:$port" "White"
foreach ($ip in Get-LanAddresses) { Say "  On tills / phones:  http://${ip}:$port" "White" }
Say "Tip: give this computer a fixed IP address in your router, so the address never changes." "DarkGray"
Say "Next: 4_setup_backups.bat" "Green"
Pause-IfElevated
