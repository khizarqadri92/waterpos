<#
  STEP 2 - Build the screens for the live system (frontend\dist).
  Run again after an update that changes the frontend (update.bat does this for you).
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated

Step "Building the app screens"
$npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
if (-not $npm) { $npm = Get-Command npm -ErrorAction SilentlyContinue }
if (-not $npm) { Fail "npm was not found. Install Node.js LTS from nodejs.org." }

Push-Location $FrontendDir
try {
    if (-not (Test-Path "node_modules")) {
        Say "  Installing frontend packages (first time only)..."
        $r = Invoke-Native $npm.Source @("install", "--no-fund", "--no-audit")
        if (-not $r.Ok) { Fail "npm install failed:`n$($r.Text)" }
    }
    $r = Invoke-Native $npm.Source @("run", "build")
    if (-not $r.Ok) { Fail "Build failed:`n$($r.Text)" }
} finally { Pop-Location }

if (-not (Test-Path (Join-Path $FrontendDir "dist\index.html"))) { Fail "Build finished but frontend\dist\index.html is missing." }
Ok "Screens built into frontend\dist"
if ((Read-EnvFile)["SERVE_FRONTEND"] -ne "true") {
    Set-EnvValues @{ "SERVE_FRONTEND" = "true" }
    Ok "backend\.env: SERVE_FRONTEND=true"
}
Say "Next: 3_install_autostart.bat (or restart_server.bat if it is already installed)." "Green"
Pause-IfElevated
