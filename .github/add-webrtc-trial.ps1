# Test apps only: adds trial WebRTC libraries, to compare with the usual one on the same computer (Settings →
# Performance picks one, used from the next start; see app/windows/runner/webrtc_library.h). They're the libraries in
# the releases named in $env:WEBRTC_TRIAL_TAG (space or comma separated; built from branches with libwebrtc.yml) and go
# in webrtc-trial\, webrtc-trial-2\, ... next to the app, in that order. A release that doesn't exist is skipped. Run in
# app/ after `flutter build windows`.
$ErrorActionPreference = 'Stop'
$release = 'build\windows\x64\runner\Release'
# The build folder is cached between runs: never keep an older build's trial libraries.
Get-ChildItem $release -Directory -Filter 'webrtc-trial*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force
Remove-Item (Join-Path $release 'webrtc-usual-test.txt') -Force -ErrorAction SilentlyContinue
$tags = @(($env:WEBRTC_TRIAL_TAG -split '[\s,]+') | Where-Object { $_ })
if ($tags.Count -eq 0) { Write-Host 'No trial WebRTC library asked for.'; exit 0 }
$zipName = 'libwebrtc-win-x64-release.zip'

# What each library should fix, shown under its choice: from .github/webrtc-libraries.json (key: the release tag),
# else "To test:" in the release's notes (libwebrtc.yml's "test" input).
$tests = Get-Content (Join-Path $PSScriptRoot 'webrtc-libraries.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
function Get-TestNote($releaseTag) {
  if ($tests -and $tests.$releaseTag) { return [string]$tests.$releaseTag }
  $body = gh release view $releaseTag -R $env:GITHUB_REPOSITORY --json body --jq .body 2>$null
  $global:LASTEXITCODE = 0
  if ($body -and (($body -join "`n") -match '(?m)^To test: (.+)$')) { return $Matches[1].Trim() }
  return ''
}

$added = 0
foreach ($tag in $tags) {
  $work = Join-Path $env:RUNNER_TEMP "webrtc-trial-$tag"
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
  New-Item -ItemType Directory $work | Out-Null
  gh release download $tag -R $env:GITHUB_REPOSITORY -p $zipName -p "$zipName.shasum" -D $work 2>$null
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $work $zipName))) {
    Write-Host "No $tag library: skipped."
    $global:LASTEXITCODE = 0
    continue
  }
  $zip = Join-Path $work $zipName
  $expected = ((Get-Content "$zip.shasum" -Raw).Trim() -split '\s+')[0]
  $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
  if ($expected -ne $actual) { throw "$tag's $zipName checksum doesn't match ($actual, expected $expected)" }
  $unpacked = Join-Path $work 'unpacked'
  Expand-Archive $zip $unpacked
  $dll = Get-ChildItem $unpacked -Recurse -Filter libwebrtc.dll | Select-Object -First 1
  if (-not $dll) { throw "libwebrtc.dll missing from $tag" }

  $added++
  $dest = Join-Path $release $(if ($added -eq 1) { 'webrtc-trial' } else { "webrtc-trial-$added" })
  New-Item -ItemType Directory $dest | Out-Null
  Copy-Item $dll.FullName (Join-Path $dest 'libwebrtc.dll')
  # What the app shows for it: the release and the commit it was built from (from the release's notes).
  # Joined into one text: several lines come as a list, and -match on a list doesn't fill $Matches.
  # GitHub sometimes doesn't find it for a moment. The library is here already, so that never fails the build.
  $notes = ''
  foreach ($wait in 0, 5, 15) {
    Start-Sleep -Seconds $wait
    $notes = (gh release view $tag -R $env:GITHUB_REPOSITORY --json body --jq .body) -join "`n"
    if ($LASTEXITCODE -eq 0) { break }
  }
  $global:LASTEXITCODE = 0
  $commit = if ($notes -match 'built from ([0-9a-f]{7,})') { " (built from $($Matches[1]))" } else { '' }
  Set-Content (Join-Path $dest 'name.txt') "$tag$commit" -NoNewline
  Set-Content (Join-Path $dest 'test.txt') (Get-TestNote $tag) -NoNewline
  if ((Get-FileHash $dll.FullName).Hash -eq (Get-FileHash (Join-Path $release 'libwebrtc.dll')).Hash) {
    Write-Host "::warning::$tag's library is the same file as the usual one."
  }
  Write-Host "Added trial WebRTC library $added`: $tag$commit"
}
if ($added -gt 0) {
  $usualTag = if ($env:WEBRTC_TAG) { $env:WEBRTC_TAG } else { 'webrtc-win-h265-playback' }
  Set-Content (Join-Path $release 'webrtc-usual-test.txt') (Get-TestNote $usualTag) -NoNewline
}
