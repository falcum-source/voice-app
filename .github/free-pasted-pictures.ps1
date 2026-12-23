# Frees a pasted picture on Windows once it has been read. The pasteboard plugin (windows/pasteboard_plugin.cpp) makes a
# copy of the picture and left it selected in a drawing context it never deleted, so Windows couldn't free the copy: each
# pasted screenshot kept 14 MB at 2560 x 1440, 32 MB at 4K, until the app closed. Reading a bitmap's pixels (GetDIBits)
# asks for one that isn't selected anywhere, so now it isn't, and the context goes too. Run in app/ after `flutter pub
# get` (use-webrtc-h264.ps1 runs it). If the plugin's code has changed, it warns and leaves it as it is.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'pasteboard' }
$file = if ($package) { Join-Path ([Uri]$package.rootUri).LocalPath 'windows\pasteboard_plugin.cpp' }
if (-not $file -or -not (Test-Path $file)) {
  Write-Host "::warning::The pasteboard plugin's Windows code isn't there: each pasted picture may stay in memory."
  exit 0
}

$code = (Get-Content $file -Raw).Replace("`r`n", "`n")
$changes = @(
  @{ Old = "  hDC = CreateCompatibleDC(GetWindowDC(GetDesktopWindow()));`n  SelectObject(hDC, hBMP);`n"
     New = "  hDC = CreateCompatibleDC(nullptr);`n" }
  @{ Old = "  GlobalFree((HGLOBAL) lpBits);`n}"
     New = "  GlobalFree((HGLOBAL) lpBits);`n  LocalFree(pbi);`n  DeleteDC(hDC);`n}" }
)
# The Windows runner can restore a patched plugin from its pub cache.
if (-not ($changes | Where-Object { -not $code.Contains($_.New) })) {
  Write-Host 'Pasted pictures: already freed.'
  exit 0
}
foreach ($change in $changes) {
  if ([regex]::Matches($code, [regex]::Escape($change.Old)).Count -ne 1) {
    Write-Host "::warning::The pasteboard plugin's Windows code has changed: each pasted picture may stay in memory."
    exit 0
  }
  $code = $code.Replace($change.Old, $change.New)
}
Set-Content $file $code -NoNewline
Write-Host 'Pasted pictures: freed once read.'
