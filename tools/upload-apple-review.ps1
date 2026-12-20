# Run from Windows PowerShell. Upload only product-named PNGs from the chosen folder.
param(
    [Parameter(Mandatory=$true)][string]$Server,
    [Parameter(Mandatory=$true)][string]$Folder
)
$ErrorActionPreference = 'Stop'
if ($Server -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$') { throw 'Enter the server host name or IPv4 address.' }
$files = @(Get-ChildItem -LiteralPath $Folder -File | Where-Object {
    $_.Name -cmatch '^(bundle|style)_[a-z0-9_]+\.png$' -and
    -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
})
if (!$files.Count) { throw 'No product PNGs found. Use names like bundle_glow.png.' }
foreach ($file in $files) {
    if ($file.Length -gt 10MB) { throw "Image too large: $($file.Name)" }
    Write-Output $file.Name
}
$hostNameOrIp = "root@$Server"
$target = '/var/lib/destinova/live/apple-review'
$stage = '/root/destinova-screens-' + [guid]::NewGuid().ToString('N')
ssh $hostNameOrIp "install -d -m 700 $stage && install -d -o root -g destinova -m 750 $target"
if ($LASTEXITCODE) { throw 'Could not prepare the screenshot folders.' }
$paths = @($files.FullName)
scp @paths "${hostNameOrIp}:$stage/"
if ($LASTEXITCODE) { throw "Upload failed. Inspect $stage on the server." }
# Make each file visible to the worker only after the transfer is complete.
ssh $hostNameOrIp "set -e; cd $stage; for f in *.png; do chown root:destinova `$f; chmod 640 `$f; mv `$f $target/; done; rmdir $stage"
if ($LASTEXITCODE) { throw "Could not install screenshots. Inspect $stage on the server." }
Write-Output "Transferred $($files.Count) screenshots. Check the draft status under Admin > Cards."
