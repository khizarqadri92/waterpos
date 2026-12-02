<# Stops the Water POS server until the next restart of Windows (or restart_server.bat). #>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath
Step "Stopping the Water POS server"
Stop-WaterPosServer
Ok "Stopped. It starts again with Windows, or run restart_server.bat."
Pause-IfElevated
