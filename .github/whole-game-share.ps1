# Lets the Windows app tell WebRTC to keep a shared screen's sharpness and frame rate both ("maintain-framerate-and-
# resolution"): flutter_webrtc's Windows code (common/cpp/src/flutter_peerconnection.cc) only takes the older name
# "disabled" for it and ignores the one its own Dart side sends. voice.dart uses it for Fast games encoded on the
# graphics card: WebRTC counts the time a frame spends in the graphics card's encoder as processor load, and while a
# game kept the card busy it took that for an overloaded processor and dropped the shared game to a fraction of its
# size within seconds. Run in app/ after `flutter pub get`. If flutter_webrtc's code has changed, it warns and leaves
# it as it is.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$file = Join-Path ([Uri]$package.rootUri).LocalPath 'common\cpp\src\flutter_peerconnection.cc'
if (-not (Test-Path $file)) {
  Write-Host "::warning::$file not found: a shared game can still be lowered when the computer is busy."
  exit 0
}

$code = Get-Content $file -Raw
$old = 'degradationPreference == "disabled")'
if (([regex]::Matches($code, [regex]::Escape($old))).Count -ne 1) {
  Write-Host "::warning::flutter_webrtc's degradation preferences have changed: a shared game can still be lowered when the computer is busy."
  exit 0
}
$code = $code.Replace($old, 'degradationPreference == "disabled" || degradationPreference == "maintain-framerate-and-resolution")')
Set-Content $file $code -NoNewline
Write-Host 'Shared screens: "maintain-framerate-and-resolution" understood.'
