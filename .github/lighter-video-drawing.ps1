# Makes flutter_webrtc's Windows video drawing (common/cpp/src/flutter_video_renderer.cc) lighter while watching a
# stream: it converted each frame to RGBA while holding the lock the decoder needs to hand over the next frame, so
# decoding waited for every conversion (a few ms a frame at 1440p), and a frame drawn twice was converted twice. Now
# the frame is taken under the lock and converted outside it, once, straight from the decoder's memory
# (native/flutter_webrtc/i420_rgba.h), and at half the size for a big stream shown small in the mini player or picture
# in picture (app/lib/ui/small_video.dart says how small). Run in app/ after `flutter pub get` (after use-webrtc-h264.ps1, which runs it).
# If flutter_webrtc's code has changed, it warns and leaves it as it is.
$ErrorActionPreference = 'Stop'

$config = Get-Content .dart_tool\package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$root = ([Uri]$package.rootUri).LocalPath
$source = Join-Path $root 'common\cpp\src\flutter_video_renderer.cc'
$header = Join-Path $root 'common\cpp\include\flutter_video_renderer.h'
$plugin = Join-Path $root 'common\cpp\src\flutter_webrtc.cc'
if (-not (Test-Path $source) -or -not (Test-Path $header)) {
  Write-Host "::warning::flutter_webrtc's video renderer not found: drawing stays as it was."
  exit 0
}

$code = Get-Content $source -Raw
$h = Get-Content $header -Raw
# The CI cache may already have the frame counters. Apply the same incremental
# change to that version and to a clean plugin after the base patch below.
function Update-TextureNotifications {
  if ($h.Contains('unread_frames_')) { return }
  $fields = '  mutable std::mutex mutex_;'
  $read = '  scoped_refptr<RTCVideoFrame> frame = frame_;'
  $write = '  frame_ = frame;'
  $wake = '  registrar_->MarkTextureFrameAvailable(texture_id_);'
  if (-not ($h.Contains($fields) -and $code.Contains($read) -and $code.Contains($write) -and $code.Contains($wake))) {
    throw 'Unexpected Windows texture notification code'
  }
  $members = @'
  mutable std::mutex mutex_;
  mutable unsigned unread_frames_ = 0;
  std::chrono::steady_clock::time_point last_retry_{};
'@
  $arrival = @'
  frame_ = frame;
  // Covered textures still receive every frame. Keep the latest picture, but
  // stop waking Flutter at video rate after six consecutive unread frames.
  // Any read restores normal delivery immediately. Retry even for static video.
  bool wake = unread_frames_ < 6;
  if (wake) {
    ++unread_frames_;
  } else {
    const auto now = std::chrono::steady_clock::now();
    if (now - last_retry_ >= std::chrono::milliseconds(100)) {
      last_retry_ = now;
      wake = true;
    }
  }
'@
  $updated = $code.Replace($read, "$read`n  unread_frames_ = 0;").Replace($write, $arrival).Replace($wake, '  if (wake) registrar_->MarkTextureFrameAvailable(texture_id_);')
  Set-Content $source $updated -NoNewline
  Set-Content $header ("#include <chrono>`n" + $h.Replace($fields, $members)) -NoNewline
  Write-Host 'Video drawing: coalescing redraws for unread textures.'
}

# Also for a plugin from the CI cache. Reads the file again: the changes above write it without keeping it here.
function Update-Conversion {
  $ours = Join-Path $PSScriptRoot '..\native\flutter_webrtc\i420_rgba.h'
  $theirs = Join-Path $root 'common\cpp\include\i420_rgba.h'
  $drawing = Get-Content $source -Raw
  $direct = @'
  const int frame_width = frame->width();
  const int frame_height = frame->height();
  // Destinova: straight from the decoder's memory, which [frame] keeps. ConvertToARGB copies the whole picture twice
  // before it converts, each time into fresh memory. It's still used for a turned picture (a phone's camera).
  const uint8_t* y = frame->DataY();
  const uint8_t* u = frame->DataU();
  const uint8_t* v = frame->DataV();
  const bool direct = frame->rotation() == RTCVideoFrame::kVideoRotation_0 && y && u && v;
  // At half the size where the stream is shown so small that it looks the same (see ShownSmall): a quarter to keep and
  // to hand to the graphics card. [width] is what Flutter gives this picture: one wider than the small box is another.
  const int64_t shown = small_.load();
  const bool half = direct && width <= static_cast<size_t>(shown >> 32) &&
                    i420_rgba::HalfIsEnough(frame_width, frame_height, static_cast<int>(shown & 0x7fffffff));
  if (frame.get() == converted_.get() && half == half_ && rgb_buffer_ && pixel_buffer->buffer) {
    return pixel_buffer.get();
  }
  const size_t made_width = static_cast<size_t>(half ? frame_width / 2 : frame_width);
  const size_t made_height = static_cast<size_t>(half ? frame_height / 2 : frame_height);
  if (!rgb_buffer_ || pixel_buffer->width != made_width || pixel_buffer->height != made_height) {
    rgb_buffer_.reset(new uint8_t[made_width * made_height * 4]);
    pixel_buffer->width = made_width;
    pixel_buffer->height = made_height;
  }
  if (half) {
    i420_rgba::ConvertHalf(y, frame->StrideY(), u, frame->StrideU(), v, frame->StrideV(), rgb_buffer_.get(),
                           frame_width, frame_height);
  } else if (direct) {
    i420_rgba::Convert(y, frame->StrideY(), u, frame->StrideU(), v, frame->StrideV(), rgb_buffer_.get(),
                       frame_width, frame_height);
  } else {
    frame->ConvertToARGB(RTCVideoFrame::Type::kABGR, rgb_buffer_.get(), 0, frame_width, frame_height);
  }
  half_ = half;
  // Shown bigger while this was made: whoever said so may not have seen yet that it's the half-size one.
  if (half && small_.load() != shown) AgainIfHalf();

'@
  # A cached plugin patched by a later version of this script, after a change to it was taken back: its code and its
  # header belong together, and ours may lack what that code calls. Both stay as they are.
  $patched = $drawing.Contains('i420_rgba::ConvertHalf(')
  if ($patched -and -not $drawing.Replace("`r", '').Contains($direct.Replace("`r", ''))) {
    Write-Host "::warning::flutter_webrtc's pictures are converted by another version of this script: left as it is."
    return
  }
  # Only when it's another one: a newer file is compiled again.
  if (-not (Test-Path $theirs) -or (Get-FileHash $ours).Hash -ne (Get-FileHash $theirs).Hash) {
    Copy-Item $ours $theirs -Force
  }
  if ($patched) { return }
  $include = '#include "flutter_video_renderer.h"'
  # From "converted already" to the picture handed over: this script's own code, whichever version of it.
  $first = '  if (frame.get() == converted_.get() && rgb_buffer_ && pixel_buffer->buffer) {'
  $last = '  pixel_buffer->buffer = rgb_buffer_.get();'
  $from = $drawing.IndexOf($first)
  $to = $drawing.IndexOf($last)
  $counted = '  mutable std::atomic<int64_t> copied_{0};'
  $counts = '  EncodableMap TextureCounts() const {'
  $member = '  int64_t texture_id()'
  $dispatch = '  } else if (method_call.method_name().compare("destinovaTextureCounts") == 0) {'
  $renderer = Get-Content $header -Raw
  $calls = Get-Content $plugin -Raw
  if ($from -lt 0 -or $to -le $from -or -not ($drawing.Contains($include) -and $renderer.Contains($counted) -and
      $renderer.Contains($counts) -and $renderer.Contains($member) -and $calls.Contains($dispatch))) {
    throw 'Unexpected Windows picture conversion code'
  }
  $fields = @'
  // Destinova: how wide the mini player or picture in picture shows its stream (see
  // FlutterVideoRendererManager::ShownSmall): the box in Flutter's units << 32 | in the screen's pixels, 0 for none.
  static inline std::atomic<int64_t> small_{0};
  mutable std::atomic<bool> half_{false};  // the picture in rgb_buffer_ is the half-size one
  // A picture that stands still may be shown bigger now: made again, whole.
  void AgainIfHalf() const {
    if (half_ && registrar_) registrar_->MarkTextureFrameAvailable(texture_id_);
  }
'@
  $shown = @'
  // Destinova: a stream is shown small, [pixels] of the screen's wide, in a box [box] wide in Flutter's units. 0: none.
  void ShownSmall(int pixels, int box) {
    FlutterVideoRenderer::small_ = pixels > 0 && box > 0 ? (static_cast<int64_t>(box) << 32) | pixels : 0;
    for (const auto& entry : renderers_) entry.second->AgainIfHalf();
  }
'@
  $handler = @'
  } else if (method_call.method_name().compare("destinovaSmallVideo") == 0) {
    if (!method_call.arguments()) {
      result->Error("Bad Arguments", "Null constraints arguments received");
      return;
    }
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    ShownSmall(findInt(params, "pixels"), findInt(params, "box"));
    result->Success();
'@
  if (-not $drawing.Contains('#include "i420_rgba.h"')) {
    $drawing = $drawing.Replace($include, "$include`n`n#include `"i420_rgba.h`"")
    $from = $drawing.IndexOf($first)
    $to = $drawing.IndexOf($last)
  }
  Set-Content $header ($renderer.Replace($member, "$fields`n$member").Replace($counts, "$shown`n$counts")) -NoNewline
  Set-Content $plugin ($calls.Replace($dispatch, "$handler`n$dispatch")) -NoNewline
  # Last: this is what says that all of it is there.
  Set-Content $source ($drawing.Substring(0, $from) + $direct + $drawing.Substring($to)) -NoNewline
  Write-Host "Video drawing: pictures converted straight from the decoder's memory, at half the size where shown small."
}

if ($h.Contains('EncodableMap TextureCounts() const')) {
  Update-TextureNotifications
  Update-Conversion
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
Update-TextureNotifications
Update-Conversion
Write-Host "Video drawing: frames converted outside the decoder's lock, once each."
