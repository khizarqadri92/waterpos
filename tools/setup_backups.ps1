<#
  STEP 4 - Automatic daily database backups.
  * A read-only database user (water_backup) is created just for backups
  * Backups go to a folder you choose (another disk is best) and, optionally,
    a second copy to a USB drive / shared folder
  * Old backups are deleted after N days (the newest 7 are always kept)
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath

$db = Get-DbSettings
Step "Backups for database '$($db.Name)'"

$defaultDir = if (Test-Path "D:\") { "D:\WaterPOS_Backups" } else { "C:\WaterPOS_Backups" }
$folder = Read-Default "Backup folder (another disk is safer)" $defaultDir
$copyTo = Read-Line "Second copy folder, e.g. a USB drive or shared folder (Enter to skip)"
$keep = [int](Read-Default "Keep backups for how many days" "30")
$time = Read-Default "Time for the daily backup (24h, HH:mm)" "23:30"
if ($time -notmatch '^\d{1,2}:\d{2}$') { Fail "Time must look like 23:30" }

New-Item -ItemType Directory -Force -Path $folder | Out-Null
if ($copyTo) { New-Item -ItemType Directory -Force -Path $copyTo -ErrorAction SilentlyContinue | Out-Null }

Step "Backup database user"
Ask-SuperPassword
$ver = [int](Invoke-SuperSql "SHOW server_version_num;").Text
if ($ver -lt 140000) { Fail "PostgreSQL 14 or newer is needed for backups (you have $ver)." }
$bkPw = New-Secret 32
Invoke-SuperSql @"
DO `$`$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_backup') THEN
    CREATE ROLE water_backup LOGIN;
  END IF;
END `$`$;
ALTER ROLE water_backup LOGIN PASSWORD $(Sql-Literal $bkPw);
GRANT pg_read_all_data TO water_backup;
"@ | Out-Null
Ok "water_backup can read everything and change nothing"

New-Item -ItemType Directory -Force -Path $SecretsDir | Out-Null
$pgpass = Join-Path $SecretsDir "pgpass.conf"
Set-Content -LiteralPath $pgpass -Value "$($db.Host):$($db.Port):*:water_backup:$bkPw" -Encoding ASCII
if ($OnWindows) {
    icacls $pgpass /inheritance:r /grant:r "*S-1-5-18:F" "*S-1-5-32-544:F" | Out-Null   # SYSTEM, Administrators
    icacls $SecretsDir /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" | Out-Null
} else {
    chmod 600 $pgpass
}
Ok "Password stored in tools\secrets (only Windows administrators can read it)"

@{ folder = $folder; copy_to = $copyTo; keep_days = $keep; time = $time } |
    ConvertTo-Json | Set-Content -LiteralPath $BackupConfigFile -Encoding UTF8
Ok "Settings saved in tools\backup_config.json"

if ($OnWindows) {
    Step "Daily backup task"
    $ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $action = New-ScheduledTaskAction -Execute $ps -WorkingDirectory $Root `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ToolsDir\backup_db.ps1`""
    $trigger = New-ScheduledTaskTrigger -Daily -At $time
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2) `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TaskBackup -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
        -Description "Water POS daily database backup" -Force | Out-Null
    Ok "Runs every day at $time (if the computer was off, it runs when it is switched on)"
}

Step "First backup now"
$env:PGPASSWORD = $null
& (Join-Path $ToolsDir "backup_db.ps1")
if ($LASTEXITCODE -ne 0) { Fail "The first backup failed. See backup_log.txt in $folder" }
Say "Backups are set up. To restore one, run restore_backup.bat." "Green"
Pause-IfElevated
