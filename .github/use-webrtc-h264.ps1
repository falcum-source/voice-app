# Puts our WebRTC library (with H.264 on the graphics card, see .github/workflows/libwebrtc.yml) where flutter_webrtc's
# Windows build takes its libwebrtc.dll from, in place of the stock one it would download. Run in app/ before
# `flutter build windows`. Until the library has been built once, the stock one is kept.
$ErrorActionPreference = 'Stop'
# The usual library is webrtc-win-h265-playback (the bitrate limit, AV1 and H.265 working; built from native/libwebrtc
# as on main since 2026-12-13, the user made it the usual one then; before: webrtc-win-bitrate-cap).
# A test build can try another (build.yml's "webrtc" input); otherwise the usual one.
$tag = if ($env:WEBRTC_TAG) { $env:WEBRTC_TAG } else { 'webrtc-win-h265-playback' }
$zipName = 'libwebrtc-win-x64-release.zip'

flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$root = ([Uri]$package.rootUri).LocalPath
$thirdParty = Join-Path $root 'third_party'

$work = Join-Path $env:RUNNER_TEMP 'webrtc-h264'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
# A transient GitHub error should not silently switch a test build
# to software encoding. Retry the download, never a checksum failure.
for ($attempt = 1; $attempt -le 3; $attempt++) {
  gh release download $tag -R $env:GITHUB_REPOSITORY -p $zipName -p "$zipName.shasum" -D $work --clobber 2>$null
  $downloaded = $LASTEXITCODE -eq 0 -and (Test-Path "$work/$zipName") -and (Test-Path "$work/$zipName.shasum")
  if ($downloaded) { break }
  if ($attempt -lt 3) { Start-Sleep -Seconds (2 * $attempt) }
}
if (-not $downloaded) {
  if ($env:WEBRTC_TAG) { throw "No WebRTC library in the release $tag (build it first with libwebrtc.yml)" }
  Write-Warning "Could not download $tag after 3 attempts. Keeping flutter_webrtc's stock libwebrtc (H.264 on the processor)."
  $global:LASTEXITCODE = 0
  exit 0
}
$zip = Join-Path $work $zipName
$expected = ((Get-Content "$zip.shasum" -Raw).Trim() -split '\s+')[0]
$actual = (Get-FileHash $zip -Algorithm SHA256).Hash
if ($expected -ne $actual) { throw "$zipName checksum doesn't match ($actual, expected $expected)" }

# flutter_webrtc's CMake uses downloads\<zip> and the libwebrtc folder unpacked from it, if they're there.
Remove-Item -Recurse -Force (Join-Path $thirdParty 'libwebrtc'), (Join-Path $thirdParty 'downloads') -ErrorAction SilentlyContinue
New-Item -ItemType Directory (Join-Path $thirdParty 'downloads') | Out-Null
Copy-Item $zip (Join-Path $thirdParty "downloads\$zipName")
$unpacked = Join-Path $work 'unpacked'
Expand-Archive $zip $unpacked
$entries = @(Get-ChildItem $unpacked)
if ($entries.Count -eq 1 -and $entries[0].PSIsContainer) { $from = $entries[0].FullName } else { $from = $unpacked }
Move-Item $from (Join-Path $thirdParty 'libwebrtc')
if (-not (Test-Path (Join-Path $thirdParty 'libwebrtc\lib\libwebrtc.dll'))) { throw 'libwebrtc.dll missing from the library' }
Write-Host "Using our WebRTC library with hardware H.264 ($tag)."
