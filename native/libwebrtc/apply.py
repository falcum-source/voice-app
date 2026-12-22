"""Adds Destinova's hardware H.264 encoder (src/) and lighter screen capture to a webrtc-sdk/libwebrtc checkout:
python apply.py <libwebrtc dir>.

Only the Windows build changes, and only inside the library: its public headers (what flutter_webrtc compiles
against) stay as they are, so the result is a drop-in libwebrtc.dll.
"""
import os
import shutil
import sys

lib = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))

# Our H.264 encoder, and our H.265 encoder and decoder in place of the library's (which showed shared screens black
# or at about a frame a second; see wmf_h265_encoder.h and wmf_h265_decoder.h).
for name in ('wmf_frame_headers.h', 'wmf_video_io.h', 'wmf_input.h', 'wmf_frame_queue.h', 'wmf_event_pump.h',
             'wmf_encoder_feed.h', 'screen_fit.h', 'game_cursor_composer.h', 'wmf_screen_gop.h', 'screen_sharpen.h', 'wmf_rate_cap.h', 'wmf_h264_encoder.h', 'wmf_h264_encoder.cc', 'wmf_h264_factory.h', 'wmf_h264_factory.cc',
             'wmf_av1_encoder.h', 'wmf_av1_encoder.cc', 'wmf_av1_factory.h', 'wmf_av1_factory.cc', 'wmf_av1_recovery.h',
             'wmf_h265_encoder.h', 'wmf_h265_encoder.cc', 'wmf_h265_decoder.h', 'wmf_h265_decoder.cc'):
    shutil.copy2(os.path.join(here, 'src', name), os.path.join(lib, 'src', 'win', name))


def replace_once(path, old, new):
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if text.count(old) != 1:
        sys.exit(f'{path}: expected exactly one "{old[:60]}..." (found {text.count(old)}); the library changed')
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text.replace(old, new))


# Built with the Windows Media Foundation H.265 files (Windows, without the Intel Media SDK).
replace_once(os.path.join(lib, 'BUILD.gn'),
             '      "src/win/wmf_h265_factory.h",\n',
             '      "src/win/wmf_h265_factory.h",\n'
             '      "src/win/wmf_h264_encoder.cc",\n'
             '      "src/win/wmf_h264_encoder.h",\n'
             '      "src/win/screen_fit.h",\n'
             '      "src/win/game_cursor_composer.h",\n'
             '      "src/win/wmf_screen_gop.h",\n'
             '      "src/win/screen_sharpen.h",\n'
             '      "src/win/wmf_rate_cap.h",\n'
             '      "src/win/wmf_frame_headers.h",\n'
             '      "src/win/wmf_video_io.h",\n'
             '      "src/win/wmf_input.h",\n'
             '      "src/win/wmf_frame_queue.h",\n'
             '      "src/win/wmf_event_pump.h",\n'
             '      "src/win/wmf_encoder_feed.h",\n'
             '      "src/win/wmf_h264_factory.cc",\n'
             '      "src/win/wmf_h264_factory.h",\n'
             '      "src/win/wmf_av1_encoder.cc",\n'
             '      "src/win/wmf_av1_encoder.h",\n'
             '      "src/win/wmf_av1_recovery.h",\n'
             '      "src/win/wmf_av1_factory.cc",\n'
             '      "src/win/wmf_av1_factory.h",\n')
replace_once(os.path.join(lib, 'BUILD.gn'),
             '    "../media:rtc_media_base",\n',
             '    "../media:rtc_media_base",\n'
             '    "../media:rtc_simulcast_encoder_adapter",\n')

factory = os.path.join(lib, 'src', 'rtc_peerconnection_factory_impl.cc')
replace_once(factory,
             '#include "src/win/wmf_h265_factory.h"\n',
             '#include "src/win/wmf_h265_factory.h"\n#include "src/win/wmf_h264_factory.h"\n'
             '#include "src/win/wmf_av1_factory.h"\n')
replace_once(factory,
             '        webrtc::CreateWmfH265EncoderFactory(\n'
             '            webrtc::CreateBuiltinVideoEncoderFactory()),\n',
             '        webrtc::CreateWmfH265EncoderFactory(webrtc::CreateWmfAv1EncoderFactory(\n'
             '            webrtc::CreateWmfH264EncoderFactory(webrtc::CreateBuiltinVideoEncoderFactory()))),\n')
# Shared screens in H.264 decoded on the graphics card too (Windows' decoder, WebRTC's own as the fallback).
replace_once(factory,
             '        webrtc::CreateWmfH265DecoderFactory(\n'
             '            webrtc::CreateBuiltinVideoDecoderFactory()),\n',
             '        webrtc::CreateWmfH265DecoderFactory(webrtc::CreateWmfH264DecoderFactory(\n'
             '            webrtc::CreateBuiltinVideoDecoderFactory())),\n')
replace_once(os.path.join(lib, 'BUILD.gn'),
             '    "../media:rtc_simulcast_encoder_adapter",\n',
             '    "../media:rtc_simulcast_encoder_adapter",\n'
             '    "../api/video_codecs:rtc_software_fallback_wrappers",\n')
# The level the encoder writes is set by the picture's size and rate (wmf_h265_encoder.cc). What the receiver is offered:
# Main tier level 5.1 covers 1440p60 and up to 40 Mbps.
replace_once(os.path.join(lib, 'src', 'win', 'wmf_h265_factory.cc'),
             '{"level-id", "120"}})};  // Level 4.0',
             '{"level-id", "153"}})};  // Level 5.1')

# The factory asked Windows for its H.265 encoders once more before making each encoder and made none when that
# failed: WebRTC answers that, too, by sending VP8. The encoder itself now says what's wrong (its name).
replace_once(os.path.join(lib, 'src', 'win', 'wmf_h265_factory.cc'),
             '      auto encoder = WmfH265Encoder::Create(codec);\n',
             '      // Destinova: see apply.py.\n'
             '      std::unique_ptr<VideoEncoder> encoder =\n'
             '          std::make_unique<WmfH265Encoder>(codec);\n')

# Microphone clean-up in WebRTC's own code, never Windows' (the Voice Capture DSP). With these on and left to
# "automatic", WebRTC hands echo cancelling to Windows' DSP, which opens the microphone and speakers itself as a phone
# call (so Windows turns other sounds down) and polls the device at top priority every 10 ms in 16 kHz mono: with some
# USB headsets and mics (an Elgato Wave) other sounds went quieter and the mouse lagged in games during calls. Discord
# and browsers use their own clean-up the same way.
replace_once(factory,
             '  rtc_options.highpass_filter = options.highpass_filter;\n',
             '  rtc_options.highpass_filter = options.highpass_filter;\n'
             '  // Destinova: WebRTC\'s own clean-up, never the Windows Voice Capture DSP.\n'
             '  rtc_options.echo_cancellation_mode = webrtc::AudioProcessingMode::kSoftware;\n'
             '  rtc_options.noise_suppression_mode = webrtc::AudioProcessingMode::kSoftware;\n'
             '  rtc_options.auto_gain_control_mode = webrtc::AudioProcessingMode::kSoftware;\n')
# The modes above weren't always enough: the voice engine turns Windows' DSP on at startup (its default options), and
# the microphone's own options only turn it off if they arrive before the microphone opens; once it's open the switch
# is refused, and the whole call went through the DSP (other sounds turned down, though Discord didn't do it on the same
# computer). So the sound device says the DSP isn't there at all, and nothing can turn it on.
replace_once(factory,
             'void RTCPeerConnectionFactoryImpl::CreateAudioDeviceModule_w() {\n'
             '  if (!audio_device_module_) {\n',
             '#if defined(WEBRTC_WIN)\n'
             'namespace {\n'
             '// Destinova: the sound device without the Windows Voice Capture DSP (echo cancelling, noise suppression and\n'
             '// gain): WebRTC\'s own clean-up always does it, so calls never open the devices as a phone call.\n'
             'class NoPlatformEffectsAudioDevice : public webrtc::AudioDeviceModuleImpl {\n'
             ' public:\n'
             '  using webrtc::AudioDeviceModuleImpl::AudioDeviceModuleImpl;\n'
             '  bool BuiltInAECIsAvailable() const override { return false; }\n'
             '  bool BuiltInAGCIsAvailable() const override { return false; }\n'
             '  bool BuiltInNSIsAvailable() const override { return false; }\n'
             '  int32_t EnableBuiltInAEC(bool enable) override {\n'
             '    return enable ? -1 : webrtc::AudioDeviceModuleImpl::EnableBuiltInAEC(false);\n'
             '  }\n'
             '  int32_t EnableBuiltInAGC(bool enable) override { return enable ? -1 : 0; }\n'
             '  int32_t EnableBuiltInNS(bool enable) override { return enable ? -1 : 0; }\n'
             '};\n'
             '}  // namespace\n'
             '#endif\n'
             '\n'
             'void RTCPeerConnectionFactoryImpl::CreateAudioDeviceModule_w() {\n'
             '#if defined(WEBRTC_WIN)\n'
             '  // Destinova: as AudioDeviceModuleImpl::Create does, with the DSP left out (see above).\n'
             '  if (!audio_device_module_) {\n'
             '    auto device = webrtc::make_ref_counted<NoPlatformEffectsAudioDevice>(\n'
             '        env_, webrtc::AudioDeviceModule::kPlatformDefaultAudio, false);\n'
             '    if (device->CheckPlatform() == 0 && device->CreatePlatformSpecificObjects(env_) == 0 &&\n'
             '        device->AttachAudioBuffer() == 0) {\n'
             '      audio_device_module_ = device;\n'
             '      audio_device_module_->Init();\n'
             '    }\n'
             '  }\n'
             '#endif\n'
             '  if (!audio_device_module_) {\n')

# Shared windows and screens, lighter on games (a game felt laggy while shared, at the same frame rate):
# - A window is captured with Windows.Graphics.Capture where Windows has it (10 1903 and newer), not with
#   PrintWindow/BitBlt, which make the game's picture be drawn again for each captured frame. Windows 11 drops the
#   capture border where it allows; Windows 10 shows its yellow border around the shared window.
# - No "what changed" pass over each captured frame: it compares the whole picture on the processor 60 times a second,
#   and nothing here uses its result (every frame is sent whole).
capturer = os.path.join(lib, 'src', 'rtc_desktop_capturer_impl.cc')
replace_once(capturer,
             '  options.show_cursor = show_cursor;\n',
             '  options.show_cursor = show_cursor;\n'
             '  options.allow_wgc_window_capturer = true;\n'
             '  options.wgc_border_required = false;\n')
replace_once(capturer,
             '  options_.set_detect_updated_region(true);\n',
             '  options_.set_detect_updated_region(false);\n')

replace_once(capturer,
             '        capturer_ = std::make_unique<webrtc::DesktopAndCursorComposer>(\n'
             '            webrtc::DesktopCapturer::CreateScreenCapturer(options_), options_);\n',
             '        options_.set_prefer_cursor_embedded(false);\n'
             '        capturer_ = std::make_unique<GameCursorComposer>(\n'
             '            webrtc::DesktopCapturer::CreateScreenCapturer(options_), options_, nullptr);\n')

# The SDK already honours showCursor for whole screens, but always draws
# a second cursor over window captures, even when WGC omitted it.
replace_once(capturer,
             '      capturer_ = std::make_unique<webrtc::DesktopAndCursorComposer>(\n'
             '          webrtc::DesktopCapturer::CreateWindowCapturer(options_), options_);\n',
             '      options_.set_prefer_cursor_embedded(false);\n'
             '      auto window = webrtc::DesktopCapturer::CreateWindowCapturer(options_);\n'
             '      if (showCursor) {\n'
             '        capturer_ = std::make_unique<GameCursorComposer>(\n'
             '            std::move(window), options_, reinterpret_cast<HWND>(source_id_));\n'
             '      } else {\n'
             '        capturer_ = webrtc::DesktopAndCursorComposer::CreateWithoutMouseCursorMonitor(std::move(window));\n'
             '      }\n')

# Both desktop capture paths deliver I420 here, before scaling and codec selection.
replace_once(capturer, '#include "rtc_desktop_capturer_impl.h"\n',
             '#include "rtc_desktop_capturer_impl.h"\n'
             '#include <windows.h>\n'
             '#include "src/win/game_cursor_composer.h"\n'
             '#include "src/win/screen_fit.h"\n#include "src/win/screen_sharpen.h"\n')
replace_once(capturer, 'namespace libwebrtc {\n', '''namespace libwebrtc {

static void ApplyScreenFilter(webrtc::scoped_refptr<webrtc::I420Buffer>& frame) {
  wchar_t enabled[2] = {};
  if (GetEnvironmentVariableW(L"DESTINOVA_SCREEN_SHARPEN", enabled, 2) == 1) {
    if (enabled[0] == L'2')
      SharpenScreen<true>(frame->MutableDataY(), frame->StrideY(), frame->width(), frame->height());
    else if (enabled[0] == L'1')
      SharpenScreen(frame->MutableDataY(), frame->StrideY(), frame->width(), frame->height());
  }
  if (GetEnvironmentVariableW(L"DESTINOVA_SCREEN_UPSCALE", enabled, 2) != 1 || enabled[0] != L'1') return;
  const auto fit = FitScreen1440(frame->width(), frame->height());
  if (fit.width == frame->width() && fit.height == frame->height()) return;
  // Separate pool so alternating source and destination sizes do not evict each other.
  static std::mutex* lock = new std::mutex();
  static auto* pool = new webrtc::VideoFrameBufferPool(false, 6);
  webrtc::scoped_refptr<webrtc::I420Buffer> dst;
  {
    std::lock_guard<std::mutex> hold(*lock);
    dst = pool->CreateI420Buffer(fit.width, fit.height);
  }
  if (!dst) dst = webrtc::I420Buffer::Create(fit.width, fit.height);
  const int x = ((fit.width - fit.content_width) / 2) & ~1;
  const int y = ((fit.height - fit.content_height) / 2) & ~1;
  if (fit.width != fit.content_width || fit.height != fit.content_height)
    webrtc::I420Buffer::SetBlack(dst.get());
  if (libyuv::I420Scale(frame->DataY(), frame->StrideY(), frame->DataU(), frame->StrideU(),
                        frame->DataV(), frame->StrideV(), frame->width(), frame->height(),
                        dst->MutableDataY() + y * dst->StrideY() + x, dst->StrideY(),
                        dst->MutableDataU() + y / 2 * dst->StrideU() + x / 2, dst->StrideU(),
                        dst->MutableDataV() + y / 2 * dst->StrideV() + x / 2, dst->StrideV(),
                        fit.content_width, fit.content_height, libyuv::kFilterBilinear) == 0)
    frame = std::move(dst);
}
''')
# Timestamp the acquired frame before conversion and sharpening. CPU time
# spent on a particular frame must not change its presentation interval.
for indent in ('    ', '  '):
    handoff = '\n' + indent + 'OnFrame(webrtc::VideoFrame(i420_buffer_, 0, webrtc::TimeMillis(),'
    replace_once(capturer, handoff, '\n' + indent + 'ApplyScreenFilter(i420_buffer_);' +
                 handoff.replace('webrtc::TimeMillis()', 'captured_ms'))

# Captured frames, as OBS does it:
# - On a steady clock: the capturer waited a whole frame time *after* each capture, so the time a capture takes came
#   on top and a 60 fps share went out at 40-50 fps (less while a game kept the computer busy).
# - Each frame in a buffer of its own (from a pool, so nothing is allocated per frame): every frame was written into
#   the same buffer while the encoder could still be reading the one before, which tore pictures.
replace_once(capturer,
             '#include "rtc_base/logging.h"\n',
             '#include "rtc_base/logging.h"\n'
             '#include <mutex>\n'
             '#include "common_video/include/video_frame_buffer_pool.h"\n'
             '#include "rtc_base/time_utils.h"\n')
replace_once(capturer,
             'void RTCDesktopCapturerImpl::OnCaptureResult(\n',
             '// Destinova: a buffer of its own for each captured frame, from a pool shared by the capturers.\n'
             'static webrtc::scoped_refptr<webrtc::I420Buffer> NewI420Buffer(int width,\n'
             '                                                                int height) {\n'
             '  static std::mutex* lock = new std::mutex();\n'
             '  static webrtc::VideoFrameBufferPool* pool =\n'
             '      new webrtc::VideoFrameBufferPool(false, 16);\n'
             '  webrtc::scoped_refptr<webrtc::I420Buffer> buffer;\n'
             '  {\n'
             '    std::lock_guard<std::mutex> hold(*lock);\n'
             '    buffer = pool->CreateI420Buffer(width, height);\n'
             '  }\n'
             '  return buffer ? buffer : webrtc::I420Buffer::Create(width, height);\n'
             '}\n'
             '\n'
             'void RTCDesktopCapturerImpl::OnCaptureResult(\n')
replace_once(capturer,
             '    if (!i420_buffer_ || !i420_buffer_.get() ||\n'
             '        i420_buffer_->width() * i420_buffer_->height() != width * height) {\n'
             '      i420_buffer_ = webrtc::I420Buffer::Create(width, height);\n'
             '    }\n',
             '    const int64_t captured_ms = webrtc::TimeMillis();\n'
             '    i420_buffer_ = NewI420Buffer(width, height);\n')
replace_once(capturer,
             '  if (!i420_buffer_ || i420_buffer_->width() != width ||\n'
             '      i420_buffer_->height() != height) {\n'
             '    i420_buffer_ = webrtc::I420Buffer::Create(width, height);\n'
             '  }\n',
             '  const int64_t captured_ms = webrtc::TimeMillis();\n'
             '  i420_buffer_ = NewI420Buffer(width, height);\n')
replace_once(capturer,
             '    capturer_->CaptureFrame();\n'
             '    thread_->PostDelayedHighPrecisionTask(\n'
             '        [this]() { CaptureFrame(); },\n'
             '        webrtc::TimeDelta::Millis(capture_delay_));\n',
             '    // Destinova: on a steady clock (one capturer per thread, so one clock per thread).\n'
             '    static thread_local int64_t next_us = 0;\n'
             '    const int64_t fps = capture_delay_ <= 16\n'
             '                            ? 60\n'
             '                            : std::max<int64_t>(\n'
             '                                  1, static_cast<int64_t>(1000.0 / capture_delay_ + 0.5));\n'
             '    const int64_t interval_us = 1000000 / fps;\n'
             '    const int64_t now_us = webrtc::TimeMicros();\n'
             '    // Allow small timer jitter, but never bunch captures together after a stall.\n'
             '    if (next_us == 0 || now_us - next_us > interval_us / 2) next_us = now_us;\n'
             '    next_us += interval_us;\n'
             '    capturer_->CaptureFrame();\n'
             '    const int64_t wait_us =\n'
             '        std::max<int64_t>(0, next_us - webrtc::TimeMicros());\n'
             '    thread_->PostDelayedHighPrecisionTask(\n'
             '        [this]() { CaptureFrame(); },\n'
             '        webrtc::TimeDelta::Micros(wait_us));\n')

# The microphone stays processed as one channel when a shared screen's sound (stereo) starts going out. WebRTC
# processes the recorded sound with as many channels as the widest stream being sent, though the screen's sound comes
# from its own capture and never goes through this. Its start switched the microphone from one channel to two, which
# restarted the echo cancelling and noise suppression (and the app's own mic settling, mic_chain_windows.cpp) mid-call:
# going live while talking cut the voice out for a moment, then it came through late and doubled. The microphone goes
# out in mono (voice.dart publishes it so), so one channel is all it ever needs.
replace_once(os.path.join(lib, 'src', 'internal', 'custom_audio_transport_impl.cc'),
             'void CustomAudioTransportImpl::UpdateAudioSenders(\n'
             '    std::vector<AudioSender*> senders, int send_sample_rate_hz,\n'
             '    size_t send_num_channels) {\n',
             'void CustomAudioTransportImpl::UpdateAudioSenders(\n'
             '    std::vector<AudioSender*> senders, int send_sample_rate_hz,\n'
             '    size_t /* widest stream sent */) {\n'
             '  // Destinova: the microphone always as one channel (see apply.py).\n'
             '  const size_t send_num_channels = 1;\n')

print('Hardware H.264, lighter screen capture and a steady microphone added to', lib)
