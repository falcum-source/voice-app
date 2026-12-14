# Puts our own screen-sound capture (native/flutter_webrtc) in place of flutter_webrtc's Windows one. flutter_webrtc
# sends every app's sound but this one's, on every device; ours sends the sound of the apps playing on the call's
# output device, so a mixer such as Elgato Wave Link (which plays your microphone and the call back to your
# headphones) isn't heard in the stream. Run in app/ after `flutter pub get` (after use-webrtc-h264.ps1, which runs
# it) and before shorter-screen-sound-delay.ps1. If flutter_webrtc's capturer has changed, it warns and keeps theirs.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$windows = Join-Path ([Uri]$package.rootUri).LocalPath 'windows'
$header = Join-Path $windows 'application_loopback_capturer.h'
$factory = Join-Path $windows 'loopback_capturer_factory.cc'
if (-not (Test-Path $header) -or -not (Test-Path $factory)) {
  Write-Host "::warning::flutter_webrtc's screen-sound capture isn't there: the screen's sound is captured its own way."
  exit 0
}
# Ours keeps the same class and the one setting its factory uses (SetTargetProcessId).
$theirs = Get-Content $header -Raw
$factoryCode = Get-Content $factory -Raw
if ($theirs -notmatch 'class ApplicationLoopbackCapturer : public LoopbackCapturer' -or
    $theirs -notmatch 'void SetTargetProcessId\(DWORD pid\)' -or
    ($factoryCode -replace 'SetTargetProcessId', '') -match 'cap->\w+\(') {
  Write-Host "::warning::flutter_webrtc's screen-sound capture has changed: the screen's sound keeps every app's sound."
  exit 0
}
$ours = Join-Path $PSScriptRoot '..\native\flutter_webrtc'
Copy-Item (Join-Path $ours 'application_loopback_capturer.h') $header -Force
Copy-Item (Join-Path $ours 'loopback_buffer.h') (Join-Path $windows 'loopback_buffer.h') -Force
Copy-Item (Join-Path $ours 'application_loopback_capturer.cc') (Join-Path $windows 'application_loopback_capturer.cc') -Force
Write-Host "Screen sound: the apps on the call's output device (native/flutter_webrtc)."
