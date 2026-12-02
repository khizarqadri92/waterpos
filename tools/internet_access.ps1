<#
  STEP 6 - Reach Water POS from anywhere (riders on mobile data) with a secure https address,
  through a Cloudflare Tunnel. No router settings, no fixed IP: this computer connects out to
  Cloudflare, and Cloudflare sends the visitors here.

    6_internet_access.bat            permanent address on your own domain, e.g. https://app.yourshop.pk
    6_internet_access.bat -Try       a temporary address to test today (changes every time)
    6_internet_access.bat -Remove    stop it and remove the automatic start

  Needs: the server running from this computer (steps 2 and 3), a free Cloudflare account
  and, for the permanent address, a domain whose DNS is managed by Cloudflare.
#>
param([switch]$Elevated, [switch]$Try, [switch]$Remove)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated
$TaskTunnel = "WaterPOS Internet"
$CfDir = Join-Path $ToolsDir "cloudflared"
$CfExe = Join-Path $CfDir "cloudflared.exe"
$CfConfig = Join-Path $CfDir "config.yml"
New-Item -ItemType Directory -Force -Path $CfDir | Out-Null

# like Ensure-Admin, but keeps -Remove when Windows re-opens the script as administrator
function Ensure-AdminKeep {
    if (Test-Admin) { return }
    Say "This step needs administrator rights. Windows will ask for permission..." "Yellow"
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-Elevated")
    if ($Remove) { $a += "-Remove" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $a
    exit 0
}

if ($Remove) {
    Ensure-AdminKeep
    Step "Removing internet access"
    Unregister-ScheduledTask -TaskName $TaskTunnel -Confirm:$false -ErrorAction SilentlyContinue
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Ok "Stopped. The POS is reachable only on the shop network again."
    Say "The Cloudflare tunnel and DNS name still exist in your Cloudflare account; delete them there if you no longer need them." "DarkGray"
    Pause-IfElevated
    exit 0
}

# ---------------------------------------------------------------- checks
Step "Checks"
if (-not $OnWindows) { Fail "This step is for Windows." }
$envs = Read-EnvFile
$port = Get-ServerPort
if ($envs["SERVE_FRONTEND"] -ne "true" -or -not (Test-Path (Join-Path $FrontendDir "dist\index.html"))) {
    Fail "The server must show the screens itself. Run 2_build_app.bat first, then 3_install_autostart.bat."
}
if (-not (Wait-Tcp "127.0.0.1" $port 5)) {
    Fail "The Water POS server is not running on port $port. Run 3_install_autostart.bat (or start_server_here.bat to test)."
}
Ok "Server is running on port $port"

# Being on the internet: the sign-in key must be secret and the developer pages off
$changed = @{}
$jwt = $envs["JWT_SECRET"]
if (-not $jwt -or $jwt.Length -lt 32 -or $jwt -match "replace|dev-only|change") { $changed["JWT_SECRET"] = New-Secret 64 }
if ($envs["ENABLE_DOCS"] -ne "false") { $changed["ENABLE_DOCS"] = "false" }
if ($changed.Count) {
    Set-EnvValues $changed
    Ok "backend\.env made safe for the internet ($($changed.Keys -join ', ')). Everyone signs in again once."
    if (Get-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue) {
        Ensure-AdminKeep
        Stop-ScheduledTask -TaskName $TaskServer -ErrorAction SilentlyContinue
        Start-Sleep 2
        Start-ScheduledTask -TaskName $TaskServer
        if (-not (Test-ServerHealth 90)) { Show-ServerProblem; Fail "The server did not come back (details above)." }
        Ok "Server restarted"
    } else {
        Warn "Restart the server yourself so the new settings take effect."
    }
}

# ---------------------------------------------------------------- cloudflared
Step "Cloudflare connector"
if (-not (Test-Path $CfExe)) {
    $onPath = Get-Command cloudflared -ErrorAction SilentlyContinue
    if ($onPath) {
        Copy-Item $onPath.Source $CfExe
    } else {
        $url = "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe"
        Say "  Downloading cloudflared from Cloudflare's GitHub page..." "White"
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $url -OutFile $CfExe -UseBasicParsing
        } catch {
            Fail "Download failed. Download it yourself from $url and save it as $CfExe"
        }
    }
}
$ver = Invoke-Native $CfExe @("--version")
if (-not $ver.Ok) { Fail "cloudflared does not run:`n$($ver.Text)" }
Ok $ver.Text.Split("`n")[0]

# ---------------------------------------------------------------- try: temporary address
if ($Try) {
    Step "Temporary address (for testing)"
    Say "  Starting... the address appears below in a few seconds (look for trycloudflare.com)." "White"
    Say "  Keep this window open while testing. Close it to stop. The address changes every time." "Yellow"
    & $CfExe tunnel --no-autoupdate --url "http://127.0.0.1:$port"
    exit 0
}

# ---------------------------------------------------------------- permanent address
Ensure-AdminKeep
Step "Your address"
Say "  Use a name on a domain that is in your Cloudflare account, for example  app.atomswater.pk" "White"
$hostname = (Read-Host "  Address (without https://)").Trim().ToLower() -replace '^https?://', '' -replace '/.*$', ''
if ($hostname -notmatch '^[a-z0-9-]+(\.[a-z0-9-]+)+$') { Fail "That does not look like an address, e.g. app.yourshop.pk" }

$cfHome = Join-Path $env:USERPROFILE ".cloudflared"
$cert = Join-Path $cfHome "cert.pem"
if (-not (Test-Path $cert)) {
    Step "Sign in to Cloudflare"
    Say "  A browser window opens: sign in and choose the domain $(($hostname -split '\.', 2)[1])." "White"
    $r = Invoke-Native $CfExe @("tunnel", "login")
    if (-not (Test-Path $cert)) { Fail "Cloudflare sign-in was not finished.`n$($r.Text)" }
}
Ok "Signed in to Cloudflare"

Step "Tunnel"
$name = "waterpos-" + ($env:COMPUTERNAME.ToLower() -replace '[^a-z0-9-]', '')
$list = Invoke-Native $CfExe @("tunnel", "list", "--output", "json", "--name", $name)
$existing = $null
if ($list.Ok -and $list.Text.StartsWith("[")) { $existing = ($list.Text | ConvertFrom-Json) | Select-Object -First 1 }
if ($existing) {
    $tunnelId = $existing.id
    Ok "Using tunnel $name"
} else {
    $r = Invoke-Native $CfExe @("tunnel", "create", $name)
    if (-not $r.Ok) { Fail "Could not create the tunnel:`n$($r.Text)" }
    if ($r.Text -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $tunnelId = $Matches[1] } else { Fail "Tunnel id not found:`n$($r.Text)" }
    Ok "Tunnel $name created"
}
$credSrc = Join-Path $cfHome "$tunnelId.json"
$credDst = Join-Path $CfDir "$tunnelId.json"
if (Test-Path $credSrc) { Copy-Item $credSrc $credDst -Force }
if (-not (Test-Path $credDst)) { Fail "The tunnel key file $tunnelId.json was not found in $cfHome" }
# keep the key private: only administrators and SYSTEM
icacls $CfDir /inheritance:r /grant:r "Administrators:(OI)(CI)F" "SYSTEM:(OI)(CI)F" | Out-Null

$r = Invoke-Native $CfExe @("tunnel", "route", "dns", "--overwrite-dns", $tunnelId, $hostname)
if (-not $r.Ok -and $r.Text -notmatch "already") { Fail "Could not point $hostname at the tunnel:`n$($r.Text)" }
Ok "$hostname points to this computer"

@"
# Water POS - written by 6_internet_access.bat
tunnel: $tunnelId
credentials-file: $credDst
no-autoupdate: true
ingress:
  - hostname: $hostname
    service: http://127.0.0.1:$port
  - service: http_status:404
"@ | Set-Content -LiteralPath $CfConfig -Encoding ASCII
Ok "Settings saved in tools\cloudflared\config.yml"

Step "Start with Windows"
Unregister-ScheduledTask -TaskName $TaskTunnel -Confirm:$false -ErrorAction SilentlyContinue
Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
$action = New-ScheduledTaskAction -Execute $CfExe -WorkingDirectory $CfDir -Argument "tunnel --config `"$CfConfig`" run"
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 `
    -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $TaskTunnel -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Description "Water POS on the internet at https://$hostname (Cloudflare Tunnel)" -Force | Out-Null
Start-ScheduledTask -TaskName $TaskTunnel
Ok "Starts automatically with Windows and restarts if it stops"
Set-EnvValues @{ "PUBLIC_URL" = "https://$hostname" }

Step "Testing https://$hostname"
$okNow = $false
for ($i = 0; $i -lt 18 -and -not $okNow; $i++) {
    Start-Sleep 5
    try {
        $h = Invoke-WebRequest -Uri "https://$hostname/health" -UseBasicParsing -TimeoutSec 10
        $okNow = $h.StatusCode -eq 200
    } catch { }
}
if ($okNow) { Ok "Reachable from the internet" }
else { Warn "Not reachable yet. New addresses can take a few minutes; open https://$hostname/health in a browser later." }

Step "Done"
Say "  Address for everyone, anywhere:   https://$hostname" "Green"
Say "  Riders: open it in Chrome on the phone, sign in, then Me > Install the app on this phone." "White"
Say "  Before sharing it, make sure no account still has a demo password (5_check_go_live.bat checks)." "Yellow"
Say "  To stop:  6_internet_access.bat -Remove" "DarkGray"
Pause-IfElevated
