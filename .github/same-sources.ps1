# Lets the kept C++ build (build\windows, see build.yml) be used for what hasn't changed. MSBuild compiles a file again
# when its date, or that of a header it reads, is newer than what was compiled from it; a fresh checkout and the patched
# add-ons make every date new, so every push compiled all of it again. "save", straight after a build, notes each
# file's contents (a hash) and date. "restore", before the next one, puts the date back on every file whose contents are
# the same; any other keeps its new date and is compiled, with everything that reads it.
# A note only counts for the very build it was made after: the app's .exe in the kept tree must be the one noted.
# Run in app/, after the last script that changes an add-on.
param([Parameter(Mandatory)][ValidateSet('save', 'restore')][string]$Do)
$ErrorActionPreference = 'Stop'

$note = Join-Path 'build' 'windows' 'x64' 'same-sources.json'
$exe = Join-Path 'build' 'windows' 'x64' 'runner' 'Release' 'destinova.exe'

if ($Do -eq 'restore') {
  if (-not (Test-Path $note) -or -not (Test-Path $exe)) {
    Write-Host 'No note of what the kept build was made from: all of the C++ is compiled.'
    exit 0
  }
  $saved = Get-Content $note -Raw | ConvertFrom-Json -AsHashtable
  if ($saved.exe -ne (Get-FileHash $exe).Hash) {
    Write-Host 'The kept build is another than the one noted: all of the C++ is compiled.'
    exit 0
  }
  $same = 0
  $changed = foreach ($name in $saved.files.Keys | Sort-Object) {
    $hash, $date = $saved.files[$name]
    if ((Test-Path -LiteralPath $name) -and (Get-FileHash -LiteralPath $name).Hash -eq $hash) {
      (Get-Item -LiteralPath $name -Force).LastWriteTimeUtc = [DateTime]::new($date, 'Utc')
      $same++
    } else { $name }
  }
  Write-Host "$same sources are the same as in the kept build, $(@($changed).Count) changed or are gone."
  $changed | ForEach-Object { Write-Host "  $_" }
  exit 0
}

# The app's own code, and the add-ons the build changes (their files come with the package cache, the others' dates too).
$config = Get-Content (Join-Path '.dart_tool' 'package_config.json') -Raw | ConvertFrom-Json
$folders = @('windows', 'native', (Join-Path '..' 'native'))
$folders += $config.packages | Where-Object { $_.name -in 'flutter_webrtc', 'pasteboard' } | ForEach-Object {
  $root = ([Uri]$_.rootUri).LocalPath
  foreach ($part in 'windows', 'common', (Join-Path 'third_party' 'libwebrtc' 'include')) {
    if (Test-Path (Join-Path $root $part)) { Join-Path $root $part }
  }
}
$files = @{}
foreach ($folder in $folders) {
  # (Not in ephemeral, what Flutter makes for this build, with links to every add-on, nor what Rust builds.)
  Get-ChildItem $folder -Recurse -File -Include *.c, *.cc, *.cpp, *.h, *.hpp, *.inc |
    Where-Object FullName -NotMatch '[\\/](ephemeral|target|vendor|out)[\\/]' | ForEach-Object {
      $files[$_.FullName] = @((Get-FileHash -LiteralPath $_.FullName).Hash, $_.LastWriteTimeUtc.Ticks)
    }
}
@{ exe = (Get-FileHash $exe).Hash; files = $files } | ConvertTo-Json -Depth 4 -Compress | Set-Content $note
Write-Host "Noted $($files.Count) sources for the next build."
