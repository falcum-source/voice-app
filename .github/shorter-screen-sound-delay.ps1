# Shortens how long flutter_webrtc's Windows screen-sound capture (windows/application_loopback_capturer.cc) holds the
# sound back before sending it: 160 ms to start with, letting it grow to 200 ms. On top of the voice server and the
# listener's own buffer, that made a shared screen's sound play noticeably after its picture. 80 ms (growing to at most
# 120 ms) still covers Windows' usual capture hiccups (up to about 70 ms) without gaps. Run in app/ after `flutter pub
# get` (after use-webrtc-h264.ps1, which runs it). If flutter_webrtc's code has changed, it warns and leaves it as it is.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$file = Join-Path ([Uri]$package.rootUri).LocalPath 'windows\application_loopback_capturer.cc'
if (-not (Test-Path $file)) {
  Write-Host "::warning::$file not found: the screen's sound keeps flutter_webrtc's own delay."
  exit 0
}

$code = Get-Content $file -Raw
$start = 'target_prebuf\s*=\s*\d+\s*\*\s*frames_per_10ms;'
$most = 'max_buffered\s*=\s*\d+\s*\*\s*frames_per_10ms;'
if ($code -notmatch $start -or $code -notmatch $most) {
  Write-Host "::warning::flutter_webrtc's screen-sound buffer has changed: the screen's sound keeps its own delay."
  exit 0
}
$code = $code -replace $start, 'target_prebuf = 8 * frames_per_10ms;' -replace $most, 'max_buffered = 12 * frames_per_10ms;'
Set-Content $file $code -NoNewline
Write-Host "Screen sound: held back 80 ms (at most 120 ms) instead of 160 ms (at most 200 ms)."
