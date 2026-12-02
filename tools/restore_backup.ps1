<#
  Restores the live database from a backup file.
  Safe: the current database is renamed (kept), not deleted, so you can go back.
#>
param([switch]$Elevated, [string]$File)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath

$db = Get-DbSettings
Step "Restore database '$($db.Name)' from a backup"

if (-not $File) {
    $folder = if (Test-Path $BackupConfigFile) { (Get-Content -LiteralPath $BackupConfigFile -Raw | ConvertFrom-Json).folder } else { "" }
    $folder = Read-Default "Folder with the backups" $folder
    $files = @(Get-ChildItem -Path $folder -Filter "*.dump" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 20)
    if (-not $files.Count) { Fail "No .dump files in $folder" }
    for ($i = 0; $i -lt $files.Count; $i++) {
        Say ("  {0,2}. {1}   {2:yyyy-MM-dd HH:mm}   {3} MB" -f ($i + 1), $files[$i].Name, $files[$i].LastWriteTime, [math]::Round($files[$i].Length / 1MB, 2)) "White"
    }
    $n = [int](Read-Default "Number of the backup to restore" "1")
    if ($n -lt 1 -or $n -gt $files.Count) { Fail "No such number." }
    $File = $files[$n - 1].FullName
}
if (-not (Test-Path $File)) { Fail "File not found: $File" }

Warn "Everything entered since this backup was made will be missing after the restore."
$confirm = Read-Line "Type the database name '$($db.Name)' to continue"
if ($confirm -ne $db.Name) { Fail "Cancelled." }

Ask-SuperPassword
Step "Stopping the server"
Stop-WaterPosServer
Ok "Stopped"

Step "Keeping the current database"
$keepName = "$($db.Name)_before_restore_$(Get-Date -Format 'yyyyMMdd_HHmm')"
$exists = (Invoke-SuperSql "SELECT 1 FROM pg_database WHERE datname = $(Sql-Literal $db.Name);").Text
if ($exists -eq "1") {
    Invoke-SuperSql @"
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = $(Sql-Literal $db.Name) AND pid <> pg_backend_pid();
ALTER DATABASE "$($db.Name)" RENAME TO "$keepName";
"@ | Out-Null
    Ok "Current database renamed to $keepName"
}

Step "Restoring"
# Roles are cluster-wide: make sure they exist (needed on a new computer)
$appPw = $db.Password
Invoke-SuperSql @"
DO `$`$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_owner') THEN CREATE ROLE water_owner NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_api') THEN CREATE ROLE water_api NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'water_app') THEN CREATE ROLE water_app LOGIN IN ROLE water_api; END IF;
END `$`$;
ALTER ROLE water_app LOGIN PASSWORD $(Sql-Literal $appPw);
GRANT USAGE ON SCHEMA public TO water_owner;
CREATE DATABASE "$($db.Name)";
"@ | Out-Null
$pgRestore = Find-PgTool "pg_restore"
$r = Invoke-Native $pgRestore @("-h", $db.Host, "-p", "$($db.Port)", "-U", "postgres", "-d", $db.Name, "--exit-on-error", $File)
if (-not $r.Ok) {
    Warn "Restore failed:`n$($r.Text)"
    Invoke-SuperSql "DROP DATABASE IF EXISTS `"$($db.Name)`"; ALTER DATABASE `"$keepName`" RENAME TO `"$($db.Name)`";" -Quiet | Out-Null
    Fail "Nothing was changed: the original database is back in place."
}
Invoke-SuperSql "ALTER DATABASE `"$($db.Name)`" SET timezone TO 'Asia/Karachi';" | Out-Null
Ok "Restored from $(Split-Path $File -Leaf)"

if ($OnWindows -and (Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue)) {
    Step "Starting the server"
    Start-ScheduledTask -TaskName $TaskServer
    if (Test-ServerHealth 90) { Ok "Server is running" } else { Warn "Server did not start. Run restart_server.bat." }
}
Say "The old data is kept as '$keepName'. When you are sure, you can delete it in pgAdmin." "DarkGray"
Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue
Pause-IfElevated
