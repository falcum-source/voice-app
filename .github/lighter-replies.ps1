# Makes flutter_webrtc's replies and events on Windows lighter. The speaking rings, a stream's statistics and the check
# for lost sound ask for the connection's whole report, up to a few times a second, and each report was copied whole
# seven times on its way to the app: four times while it was put together, and three to hand it from WebRTC's thread to
# the window's. Now it's copied once. What the app gets is the same. And the lists the library hands over are freed (see the
# end). Run in app/ after `flutter pub get` (after use-webrtc-h264.ps1, which runs it). If flutter_webrtc's code has
# changed, it stops the build: look at it again then.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$root = ([Uri]$package.rootUri).LocalPath

# Each change: the plugin's text, how many times it's there, and what it becomes. $from and $to: only between these.
function Update-Source([string]$path, [string]$done, [object[]]$changes, [string]$from, [string]$to) {
  $file = Join-Path $root $path
  if (-not (Test-Path $file)) { throw "flutter_webrtc's $path not found" }
  # The Windows runner can restore a patched plugin from its pub cache.
  $code = (Get-Content $file -Raw).Replace("`r`n", "`n")
  if ($code.Contains($done)) {
    Write-Host "Lighter replies: $path already patched."
    return
  }
  $start = if ($from) { $code.IndexOf($from) } else { 0 }
  $end = if ($to) { $code.IndexOf($to) } else { $code.Length }
  if ($start -lt 0 -or $end -le $start) { throw "Unexpected code in flutter_webrtc's ${path}: start=$start end=$end" }
  $part = $code.Substring($start, $end - $start)
  foreach ($change in $changes) {
    $count = [regex]::Matches($part, [regex]::Escape($change.Old)).Count
    if ($count -ne $change.Count) {
      throw "Unexpected code in flutter_webrtc's ${path}: '$($change.Old)' is there $count times, not $($change.Count)"
    }
    $part = $part.Replace($change.Old, $change.New)
  }
  Set-Content $file ($code.Substring(0, $start) + $part + $code.Substring($end)) -NoNewline
  Write-Host "Lighter replies: patched $path."
}

Update-Source 'windows\task_runner_windows.cc' 'tasks_.push(std::move(task));' @(
  @{ Count = 1; Old = 'tasks_.push(task);'; New = 'tasks_.push(std::move(task));' }
)

# A captured value is copied with every copy of its task (also when the task is moved, as it was captured const).
# Sharing it leaves one copy, needed because the caller keeps its own.
$share = 'auto shared = std::make_shared<const EncodableValue>'
Update-Source 'common\cpp\src\flutter_common.cc' $share @(
  @{ Count = 1; Old = 'task_runner_->EnqueueTask([result, val]() { result->Success(val); });'
    New = "$share(val);`n      task_runner_->EnqueueTask([result, shared]() { result->Success(*shared); });" }
  @{ Count = 1; Old = 'task_runner_->EnqueueTask([weak_sink, event]() {'
    New = "$share(event);`n       task_runner_->EnqueueTask([weak_sink, shared]() {" }
  @{ Count = 1; Old = "if (sink) {`n          sink->Success(event);"; New = "if (sink) {`n          sink->Success(*shared);" }
)

# EncodableValue(x) copies x, also when it's moved in (Flutter's constructor passes it on by name); assigning moves it.
Update-Source 'common\cpp\src\flutter_peerconnection.cc' 'list.back() = statsToMap(reports[i]);' @(
  @{ Count = 1; Old = '= EncodableValue(values);'; New = '= std::move(values);' }
  @{ Count = 3; Old = 'EncodableList list;'; New = 'EncodableList list; list.reserve(reports.size());' }
  @{ Count = 3; Old = 'list.push_back(EncodableValue(statsToMap(reports[i])));'
    New = 'list.emplace_back(); list.back() = statsToMap(reports[i]);' }
  @{ Count = 3; Old = '= EncodableValue(list);'; New = '= std::move(list);' }
  @{ Count = 3; Old = 'result_ptr->Success(EncodableValue(params));'
    New = 'EncodableValue reply; reply = std::move(params); result_ptr->Success(reply);' }
) -from 'EncodableMap statsToMap(' -to 'void FlutterPeerConnection::MediaStreamAddTrack('

# Every list the WebRTC library hands the plugin (a report, each of its entries, senders, codecs, a preview in the share
# picker) stayed in memory until the app closed: this header, compiled into the plugin, let go of what's in a list but
# not of the list itself. In a call that was about 3 KB with every report, four times a second with five others: some
# 45 MB an hour. The library is the same file; both sides use Windows' one heap, so the plugin may free them. A copied
# empty list has no address set, which is why the size is looked at first.
$file = Join-Path $root 'third_party\libwebrtc\include\base\portable.h'
$changes = @(
  @{ Old = "    for (size_t i = 0; i < m_size; ++i) {`n      destroy(&m_array[i]);`n    }`n    m_size = 0;`n"
     New = "    if (m_size != 0) delete[] m_array;`n    m_array = 0;`n    m_size = 0;`n" }
  # A list that's moved has one owner.
  @{ Old = "  vector(move_ref mr) : m_array(mr.m_ref.m_array), m_size(mr.m_ref.m_size) {}`n"
     New = "  vector(move_ref mr) : m_array(mr.m_ref.m_array), m_size(mr.m_ref.m_size) {`n    mr.m_ref.m_array = 0;`n    mr.m_ref.m_size = 0;`n  }`n" }
)
$code = if (Test-Path $file) { (Get-Content $file -Raw).Replace("`r`n", "`n") } else { '' }
if ($code.Contains('delete[] m_array;')) {
  Write-Host 'Lighter replies: lists from the WebRTC library are already freed.'
  exit 0
}
if ($changes | Where-Object { [regex]::Matches($code, [regex]::Escape($_.Old)).Count -ne 1 }) {
  # (Also with flutter_webrtc's own library, which the build fetches itself when ours couldn't be downloaded.)
  Write-Host "::warning::The WebRTC library's portable.h isn't there or has changed: each report in a call stays in memory."
  exit 0
}
foreach ($change in $changes) { $code = $code.Replace($change.Old, $change.New) }
Set-Content $file $code -NoNewline
Write-Host 'Lighter replies: lists from the WebRTC library are freed.'
