# Puts FFmpeg's H.265 decoder (LGPL DLLs) next to the Windows app, for computers without Windows' own (the HEVC Video
# Extensions): our libwebrtc loads them only then (native/libwebrtc/src/wmf_h265_decoder.cc). Our own build of FFmpeg
# holds only that decoder (native/ffmpeg/build.sh, 3.4 MB); if it can't be fetched, BtbN/FFmpeg-Builds' DLLs with
# every format do the same (93 MB). Run in app/ after `flutter build windows`. If neither can be fetched the app is
# built without it: such computers then watch screens in the H.264 copy.
$ErrorActionPreference = 'Stop'
$release = 'build\windows\x64\runner\Release'
$work = Join-Path $env:RUNNER_TEMP 'ffmpeg'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null

function Get-OwnBuild {
  $tag = 'ffmpeg-h265-8.1.4'
  $zipName = 'ffmpeg-h265-win64.zip'
  $sha256 = '9307158fc2da86737f2e306104f25e42dcb58254249216f218620955e8f73e7c'
  $zip = Join-Path $work $zipName
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    gh release download $tag -R $env:GITHUB_REPOSITORY -p $zipName -D $work --clobber | Out-Host
    if ($LASTEXITCODE -eq 0 -and (Test-Path $zip)) { break }
    if ($attempt -eq 3) { return $null }
    Start-Sleep -Seconds (2 * $attempt)
  }
  $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
  if ($actual -ne $sha256) {
    Write-Host "::warning::$zipName isn't the file it should be ($actual)"
    return $null
  }
  $folder = Join-Path $work 'own'
  Expand-Archive $zip -DestinationPath $folder
  return $folder
}

# The LGPL shared build of the newest FFmpeg up to 8 (not the daily one from master): the decoder knows the DLL
# names and the packet and frame layouts up to there (avcodec-60 to 62).
function Get-WholeBuild {
  $assets = (gh release view latest -R BtbN/FFmpeg-Builds --json assets | ConvertFrom-Json).assets
  $pick = $assets | Where-Object { $_.name -match '^ffmpeg-n(\d+)\.(\d+)-latest-win64-lgpl-shared-.*\.zip$' -and [int]$Matches[1] -le 8 -and [int]$Matches[1] -ge 6 } |
    Sort-Object { [int]($_.name -replace '^ffmpeg-n(\d+)\.(\d+).*', '$1') }, { [int]($_.name -replace '^ffmpeg-n(\d+)\.(\d+).*', '$2') } |
    Select-Object -Last 1
  if (-not $pick) { throw 'No LGPL shared FFmpeg build found in BtbN/FFmpeg-Builds' }
  Write-Host "FFmpeg: $($pick.name)"
  gh release download latest -R BtbN/FFmpeg-Builds -p $pick.name -D $work | Out-Host
  if ($LASTEXITCODE -ne 0) { throw 'FFmpeg download failed' }
  Expand-Archive (Join-Path $work $pick.name) -DestinationPath $work
  $bin = Get-ChildItem -Recurse -Directory $work | Where-Object { $_.Name -eq 'bin' } | Select-Object -First 1
  Get-ChildItem -Recurse -File $work -Filter 'LICENSE*' | Select-Object -First 1 |
    ForEach-Object { Copy-Item $_.FullName (Join-Path $bin.FullName 'FFMPEG-LICENSE.txt') }
  return $bin.FullName
}

$from = Get-OwnBuild
if (-not $from) {
  Write-Host '::warning::No small FFmpeg build (.github/workflows/ffmpeg.yml): the installer takes the whole one, 30 MB bigger'
  $from = Get-WholeBuild
}
# FFmpeg files from an earlier build (the build folder is kept between runs) go first.
Get-ChildItem $release -Filter '*.dll' | Where-Object { $_.Name -match '^(avcodec|avutil|swresample)-\d+\.dll$' } | Remove-Item
foreach ($name in 'avcodec-*.dll', 'avutil-*.dll', 'swresample-*.dll', 'FFMPEG-LICENSE.txt') {
  Get-ChildItem (Join-Path $from $name) -ErrorAction SilentlyContinue | Copy-Item -Destination $release
}
$ours = Get-ChildItem $release -Filter '*.dll' | Where-Object { $_.Name -match '^(avcodec|avutil|swresample)-' }
$ours | ForEach-Object { Write-Host "  $($_.Name) $([math]::Round($_.Length / 1MB, 1)) MB" }
if (-not ($ours | Where-Object { $_.Name -like 'avcodec-*' })) { throw "No avcodec DLL in $from" }
