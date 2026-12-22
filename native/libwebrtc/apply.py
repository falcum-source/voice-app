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
             'wmf_encoder_feed.h', 'screen_fit.h', 'screen_loop.h', 'screen_news.h', 'screen_pace.h', 'screen_timer.h', 'game_cursor_composer.h', 'wmf_screen_gop.h', 'screen_sharpen.h', 'wmf_rate_cap.h', 'wmf_h264_encoder.h', 'wmf_h264_encoder.cc', 'wmf_h264_factory.h', 'wmf_h264_factory.cc',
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
             '      "src/win/screen_loop.h",\n'
             '      "src/win/screen_news.h",\n'
             '      "src/win/screen_pace.h",\n'
             '      "src/win/screen_timer.h",\n'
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

# Shared windows and screens. The library's capturer, with what we changed in it (kept as a whole file, see its top):
# lighter on games, on a steady clock, with the sharpening and enlarging the app can ask for.
for name in ('rtc_desktop_capturer_impl.h', 'rtc_desktop_capturer_impl.cc'):
    shutil.copy2(os.path.join(here, 'src', name), os.path.join(lib, 'src', name))

# A captured frame carries the time its picture was drawn at. The limit on the frame rate (the stream's own, 60) went by
# that time and left a frame out wherever two came a little closer together than usual. The screen capturer keeps to its
# frame rate itself, so only a lower limit counts for it, and by the time the frame goes out.
video_capturer = os.path.join(lib, 'src', 'internal', 'video_capturer')
replace_once(video_capturer + '.h', '#include <stddef.h>\n', '#include <stddef.h>\n#include <atomic>\n#include <limits>\n')
replace_once(video_capturer + '.h',
             '  void OnFrame(const VideoFrame& frame);\n',
             '  void OnFrame(const VideoFrame& frame);\n'
             '  // Destinova: see apply.py.\n'
             '  void OnFrame(const VideoFrame& frame, int64_t sent_us);\n'
             '  void SetOwnFrameRate(int fps);\n')
replace_once(video_capturer + '.h',
             '  webrtc::VideoAdapter video_adapter_;\n',
             '  webrtc::VideoAdapter video_adapter_;\n'
             '  std::atomic<int> own_frame_rate_{std::numeric_limits<int>::max()};\n')
replace_once(video_capturer + '.cc',
             'void VideoCapturer::OnFrame(const VideoFrame& frame) {\n',
             'void VideoCapturer::OnFrame(const VideoFrame& frame) {\n'
             '  OnFrame(frame, frame.timestamp_us());\n'
             '}\n'
             '\n'
             'void VideoCapturer::SetOwnFrameRate(int fps) {\n'
             '  own_frame_rate_ = fps;\n'
             '  UpdateVideoAdapter();\n'
             '}\n'
             '\n'
             'void VideoCapturer::OnFrame(const VideoFrame& frame, int64_t sent_us) {\n')
replace_once(video_capturer + '.cc',
             'frame.width(), frame.height(), frame.timestamp_us() * 1000,\n',
             'frame.width(), frame.height(), sent_us * 1000,\n')
replace_once(video_capturer + '.cc',
             '  webrtc::VideoSinkWants wants = broadcaster_.wants();\n',
             '  webrtc::VideoSinkWants wants = broadcaster_.wants();\n'
             '  if (wants.max_framerate_fps >= own_frame_rate_) {\n'
             '    wants.max_framerate_fps = std::numeric_limits<int>::max();\n'
             '  }\n')

# Changes to WebRTC itself (patches/), which only gets checked out during the build: webrtc-build puts the library's own
# patches on it then (LIBWEBRTC_PATCHES in its scripts/build.py), so ours go along at the end of the last one of those.
last = os.path.join(lib, 'patches', 'allow_176k4_192k_shared_mode_formats.patch')
with open(last, encoding='utf-8') as f:
    text = f.read()
for name in sorted(os.listdir(os.path.join(here, 'patches'))):
    with open(os.path.join(here, 'patches', name), encoding='utf-8') as f:
        text = text.rstrip('\n') + '\n' + f.read()
with open(last, 'w', encoding='utf-8', newline='') as f:
    f.write(text)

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
