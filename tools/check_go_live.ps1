<#
  Go-live checklist: everything that should be true before real customers.
  Read-only - it changes nothing.
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
$problems = 0
function Bad([string]$m) { Write-Host "  [X]  $m" -ForegroundColor Red; $script:problems++ }

Step "Water POS go-live checklist"
$envs = Read-EnvFile
$db = Get-DbSettings
$port = Get-ServerPort

# ---- settings ----
if (-not (Test-Path $EnvFile)) { Bad "backend\.env is missing" }
$jwt = $envs["JWT_SECRET"]
if (-not $jwt -or $jwt.Length -lt 32 -or $jwt -match "replace|dev-only|change") { Bad "JWT_SECRET is missing, short or still the example value (run 1_setup_live_database.bat)" }
else { Ok "Sign-in secret is set" }
if ($db.Password -in @("", "change_me")) { Bad "The app's database password is still the demo one" } else { Ok "App database password changed" }
if ($db.Name -eq "water_pos") { Warn "The app still uses the demo database 'water_pos' (run 1_setup_live_database.bat)" } else { Ok "Using database '$($db.Name)'" }
if ($envs["ENABLE_DOCS"] -eq "false") { Ok "Developer pages (/docs) are off" } else { Warn "Developer pages (/docs) are on. Set ENABLE_DOCS=false in backend\.env" }

# ---- database & demo passwords ----
$psql = Find-PgTool "psql"
$env:PGPASSWORD = $db.Password
$r = Invoke-Native $psql @("-h", $db.Host, "-p", "$($db.Port)", "-U", $db.User, "-d", $db.Name, "-X", "-t", "-A", "-c", "SELECT 1")
if (-not $r.Ok) { Bad "Cannot connect to the database with the app's settings: $($r.Text)" }
else {
    Ok "Database connection works"
    $demo = @{ "owner" = "owner12345"; "manager1" = "manager123"; "cashier1" = "cashier123"; "rider1" = "rider1234" }
    foreach ($u in $demo.Keys) {
        $t = Invoke-Native $psql @("-h", $db.Host, "-p", "$($db.Port)", "-U", $db.User, "-d", $db.Name, "-X", "-t", "-A",
                                   "-c", "SELECT api.login('$u', '$($demo[$u])')->>'user_id'")
        if ($t.Ok -and $t.Text) { Bad "Demo user '$u' still has its demo password" }
    }
    $owners = Invoke-Native $psql @("-h", $db.Host, "-p", "$($db.Port)", "-U", $db.User, "-d", $db.Name, "-X", "-t", "-A",
                                    "-c", "SELECT count(*) FROM api.v_products WHERE is_active")
    if ($owners.Ok -and [int]$owners.Text -eq 0) { Warn "No products yet: add them in Settings > Products" }
}
Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue

# ---- screens & server ----
if (Test-Path (Join-Path $FrontendDir "dist\index.html")) {
    $built = (Get-Item (Join-Path $FrontendDir "dist\index.html")).LastWriteTime
    $newest = (Get-ChildItem (Join-Path $FrontendDir "src") -Recurse -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
    if ($newest -gt $built) { Warn "Screens changed after the last build. Run 2_build_app.bat" } else { Ok "Screens are built" }
} else { Bad "Screens are not built (run 2_build_app.bat)" }
if ($envs["SERVE_FRONTEND"] -ne "true") { Bad "SERVE_FRONTEND is not true in backend\.env" }

if ($OnWindows) {
    if (Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue) { Ok "Server starts automatically" } else { Bad "Autostart not installed (run 3_install_autostart.bat)" }
    if (Get-NetFirewallRule -DisplayName "Water POS ($port)" -ErrorAction SilentlyContinue) { Ok "Firewall allows port $port" } else { Warn "No firewall rule for port ${port}: other devices may not connect" }
    if (Get-ScheduledTask -TaskName $TaskBackup -ErrorAction SilentlyContinue) { Ok "Daily backup is scheduled" } else { Bad "Daily backup not set up (run 4_setup_backups.bat)" }
}
if (Test-ServerHealth 5) { Ok "Server answers on http://localhost:$port" } else { Bad "Server is not answering on port $port" }

# ---- last backup ----
if (Test-Path $BackupConfigFile) {
    $cfg = Get-Content -LiteralPath $BackupConfigFile -Raw | ConvertFrom-Json
    $last = Get-ChildItem -Path $cfg.folder -Filter "$($db.Name)_*.dump" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $last) { Bad "No backup file found in $($cfg.folder)" }
    elseif ($last.LastWriteTime -lt (Get-Date).AddDays(-2)) { Bad "Last backup is old: $($last.Name)" }
    else { Ok "Last backup: $($last.Name)" }
    if (-not $cfg.copy_to) { Warn "Backups are only on this computer. Add a USB / second disk copy (run 4_setup_backups.bat again)" }
}

Write-Host ""
if ($problems -eq 0) { Say "All important checks passed." "Green" } else { Say "$problems problem(s) to fix before going live." "Red" }
Pause-IfElevated
