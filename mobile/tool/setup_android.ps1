<#
  Prepares a Water POS Flutter app for Android (run once per app, from the "mobile" folder; safe to run again):
    .\tool\setup_android.ps1 -App my_water -Label "My Water"
  It creates the android folder with "flutter create" (your code is kept), lets the app use the internet and
  fingerprint / face unlock, sets the app's name, then fetches the packages.
#>
param(
  [Parameter(Mandatory = $true)][string]$App,
  [Parameter(Mandatory = $true)][string]$Label,
  [string]$Org = "pk.waterpos"
)
$ErrorActionPreference = "Stop"
$dir = Join-Path $PSScriptRoot "..\apps\$App"
if (-not (Test-Path $dir)) { throw "No app folder: $dir" }
Push-Location $dir
try {
  Write-Host "== flutter create (adds the android folder, keeps our code)" -ForegroundColor Cyan
  flutter create --org $Org --project-name $App --platforms android . | Out-Host

  # ---- AndroidManifest.xml: internet, fingerprint / face, plain http for testing, the app's name
  $manifest = "android\app\src\main\AndroidManifest.xml"
  $xml = Get-Content $manifest -Raw
  $q = [char]34
  if ($xml -notmatch 'android.permission.INTERNET') {
    $xml = $xml.Replace('<application', '<uses-permission android:name=' + $q + 'android.permission.INTERNET' + $q + ' />' + "`r`n    <application")
  }
  if ($xml -notmatch 'USE_BIOMETRIC') {
    $xml = $xml.Replace('<application', '<uses-permission android:name=' + $q + 'android.permission.USE_BIOMETRIC' + $q + ' />' + "`r`n    <application")
  }
  if ($xml -notmatch 'usesCleartextTraffic') {
    $xml = $xml.Replace('<application', '<application android:usesCleartextTraffic=' + $q + 'true' + $q)
  }
  $xml = [regex]::Replace($xml, 'android:label="[^"]*"', 'android:label=' + $q + $Label + $q)
  Set-Content $manifest $xml -Encoding UTF8
  Write-Host "== AndroidManifest.xml: internet, fingerprint / face, name '$Label'" -ForegroundColor Green

  # ---- fingerprint / face unlock needs a FragmentActivity
  Get-ChildItem "android\app\src\main" -Recurse -Include "MainActivity.kt", "MainActivity.java" | ForEach-Object {
    $code = Get-Content $_.FullName -Raw
    if ($code -notmatch 'FlutterFragmentActivity') {
      $code = $code.Replace('io.flutter.embedding.android.FlutterActivity', 'io.flutter.embedding.android.FlutterFragmentActivity')
      $code = [regex]::Replace($code, ':\s*FlutterActivity\(\)', ': FlutterFragmentActivity()')
      $code = $code.Replace('extends FlutterActivity', 'extends FlutterFragmentActivity')
      Set-Content $_.FullName $code -Encoding UTF8
    }
    Write-Host ("== " + $_.Name + ": FlutterFragmentActivity (for fingerprint / face unlock)") -ForegroundColor Green
  }

  # ---- the project is on another drive than Flutter's package cache: switch off Kotlin's incremental build
  $props = "android\gradle.properties"
  if ((Get-Content $props -Raw) -notmatch 'kotlin.incremental') {
    Add-Content $props "`r`nkotlin.incremental=false"
    Write-Host "== gradle.properties: kotlin.incremental=false" -ForegroundColor Green
  }

  flutter pub get | Out-Host
  Write-Host ""
  Write-Host "Ready. Connect the phone by USB (USB debugging on), then:" -ForegroundColor Green
  Write-Host "  adb reverse tcp:8090 tcp:8090      (phone localhost:8090 = this computer)"
  Write-Host "  cd apps\$App ; flutter run"
  Write-Host "In the app, type the shop address:  localhost:8090"
}
finally { Pop-Location }
