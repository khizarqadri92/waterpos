<#
  Runs the server (API + screens) on SERVER_PORT (default 8080).
  Used by the "WaterPOS Server" scheduled task; you can also run start_server.bat by hand.
#>
. "$PSScriptRoot\common.ps1"

$db = Get-DbSettings
$port = Get-ServerPort
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ("server_" + (Get-Date -Format "yyyy-MM") + ".log")
Add-Content -Path $log -Value "`r`n==== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') starting on port $port"

# After a reboot PostgreSQL may still be starting
if (-not (Wait-Tcp $db.Host $db.Port 180)) {
    Add-Content -Path $log -Value "PostgreSQL at $($db.Host):$($db.Port) did not answer within 3 minutes"
    exit 1
}

$py = Get-PythonExe
Set-Location $BackendDir
if ($OnWindows) {
    # Python writes straight to its own log files (no cmd.exe in between).
    # One pair of files per start; the newest 20 are kept.
    $stamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
    $out = Join-Path $LogDir "run_$stamp.log"
    $err = Join-Path $LogDir "run_$stamp.err.log"
    Get-ChildItem (Join-Path $LogDir "run_*.log") -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending |
        Select-Object -Skip 40 | Remove-Item -Force -ErrorAction SilentlyContinue
    Add-Content -Path $log -Value "python: $py  output: $out"
    $p = Start-Process -FilePath $py -WorkingDirectory $BackendDir -NoNewWindow -PassThru -Wait `
        -ArgumentList @("-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "$port", "--no-access-log") `
        -RedirectStandardOutput $out -RedirectStandardError $err
    Add-Content -Path $log -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') stopped with exit code $($p.ExitCode)"
    exit $p.ExitCode
} else {
    & $py -m uvicorn app.main:app --host 0.0.0.0 --port $port --no-access-log *>> $log
    exit $LASTEXITCODE
}
