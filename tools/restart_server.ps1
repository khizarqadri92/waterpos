<# Restarts the Water POS server (after an update or a settings change). #>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath

Step "Restarting the Water POS server"
if (-not (Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue)) { Fail "Autostart is not installed. Run 3_install_autostart.bat." }
Stop-WaterPosServer
Start-Sleep -Seconds 2
Start-ScheduledTask -TaskName $TaskServer
if (Test-ServerHealth 90) { Ok "Server is running on port $(Get-ServerPort)" } else { Show-ServerProblem; Fail "Server did not start (details above)." }
Pause-IfElevated
