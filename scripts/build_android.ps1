# Batch 4 — Android release build. Produces root installers:
#   ./WindshieldHUD-release.apk   (sideload, Android 10+ / API 29+)
#   ./WindshieldHUD-release.aab   (Play Store upload)
# Usage: pwsh -File scripts/build_android.ps1   (or: bash scripts/build_android.sh)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host '==> flutter pub get'
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }

Write-Host '==> flutter build apk --release'
flutter build apk --release
if ($LASTEXITCODE -ne 0) { throw 'apk build failed' }

Write-Host '==> flutter build appbundle --release'
flutter build appbundle --release
if ($LASTEXITCODE -ne 0) { throw 'appbundle build failed' }

# Copy/move Gradle outputs into the PROJECT ROOT (never nested):
$Apk = Join-Path $Root 'build\app\outputs\flutter-apk\app-release.apk'
$Aab = Join-Path $Root 'build\app\outputs\bundle\release\app-release.aab'
if (-not (Test-Path $Apk)) { throw "missing $Apk" }
if (-not (Test-Path $Aab)) { throw "missing $Aab" }

Copy-Item $Apk (Join-Path $Root 'WindshieldHUD-release.apk') -Force
Copy-Item $Aab (Join-Path $Root 'WindshieldHUD-release.aab') -Force

Write-Host '==> root installers:'
Get-Item (Join-Path $Root 'WindshieldHUD-release.apk'),
          (Join-Path $Root 'WindshieldHUD-release.aab') |
    Select-Object Name, @{n='MB';e={[math]::Round($_.Length/1MB,1)}}
