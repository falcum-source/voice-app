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

# Our H.264 encoder, and our H.265 decoder in place of the library's (which showed shared screens black or at about
# a frame a second; see wmf_h265_decoder.h).
for name in ('wmf_h264_encoder.h', 'wmf_h264_encoder.cc', 'wmf_h264_factory.h', 'wmf_h264_factory.cc',
             'wmf_h265_decoder.h', 'wmf_h265_decoder.cc'):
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
             '      "src/win/wmf_h264_factory.cc",\n'
             '      "src/win/wmf_h264_factory.h",\n')
replace_once(os.path.join(lib, 'BUILD.gn'),
             '    "../media:rtc_media_base",\n',
             '    "../media:rtc_media_base",\n'
             '    "../media:rtc_simulcast_encoder_adapter",\n')

factory = os.path.join(lib, 'src', 'rtc_peerconnection_factory_impl.cc')
replace_once(factory,
             '#include "src/win/wmf_h265_factory.h"\n',
             '#include "src/win/wmf_h265_factory.h"\n#include "src/win/wmf_h264_factory.h"\n')
replace_once(factory,
             '        webrtc::CreateWmfH265EncoderFactory(\n'
             '            webrtc::CreateBuiltinVideoEncoderFactory()),\n',
             '        webrtc::CreateWmfH265EncoderFactory(webrtc::CreateWmfH264EncoderFactory(\n'
             '            webrtc::CreateBuiltinVideoEncoderFactory())),\n')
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
# The library's H.265 encoder (shared screens from the Windows app): the real-time settings our H.264 encoder uses,
# set before its media types as some encoders only take them then. Without them the graphics card's encoder held
# frames back (B-frames, no low-latency mode) and sent a key frame every second or two, which at a screen's bitrate
# made the picture blocky.
h265_encoder = os.path.join(lib, 'src', 'win', 'wmf_h265_encoder.cc')
replace_once(h265_encoder,
             'HRESULT WmfH265Encoder::ConfigureOutputType() {\n'
             '  HRESULT hr = MFCreateMediaType(&output_type_);\n',
             'HRESULT WmfH265Encoder::ConfigureOutputType() {\n'
             '  {\n'
             '    // Destinova: real-time settings, as in wmf_h264_encoder.cc. Each is optional.\n'
             '    Microsoft::WRL::ComPtr<ICodecAPI> api;\n'
             '    if (SUCCEEDED(encoder_.As(&api))) {\n'
             '      VARIANT var;\n'
             '      VariantInit(&var);\n'
             '      var.vt = VT_UI4;\n'
             '      var.ulVal = eAVEncCommonRateControlMode_CBR;\n'
             '      api->SetValue(&CODECAPI_AVEncCommonRateControlMode, &var);\n'
             '      var.ulVal = std::max<UINT32>(target_bitrate_bps_, 100000);\n'
             '      api->SetValue(&CODECAPI_AVEncCommonMeanBitRate, &var);\n'
             '      var.ulVal = 0;\n'
             '      api->SetValue(&CODECAPI_AVEncMPVDefaultBPictureCount, &var);\n'
             '      var.ulVal = 60 * 60;  // key frames only when WebRTC asks: they are big\n'
             '      api->SetValue(&CODECAPI_AVEncMPVGOPSize, &var);\n'
             '      var.vt = VT_BOOL;\n'
             '      var.boolVal = VARIANT_TRUE;\n'
             '      api->SetValue(&CODECAPI_AVLowLatencyMode, &var);\n'
             '    }\n'
             '  }\n'
             '  HRESULT hr = MFCreateMediaType(&output_type_);\n')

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

print('Hardware H.264 and lighter screen capture added to', lib)
