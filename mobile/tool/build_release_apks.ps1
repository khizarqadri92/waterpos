<#
  Builds the three Android apps (.apk) for your live server, ready to upload on the download page.
    .\tool\build_release_apks.ps1 -Server https://13-202-16-230.sslip.io -Version 1.0.0
  The apps open straight on that server (no address question). Files go to mobile\release\ .
#>
param(
  [Parameter(Mandatory = $true)][string]$Server,
  [string]$Version = "1.0.0",
  [int]$Build = 1
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..")
$out = Join-Path $root "release"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$apps = @(
  @{ dir = "my_water"; file = "my-water.apk";        name = "Customer Portal" },
  @{ dir = "rider";    file = "water-pos-rider.apk"; name = "Rider App" },
  @{ dir = "staff";    file = "water-pos.apk";       name = "Staff Portal" }
)
foreach ($a in $apps) {
  $dir = Join-Path $root "apps\$($a.dir)"
  if (-not (Test-Path (Join-Path $dir "android"))) {
    Write-Host "Skipping $($a.name): run setup_android.ps1 for $($a.dir) first." -ForegroundColor Yellow
    continue
  }
  Write-Host "== $($a.name): building $Version ($Build) for $Server" -ForegroundColor Cyan
  Push-Location $dir
  try {
    # one file per phone type: the 64-bit one fits almost every phone sold in the last years and is about
    # a third of the size of the all-in-one file (which is over the upload limit of the download page)
    flutter build apk --release --split-per-abi --dart-define=SERVER=$Server --build-name=$Version --build-number=$Build | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Build failed for $($a.name)" }
    Copy-Item "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" (Join-Path $out $a.file) -Force
    $old = Join-Path $out ($a.file -replace '\.apk$', '-32bit.apk')
    Copy-Item "build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk" $old -Force
    $mb = [math]::Round((Get-Item (Join-Path $out $a.file)).Length / 1MB, 1)
    Write-Host "   -> release\$($a.file)  ($mb MB)" -ForegroundColor Green
  } finally { Pop-Location }
}
Write-Host ""
Write-Host "Done. Upload the three files WITHOUT -32bit in Water POS: Settings > Company > Android apps to download." -ForegroundColor Green
Write-Host "(The -32bit files are only for very old phones; send those by WhatsApp if someone's phone says the app is not compatible.)" -ForegroundColor Gray
Write-Host "People download them from $Server/app/" -ForegroundColor Green
