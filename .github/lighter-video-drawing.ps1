# Makes flutter_webrtc's Windows video drawing (common/cpp/src/flutter_video_renderer.cc) lighter while watching a
# stream: it converted each frame to RGBA while holding the lock the decoder needs to hand over the next frame, so
# decoding waited for every conversion (a few ms a frame at 1440p), and a frame drawn twice was converted twice. Now
# the frame is taken under the lock and converted outside it, once. Run in app/ after `flutter pub get` (after
# use-webrtc-h264.ps1, which runs it). If flutter_webrtc's code has changed, it warns and leaves it as it is.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$root = ([Uri]$package.rootUri).LocalPath
$source = Join-Path $root 'common\cpp\src\flutter_video_renderer.cc'
$header = Join-Path $root 'common\cpp\include\flutter_video_renderer.h'
if (-not (Test-Path $source) -or -not (Test-Path $header)) {
  Write-Host "::warning::flutter_webrtc's video renderer not found: drawing stays as it was."
  exit 0
}

$code = Get-Content $source -Raw
$h = Get-Content $header -Raw
if ($h.Contains('EncodableMap TextureCounts() const')) {
  Write-Host 'Video drawing already patched.'
  exit 0
}
$start = $code.IndexOf('const FlutterDesktopPixelBuffer* FlutterVideoRenderer::CopyPixelBuffer(')
$end = $code.IndexOf('void FlutterVideoRenderer::OnFrame(')
$member = 'mutable std::shared_ptr<uint8_t[]> rgb_buffer_;'
# The Windows runner can restore the previous drawing patch in its pub cache.
$cached = $code.Contains('converted_ = frame;') -and $h.Contains('converted_;')
if ($start -lt 0 -or $end -le $start -or (-not $cached -and -not $code.Contains('frame_->ConvertToARGB(')) -or -not $h.Contains($member)) {
  throw "Unknown renderer: start=$start end=$end member=$($h.Contains($member)) cached=$cached"
}

$copy = @'
const FlutterDesktopPixelBuffer* FlutterVideoRenderer::CopyPixelBuffer(
    size_t width,
    size_t height) const {
  // Destinova: the frame is taken under the lock and converted outside it, so the decoder never waits for the
  // conversion, and a frame already converted isn't converted again. Only the raster thread uses rgb_buffer_.
  mutex_.lock();
  scoped_refptr<RTCVideoFrame> frame = frame_;
  std::shared_ptr<FlutterDesktopPixelBuffer> pixel_buffer = pixel_buffer_;
  mutex_.unlock();
  if (!pixel_buffer.get() || !frame.get()) {
    return nullptr;
  }
  if (frame.get() == converted_.get() && rgb_buffer_ && pixel_buffer->buffer) {
    return pixel_buffer.get();
  }
  if (!rgb_buffer_ || pixel_buffer->width != size_t(frame->width()) ||
      pixel_buffer->height != size_t(frame->height())) {
    size_t buffer_size = (size_t(frame->width()) * size_t(frame->height())) * 4;
    rgb_buffer_.reset(new uint8_t[buffer_size]);
    pixel_buffer->width = frame->width();
    pixel_buffer->height = frame->height();
  }
  frame->ConvertToARGB(RTCVideoFrame::Type::kABGR, rgb_buffer_.get(), 0,
                       static_cast<int>(pixel_buffer->width),
                       static_cast<int>(pixel_buffer->height));
  pixel_buffer->buffer = rgb_buffer_.get();
  converted_ = frame;
  return pixel_buffer.get();
}


'@
$code = $code.Substring(0, $start) + $copy + $code.Substring($end)

# The picture's buffer description was made anew, without the lock, on the first frame after each new track, while
# the raster thread could be drawing from the old one (freed under it): made once now, under the lock.
$first = @'
    pixel_buffer_.reset(new FlutterDesktopPixelBuffer());
    pixel_buffer_->width = 0;
    pixel_buffer_->height = 0;
'@
$firstOnce = @'
    // Destinova: made once, under the lock (the raster thread reads it in CopyPixelBuffer).
    mutex_.lock();
    if (!pixel_buffer_) {
      pixel_buffer_.reset(new FlutterDesktopPixelBuffer());
      pixel_buffer_->width = 0;
      pixel_buffer_->height = 0;
    }
    mutex_.unlock();
'@
$first = $first.Replace("`r`n", "`n")
$firstOnce = $firstOnce.Replace("`r`n", "`n")
$lf = $code.Replace("`r`n", "`n")
if ($cached) {
  Write-Host 'Video drawing: keeping the cached pixel buffer setup.'
} elseif ($lf.Contains($first)) {
  $code = $lf.Replace($first, $firstOnce)
  Write-Host "Video drawing: the picture's buffer is made once, under the lock."
} else {
  Write-Host "::warning::flutter_webrtc's first-frame code has changed: its buffer is made as before."
}
if (-not $cached) {
  $h = $h.Replace($member, $member + "`n  mutable scoped_refptr<RTCVideoFrame> converted_;  // Destinova: the frame in rgb_buffer_")
}
# Measure distinct frames supplied to Flutter, excluding repeat texture reads.
# OnFrame and CopyPixelBuffer run on different threads. Read both counters
# from the plugin's platform thread, which owns the renderer map.
$plugin = Join-Path $root 'common\cpp\src\flutter_webrtc.cc'
$methods = Get-Content $plugin -Raw
$dispatch = '  } else if (method_call.method_name().compare("createVideoRenderer") == 0) {'
if (-not $methods.Contains('destinovaTextureCounts') -and $methods.Contains($dispatch) -and
    $code.Contains('  frame_ = frame;') -and $h.Contains('  int64_t texture_id()') -and
    $h.Contains('  void CreateVideoRendererTexture(')) {
  $fields = @'
  mutable std::atomic<int64_t> copied_{0};
  std::atomic<int64_t> received_{0};
  int64_t texture_id()
'@
  $counts = @'
  EncodableMap TextureCounts() const {
    EncodableMap counts;
    for (const auto& entry : renderers_) {
      const auto* renderer = entry.second.get();
      counts[EncodableValue(std::to_string(entry.first))] = EncodableValue(EncodableList{
          EncodableValue(renderer->received_.load()), EncodableValue(renderer->copied_.load())});
    }
    return counts;
  }
  void CreateVideoRendererTexture(
'@
  $handler = @'
  } else if (method_call.method_name().compare("destinovaTextureCounts") == 0) {
    result->Success(EncodableValue(TextureCounts()));
'@
  $h = "#include <atomic>`n" + $h.Replace('  int64_t texture_id()', $fields).Replace('  void CreateVideoRendererTexture(', $counts)
  $code = $code.Replace('  frame_ = frame;', "  frame_ = frame;`n  ++received_;").Replace('  converted_ = frame;', "  converted_ = frame;`n  ++copied_;")
  Set-Content $plugin ($methods.Replace($dispatch, $handler + "`n" + $dispatch)) -NoNewline
}
if (-not $h.Contains('EncodableMap TextureCounts() const') -or -not $code.Contains('++received_;') -or -not $code.Contains('++copied_;')) {
  throw 'Video frame counters missing from Windows renderer'
}
Set-Content $source $code -NoNewline
Set-Content $header $h -NoNewline
Write-Host "Video drawing: frames converted outside the decoder's lock, once each."
