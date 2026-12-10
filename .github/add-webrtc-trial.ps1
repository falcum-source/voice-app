# Test apps only: adds a second WebRTC library, to compare with the usual one on the same computer (Settings →
# Performance picks one, used from the next start; see app/windows/runner/webrtc_library.h). It's the library in the
# release $env:WEBRTC_TRIAL_TAG (by default webrtc-win-h264-next, built from a branch with libwebrtc.yml) and goes in
# webrtc-trial\ next to the app. Run in app/ after `flutter build windows`. Without that release, nothing is added.
$ErrorActionPreference = 'Stop'
$release = 'build\windows\x64\runner\Release'
$dest = Join-Path $release 'webrtc-trial'
# The build folder is cached between runs: never keep an older build's trial library.
Remove-Item -Recurse -Force $dest -ErrorAction SilentlyContinue
$tag = $env:WEBRTC_TRIAL_TAG
if (-not $tag) { Write-Host 'No trial WebRTC library asked for.'; exit 0 }
$zipName = 'libwebrtc-win-x64-release.zip'

$work = Join-Path $env:RUNNER_TEMP 'webrtc-trial'
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
gh release download $tag -R $env:GITHUB_REPOSITORY -p $zipName -p "$zipName.shasum" -D $work 2>$null
if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $work $zipName))) {
  Write-Host "No $tag library: the test app has only the usual one."
  $global:LASTEXITCODE = 0
  exit 0
}
$zip = Join-Path $work $zipName
$expected = ((Get-Content "$zip.shasum" -Raw).Trim() -split '\s+')[0]
$actual = (Get-FileHash $zip -Algorithm SHA256).Hash
if ($expected -ne $actual) { throw "$zipName checksum doesn't match ($actual, expected $expected)" }
$unpacked = Join-Path $work 'unpacked'
Expand-Archive $zip $unpacked
$dll = Get-ChildItem $unpacked -Recurse -Filter libwebrtc.dll | Select-Object -First 1
if (-not $dll) { throw "libwebrtc.dll missing from $tag" }

New-Item -ItemType Directory $dest | Out-Null
Copy-Item $dll.FullName (Join-Path $dest 'libwebrtc.dll')
# What the app shows for it: the release and the commit it was built from (from the release's notes).
$notes = gh release view $tag -R $env:GITHUB_REPOSITORY --json body --jq .body
$commit = if ($notes -match 'built from ([0-9a-f]{7,})') { " (built from $($Matches[1]))" } else { '' }
Set-Content (Join-Path $dest 'name.txt') "$tag$commit" -NoNewline
# What each library should fix, shown under its choice: the trial's in test.txt, the usual one's (build.yml's "webrtc"
# input, else webrtc-win-h264) in usual-test.txt. From .github/webrtc-libraries.json, else "To test:" in the release's
# notes (libwebrtc.yml's "test" input).
$tests = Get-Content (Join-Path $PSScriptRoot 'webrtc-libraries.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
function Get-TestNote($releaseTag) {
  if ($tests -and $tests.$releaseTag) { return [string]$tests.$releaseTag }
  $body = gh release view $releaseTag -R $env:GITHUB_REPOSITORY --json body --jq .body 2>$null
  $global:LASTEXITCODE = 0
  if ($body -and (($body -join "`n") -match '(?m)^To test: (.+)$')) { return $Matches[1].Trim() }
  return ''
}
$usualTag = if ($env:WEBRTC_TAG) { $env:WEBRTC_TAG } else { 'webrtc-win-h264' }
Set-Content (Join-Path $dest 'test.txt') (Get-TestNote $tag) -NoNewline
Set-Content (Join-Path $dest 'usual-test.txt') (Get-TestNote $usualTag) -NoNewline
if ((Get-FileHash $dll.FullName).Hash -eq (Get-FileHash (Join-Path $release 'libwebrtc.dll')).Hash) {
  Write-Host "::warning::$tag's library is the same file as the usual one."
}
Write-Host "Added the trial WebRTC library: $tag$commit"
