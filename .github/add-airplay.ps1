# Only the Windows test installer contains the receiver. Keep this release and
# checksum paired with the on-demand live download in app/lib/airplay_io.dart.
$ErrorActionPreference = 'Stop'
if ($env:TEST_APP -ne 'true') { throw 'AirPlay bundling is test-only' }
$dir = Join-Path (Resolve-Path 'build/windows/x64/runner/Release').Path 'airplay'
$release = 'https://github.com/mbologna/uxplay-windows/releases/download/v1.0.2%2Bup1.73.7'
function Get-VerifiedReceiverFile($name, $file, $digest) {
  curl.exe --fail --location --silent --show-error --retry 3 "$release/$name" --output $file
  if ($LASTEXITCODE -ne 0 -or (Get-FileHash $file -Algorithm SHA256).Hash -ne $digest) {
    throw "Failed to verify $name"
  }
}
$zip = Join-Path $env:RUNNER_TEMP 'uxplay-windows.zip'
Get-VerifiedReceiverFile 'uxplay-windows.zip' $zip 'b9baf27fca39fdf7ad8f1593b4011fbd765155f2b64ca16758e0523498ee3e02'
Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
$source = 'UxPlay-1.73.7-source.tar.gz'
Get-VerifiedReceiverFile $source (Join-Path $dir $source) '65feb8732de666a7161a9e562aa603a7f5fe0ebb890c2a30c5e1a9c85c76309f'
Copy-Item 'build/windows/x64/runner/Release/destinova_discovery.dll' "$dir/bin/dnssd.dll"
Copy-Item 'windows/runner/airplay_discovery.cpp' $dir
Copy-Item 'windows/runner/airplay_controls.h','windows/runner/mirror_motion.h','windows/runner/mirror_clip.h','windows/runner/mirror_recorder.h' $dir
foreach ($file in 'bin/uxplay.exe','bin/gst-inspect-1.0.exe','bin/dnssd.dll','LICENSE-UxPlay.txt','lib/gstreamer-1.0/libgstd3d11.dll') {
  if (-not (Test-Path "$dir/$file")) { throw "Missing $file" }
}
# Verify UxPlay can resolve its entire discovery interface before packaging.
$dll = [Runtime.InteropServices.NativeLibrary]::Load("$dir/bin/dnssd.dll")
try {
  foreach ($export in 'DNSServiceRegister','DNSServiceRefDeallocate','TXTRecordCreate','TXTRecordSetValue',
      'TXTRecordGetLength','TXTRecordGetBytesPtr','TXTRecordDeallocate') {
    [void][Runtime.InteropServices.NativeLibrary]::GetExport($dll, $export)
  }
} finally {
  [Runtime.InteropServices.NativeLibrary]::Free($dll)
}
