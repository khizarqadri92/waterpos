<#
    Water POS updater

    Keep this file (and update.bat) in the project root, e.g. E:\Projects\water_pos\
    Then for every update:  download update_XX.zip  ->  double-click update.bat

    What it does
      1. Finds the newest update_*.zip (Downloads, the project folder, or its parent)
      2. Backs up every file it is about to replace to _backups\<date-time>\
      3. Copies the new files in (your .env files are never overwritten)
      4. Applies new database migrations (database\10_*.sql and later) that have
         not been applied yet, and records them in meta.schema_migrations
      5. Runs pip install / npm install only if requirements.txt / package.json changed

    Options:  update.bat C:\path\update_05.zip
              update.bat -DbName water_pos -DbUser postgres -DbPort 5432
#>
param(
    [Parameter(Position = 0)][string]$Zip,
    [string]$DbName = "",          # default: the database in backend\.env (DATABASE_URL)
    [string]$DbUser = "postgres",
    [string]$DbHost = "",
    [int]$DbPort = 0,
    [switch]$Yes          # don't ask for confirmation
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$BackupRoot = Join-Path $Root "_backups"
$script:SetPassword = $false
$script:Psql = $null

function Say([string]$msg, [string]$color = "Gray") { Write-Host $msg -ForegroundColor $color }
function Step([string]$msg) { Write-Host ""; Write-Host "== $msg" -ForegroundColor Cyan }

function Finish([int]$code) {
    if ($script:SetPassword) { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
    Remove-Item Env:\PGOPTIONS -ErrorAction SilentlyContinue
    if ($script:Tmp -and (Test-Path $script:Tmp)) { Remove-Item $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue }
    exit $code
}

function Fail([string]$msg) {
    Write-Host ""
    Write-Host "UPDATE STOPPED: $msg" -ForegroundColor Red
    Finish 1
}

function Get-Hash([string]$path) {
    if (Test-Path -LiteralPath $path -PathType Leaf) { return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
    return ""
}

# Run psql and return its output. Native stderr must not become a terminating error.
function Invoke-Psql([string[]]$PsqlArgs) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & $script:Psql -h $DbHost -p $DbPort -U $DbUser -d $DbName -X -q -v ON_ERROR_STOP=1 @PsqlArgs 2>&1
        $text = ($out | ForEach-Object { "$_" }) -join "`n"
        return @{ Ok = ($LASTEXITCODE -eq 0); Text = $text.Trim() }
    } finally {
        $ErrorActionPreference = $old
    }
}

function Sql-Value([string]$sql) {
    $r = Invoke-Psql @("-t", "-A", "-c", $sql)
    if (-not $r.Ok) { Fail "Database command failed:`n$($r.Text)" }
    return $r.Text
}

# ---------------------------------------------------------------------------
Step "Water POS update"
Say "Project folder: $Root"

if (-not ((Test-Path (Join-Path $Root "backend")) -or (Test-Path (Join-Path $Root "database")))) {
    Fail "update.ps1 must sit in the project root (the folder that contains database, backend and frontend)."
}

# ---------- 1. find the zip ----------
if (-not $Zip) {
    $dirs = @($Root, (Split-Path $Root -Parent))
    if ($env:USERPROFILE) { $dirs = @((Join-Path $env:USERPROFILE "Downloads")) + $dirs }
    $dirs = $dirs | Select-Object -Unique
    $found = @()
    foreach ($d in $dirs) {
        if ($d -and (Test-Path $d)) {
            $found += @(Get-ChildItem -Path $d -Filter "update_*.zip" -File -ErrorAction SilentlyContinue)
        }
    }
    if ($found.Count -eq 0) {
        Fail "No update_*.zip found in Downloads, $Root or its parent folder. Or run: update.bat C:\path\to\update.zip"
    }
    $Zip = ($found | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}
if (-not (Test-Path -LiteralPath $Zip)) { Fail "File not found: $Zip" }
$Zip = (Resolve-Path -LiteralPath $Zip).Path
$zipName = Split-Path $Zip -Leaf
$zipHash = Get-Hash $Zip

New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
$historyFile = Join-Path $BackupRoot "applied_updates.txt"
$alreadyApplied = (Test-Path $historyFile) -and (Select-String -Path $historyFile -SimpleMatch $zipHash -Quiet)

Say "Update file:    $zipName  ($((Get-Item -LiteralPath $Zip).LastWriteTime))" "White"
if ($alreadyApplied) { Say "This exact update was applied before. Running it again is safe." "Yellow" }
if (-not $Yes) {
    $answer = Read-Host "Apply this update? (Y/n)"
    if ($answer -and $answer.Trim().ToLower() -notin @("y", "yes")) { Say "Cancelled."; Finish 0 }
}

# ---------- 2. extract ----------
Step "Unpacking"
try { Unblock-File -LiteralPath $Zip -ErrorAction SilentlyContinue } catch { }
$script:Tmp = Join-Path ([IO.Path]::GetTempPath()) ("waterpos_update_" + [guid]::NewGuid().ToString("N"))
Expand-Archive -LiteralPath $Zip -DestinationPath $script:Tmp -Force

$src = $script:Tmp
if (Test-Path (Join-Path $script:Tmp "water_pos")) { $src = Join-Path $script:Tmp "water_pos" }
$looksRight = @("database", "backend", "frontend", "tools", "update.ps1") | Where-Object { Test-Path (Join-Path $src $_) }
if (-not $looksRight) { Fail "$zipName doesn't look like a Water POS update." }
$src = (Resolve-Path $src).Path.TrimEnd('\', '/')

# ---------- 3. copy files (with backup) ----------
Step "Updating files"
$watch = @("backend/requirements.txt", "frontend/package.json", "frontend/package-lock.json")
$before = @{}
foreach ($w in $watch) { $before[$w] = Get-Hash (Join-Path $Root $w) }

$stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$backupDir = Join-Path $BackupRoot $stamp
$changed = @()
$backendCodeChanged = $false

foreach ($f in Get-ChildItem -LiteralPath $src -Recurse -File -Force) {
    $rel = $f.FullName.Substring($src.Length).TrimStart('\', '/')
    $dest = Join-Path $Root $rel

    # never overwrite local settings / secrets
    if ($f.Name -eq ".env" -and (Test-Path -LiteralPath $dest)) { continue }

    if (Test-Path -LiteralPath $dest) {
        if ((Get-Hash $dest) -eq (Get-Hash $f.FullName)) { continue }   # identical, nothing to do
        $bk = Join-Path $backupDir $rel
        New-Item -ItemType Directory -Force -Path (Split-Path $bk -Parent) | Out-Null
        Copy-Item -LiteralPath $dest -Destination $bk -Force
        $what = "updated"
    } else {
        $what = "added  "
    }
    New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
    Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
    Say "  $what $rel"
    $changed += $rel
    if ($rel -match '^backend[\\/]') { $backendCodeChanged = $true }
}
if ($changed.Count -eq 0) { Say "  All files were already up to date." }
elseif (Test-Path $backupDir) { Say "  Old versions saved in _backups\$stamp" "DarkGray" }

# Database name/host/port: from backend\.env unless given on the command line
$envFile = Join-Path $Root "backend/.env"
if (Test-Path $envFile) {
    $urlLine = Get-Content -LiteralPath $envFile | Where-Object { $_ -match '^\s*DATABASE_URL\s*=' } | Select-Object -First 1
    if ($urlLine -and $urlLine -match '@([^:/]+)(?::(\d+))?/([A-Za-z0-9_]+)') {
        if (-not $DbHost) { $DbHost = $Matches[1] }
        if (-not $DbPort -and $Matches[2]) { $DbPort = [int]$Matches[2] }
        if (-not $DbName) { $DbName = $Matches[3] }
    }
}
if (-not $DbName) { $DbName = "water_pos" }
if (-not $DbHost) { $DbHost = "localhost" }
if (-not $DbPort) { $DbPort = 5432 }

# ---------- 4. database migrations ----------
Step "Database ($DbName)"
$dbFolder = Join-Path $Root "database"
$migrations = @()
if (Test-Path $dbFolder) {
    $migrations = @(Get-ChildItem -Path $dbFolder -Filter "*.sql" -File |
        Where-Object { $_.Name -match '^(\d+)_' -and [int]$Matches[1] -ge 10 } |
        Sort-Object @{ Expression = { [int]($_.Name -replace '^(\d+)_.*$', '$1') } }, Name)
}

$appliedMigrations = @()
if ($migrations.Count -eq 0) {
    Say "  No migrations in this project."
} else {
    $cmd = Get-Command psql -ErrorAction SilentlyContinue
    if ($cmd) { $script:Psql = $cmd.Source }
    if (-not $script:Psql) {
        $pg = Get-ChildItem "C:\Program Files\PostgreSQL\*\bin\psql.exe" -ErrorAction SilentlyContinue |
              Sort-Object { [int](($_.FullName -split '\\')[3] -replace '\D', '') } -Descending | Select-Object -First 1
        if ($pg) { $script:Psql = $pg.FullName }
    }
    if (-not $script:Psql) { Fail "psql was not found. Install PostgreSQL or add its bin folder to PATH." }

    $env:PGOPTIONS = "-c client_min_messages=warning"
    if (-not $env:PGPASSWORD) {
        $sec = Read-Host "PostgreSQL password for user '$DbUser'" -AsSecureString
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        $script:SetPassword = $true
    }

    $test = Invoke-Psql @("-t", "-A", "-c", "SELECT 1")
    if (-not $test.Ok) {
        Fail "Cannot connect to database '$DbName' as '$DbUser'. Wrong password, or PostgreSQL is not running.`n$($test.Text)"
    }

    Sql-Value "CREATE SCHEMA IF NOT EXISTS meta; REVOKE ALL ON SCHEMA meta FROM PUBLIC; CREATE TABLE IF NOT EXISTS meta.schema_migrations (filename TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now());" | Out-Null
    $done = @((Sql-Value "SELECT filename FROM meta.schema_migrations") -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })

    foreach ($m in $migrations) {
        if ($done -contains $m.Name) { continue }

        # A migration may carry "-- @check: <SQL returning true if already applied>"
        $check = Select-String -LiteralPath $m.FullName -Pattern '^--\s*@check:\s*(.+)$' | Select-Object -First 1
        if ($check) {
            $already = Sql-Value $check.Matches[0].Groups[1].Value.Trim()
            if ($already -eq "t") {
                Sql-Value "INSERT INTO meta.schema_migrations (filename) VALUES ('$($m.Name)') ON CONFLICT DO NOTHING" | Out-Null
                Say "  $($m.Name): already in the database, marked as applied"
                continue
            }
        }

        Say "  applying $($m.Name) ..." "White"
        $r = Invoke-Psql @("-f", $m.FullName)
        if (-not $r.Ok) {
            Fail "Migration $($m.Name) failed. The database was left as it was before this migration.`n$($r.Text)`nFiles were already updated; old versions are in _backups\$stamp."
        }
        Sql-Value "INSERT INTO meta.schema_migrations (filename) VALUES ('$($m.Name)') ON CONFLICT DO NOTHING" | Out-Null
        Say "  $($m.Name): applied" "Green"
        $appliedMigrations += $m.Name
    }
    if ($appliedMigrations.Count -eq 0) { Say "  Database is up to date." }
}

# ---------- 5. dependencies ----------
# Install when the package list differs from the one last installed successfully
# (a marker file remembers it), so an interrupted update still installs next time.
Step "Packages"
$restartBackend = $false
$restartFrontend = $false

function Get-ListHash([string[]]$paths) { ($paths | ForEach-Object { Get-Hash $_ }) -join "|" }
function Read-Marker([string]$path) { if (Test-Path $path) { (Get-Content -LiteralPath $path -Raw).Trim() } else { "" } }

$req = Join-Path $Root "backend/requirements.txt"
$venv = Join-Path $Root "backend/.venv"
if (Test-Path $req) {
    $reqHash = Get-ListHash @($req)
    $reqMarker = Join-Path $venv ".waterpos_requirements_hash"
    $py = Join-Path $venv "Scripts/python.exe"
    if (-not (Test-Path $py)) { $py = Join-Path $venv "bin/python" }
    if (-not (Test-Path $py)) {
        if ($before["backend/requirements.txt"] -ne $reqHash) {
            Say "  requirements.txt changed but backend\.venv was not found. Create it and run pip install -r requirements.txt." "Yellow"
        }
    } elseif ((Read-Marker $reqMarker) -ne $reqHash) {
        Say "  Installing Python packages..." "White"
        & $py -m pip install -q -r $req
        if ($LASTEXITCODE -ne 0) { Fail "pip install failed (see messages above)." }
        Set-Content -LiteralPath $reqMarker -Value $reqHash
        if ($before["backend/requirements.txt"] -ne $reqHash) { $restartBackend = $true }
    }
}

$pkg = Join-Path $Root "frontend/package.json"
if (Test-Path $pkg) {
    $pkgHash = Get-ListHash @($pkg, (Join-Path $Root "frontend/package-lock.json"))
    $nodeModules = Join-Path $Root "frontend/node_modules"
    $pkgMarker = Join-Path $nodeModules ".waterpos_package_hash"
    if (-not (Test-Path $nodeModules) -or (Read-Marker $pkgMarker) -ne $pkgHash) {
        $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
        if (-not $npm) { $npm = Get-Command npm -ErrorAction SilentlyContinue }
        if ($npm) {
            Say "  Installing frontend packages (this can take a minute)..." "White"
            Push-Location (Join-Path $Root "frontend")
            try { & $npm.Source install --no-fund --no-audit } finally { Pop-Location }
            if ($LASTEXITCODE -ne 0) { Fail "npm install failed (see messages above)." }
            Set-Content -LiteralPath $pkgMarker -Value $pkgHash
            $restartFrontend = $true
        } else {
            Say "  Frontend packages need installing but npm was not found. Install Node.js LTS, then run npm install in frontend." "Yellow"
        }
    }
}
if (-not $restartBackend -and -not $restartFrontend) { Say "  Packages are up to date." }

# ---------- 6. live system: rebuild screens and restart the server ----------
$frontendChanged = [bool]($changed | Where-Object { $_ -match '^frontend[\\/]' })
$isLive = (Test-Path (Join-Path $Root "frontend/dist/index.html")) -and (Test-Path (Join-Path $Root "tools/build_app.ps1"))
$liveRestarted = $false
if ($isLive) {
    Step "Live system"
    if ($frontendChanged -or $restartFrontend) {
        Say "  Rebuilding the screens..." "White"
        & (Join-Path $Root "tools/build_app.ps1")
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne $null) { Fail "Building the screens failed (see above)." }
    }
    $task = $null
    if ($env:OS -eq "Windows_NT") { $task = Get-ScheduledTask -TaskName "WaterPOS Server" -ErrorAction SilentlyContinue }
    if ($task -and ($changed.Count -gt 0 -or $appliedMigrations.Count -gt 0)) {
        Say "  Restarting the server (Windows will ask for permission: click Yes)..." "White"
        try {
            $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass",
                     "-File", "`"$(Join-Path $Root 'tools\restart_server.ps1')`"")
            $liveRestarted = ($p.ExitCode -eq 0)
        } catch {
            $liveRestarted = $false
        }
        # is the new server really running? (this version answers unknown /api addresses itself)
        $port = 8080
        try { $envs = Get-Content (Join-Path $Root "backend/.env") -ErrorAction Stop; $m = $envs | Select-String '^\s*SERVER_PORT\s*=\s*(\d+)'; if ($m) { $port = [int]$m.Matches[0].Groups[1].Value } } catch { }
        $isNew = $false
        for ($i = 0; $i -lt 20 -and -not $isNew; $i++) {
            try { Invoke-WebRequest -Uri "http://localhost:$port/api/v1/__version_check" -UseBasicParsing -TimeoutSec 3 | Out-Null }
            catch { $isNew = "$($_.ErrorDetails.Message)" -match "NO_SUCH_API" }
            if (-not $isNew) { Start-Sleep 3 }
        }
        if (-not $isNew) {
            $liveRestarted = $false
            Say "" "White"
            Say "  !!! THE SERVER IS STILL RUNNING THE OLD VERSION !!!" "Red"
            Say "  Run tools\restart_server.bat now (click Yes when Windows asks), then press Ctrl + F5." "Red"
        }
    } elseif (-not $task) {
        Say "  Autostart is not installed; restart the server yourself if it is running." "Yellow"
    }
}

# A built copy of the screens (frontend\dist) without the go-live tools: rebuild it too,
# otherwise the browser keeps showing the old screens.
$builtCopy = (Test-Path (Join-Path $Root "frontend/dist/index.html")) -and -not $isLive
if ($builtCopy -and ($frontendChanged -or $restartFrontend)) {
    Step "Built screens"
    $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if (-not $npm) { $npm = Get-Command npm -ErrorAction SilentlyContinue }
    if ($npm) {
        Say "  Rebuilding frontend\dist ..." "White"
        Push-Location (Join-Path $Root "frontend")
        try { & $npm.Source run build } finally { Pop-Location }
        if ($LASTEXITCODE -ne 0) { Fail "Building the screens failed (see messages above)." }
        Say "  Rebuilt. Restart the server that shows the screens, then press Ctrl + F5 in the browser." "Yellow"
    } else {
        Say "  frontend\dist must be rebuilt but npm was not found: run 'npm run build' in the frontend folder." "Yellow"
    }
}

# ---------- done ----------
Add-Content -Path $historyFile -Value ("{0}`t{1}`t{2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $zipName, $zipHash)

Step "Done"
Say ("  {0} file(s) changed, {1} migration(s) applied." -f $changed.Count, $appliedMigrations.Count) "Green"
if ($liveRestarted) {
    Say "  The live server was restarted. Refresh the browser on every till (F5)." "Yellow"
} elseif ($restartBackend) {
    Say "  Restart the backend (Ctrl + C in its window, then start it again)." "Yellow"
} elseif ($backendCodeChanged) {
    Say "  Backend code changed. If it runs with --reload it has already restarted itself; otherwise restart it." "Yellow"
}
if ($restartFrontend) {
    Say "  Restart the frontend (Ctrl + C in its window, then npm run dev), then press Ctrl + F5 in the browser." "Yellow"
} elseif ($changed | Where-Object { $_ -match '^frontend[\\/]' }) {
    Say "  Frontend updated. Refresh the browser (F5)." "Yellow"
}
Finish 0
