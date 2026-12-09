# Puts FFmpeg's H.265 decoder (LGPL DLLs from BtbN/FFmpeg-Builds) next to the Windows app, for computers without
# Windows' own (the HEVC Video Extensions): our libwebrtc loads them only then (native/libwebrtc/src/
# wmf_h265_decoder.cc). Run in app/ after `flutter build windows`. If it can't be fetched the app is built without
# it: such computers then watch screens in the H.264 copy.
$ErrorActionPreference = 'Stop'
$release = 'build\windows\x64\runner\Release'
$work = Join-Path $env:RUNNER_TEMP 'ffmpeg'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null

# The LGPL shared build of the newest FFmpeg up to 8 (not the daily one from master): the decoder knows the DLL
# names and the packet and frame layouts up to there (avcodec-60 to 62).
$assets = (gh release view latest -R BtbN/FFmpeg-Builds --json assets | ConvertFrom-Json).assets
$pick = $assets | Where-Object { $_.name -match '^ffmpeg-n(\d+)\.(\d+)-latest-win64-lgpl-shared-.*\.zip$' -and [int]$Matches[1] -le 8 -and [int]$Matches[1] -ge 6 } |
  Sort-Object { [int]($_.name -replace '^ffmpeg-n(\d+)\.(\d+).*', '$1') }, { [int]($_.name -replace '^ffmpeg-n(\d+)\.(\d+).*', '$2') } |
  Select-Object -Last 1
if (-not $pick) { throw 'No LGPL shared FFmpeg build found in BtbN/FFmpeg-Builds' }
Write-Host "FFmpeg: $($pick.name)"
gh release download latest -R BtbN/FFmpeg-Builds -p $pick.name -D $work
if ($LASTEXITCODE -ne 0) { throw 'FFmpeg download failed' }
Expand-Archive (Join-Path $work $pick.name) -DestinationPath $work
$bin = Get-ChildItem -Recurse -Directory $work | Where-Object { $_.Name -eq 'bin' } | Select-Object -First 1
# FFmpeg files from an earlier build (the build folder is kept between runs) go first.
Get-ChildItem $release -Filter '*.dll' | Where-Object { $_.Name -match '^(avcodec|avutil|swresample)-\d+\.dll$' } | Remove-Item
foreach ($name in 'avcodec-*.dll', 'avutil-*.dll', 'swresample-*.dll') {
  Get-ChildItem (Join-Path $bin.FullName $name) | Copy-Item -Destination $release
}
$license = Get-ChildItem -Recurse -File $work -Filter 'LICENSE*' | Select-Object -First 1
if ($license) { Copy-Item $license.FullName (Join-Path $release 'FFMPEG-LICENSE.txt') }
Get-ChildItem $release -Filter '*.dll' | Where-Object { $_.Name -match '^(avcodec|avutil|swresample)-' } |
  ForEach-Object { Write-Host "  $($_.Name) $([math]::Round($_.Length / 1MB, 1)) MB" }
