<#
  Makes one backup now (the daily task runs this). backup_now.bat runs it by hand.
  Output: <folder>\<database>_YYYYMMDD_HHmm.dump  (PostgreSQL custom format)
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
Ensure-Admin $PSCommandPath   # the password file is readable by administrators only

if (-not (Test-Path $BackupConfigFile)) { Fail "Backups are not set up. Run 4_setup_backups.bat." }
$cfg = Get-Content -LiteralPath $BackupConfigFile -Raw | ConvertFrom-Json
$db = Get-DbSettings
$logFile = Join-Path $cfg.folder "backup_log.txt"
function Log([string]$m) { $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m"; Add-Content -Path $logFile -Value $line; Say "  $m" }

New-Item -ItemType Directory -Force -Path $cfg.folder | Out-Null
$env:PGPASSFILE = Join-Path $SecretsDir "pgpass.conf"
Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue
$file = Join-Path $cfg.folder ("{0}_{1}.dump" -f $db.Name, (Get-Date -Format "yyyyMMdd_HHmm"))

$pgDump = Find-PgTool "pg_dump"
$r = Invoke-Native $pgDump @("-h", $db.Host, "-p", "$($db.Port)", "-U", "water_backup", "-w", "-Fc", "-Z", "6", "-f", $file, $db.Name)
if (-not $r.Ok -or -not (Test-Path $file) -or (Get-Item $file).Length -lt 1024) {
    Log "FAILED: $($r.Text)"
    Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue
    exit 1
}
# Prove the file can be read back
$check = Invoke-Native (Find-PgTool "pg_restore") @("-l", $file)
if (-not $check.Ok) { Log "FAILED: backup file is damaged: $($check.Text)"; exit 1 }
$size = [math]::Round((Get-Item $file).Length / 1MB, 2)
Log "OK  $(Split-Path $file -Leaf)  ($size MB)"

if ($cfg.copy_to) {
    try {
        New-Item -ItemType Directory -Force -Path $cfg.copy_to | Out-Null
        Copy-Item -LiteralPath $file -Destination $cfg.copy_to -Force
        Log "Copied to $($cfg.copy_to)"
    } catch { Log "WARNING: could not copy to $($cfg.copy_to): $($_.Exception.Message)" }
}

# Delete old backups, but always keep the newest 7
$pattern = "$($db.Name)_*.dump"
foreach ($dir in @($cfg.folder, $cfg.copy_to) | Where-Object { $_ -and (Test-Path $_) }) {
    $all = @(Get-ChildItem -Path $dir -Filter $pattern -File | Sort-Object LastWriteTime -Descending)
    $old = $all | Select-Object -Skip 7 | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-[int]$cfg.keep_days) }
    foreach ($o in $old) { Remove-Item -LiteralPath $o.FullName -Force; Log "Deleted old backup $($o.Name)" }
}
exit 0
