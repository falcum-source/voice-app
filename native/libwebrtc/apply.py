"""Adds Destinova's changes (src/) to a webrtc-sdk/libwebrtc checkout: python apply.py <libwebrtc dir>.

- Hardware H.264 (Media Foundation; NVIDIA first) for shared screens: wmf_h264_*.
- Microphone clean-up (echo, noise) always in WebRTC's own code, not Windows' Voice Capture DSP.
- Shared screens and windows through the graphics card, so a shared game stays smooth: captured with
  Windows.Graphics.Capture where Windows has it, converted to NV12 and scaled for the smaller copies by the card's
  video processor, and read by the hardware encoder there (d3d11_video.*, rtc_desktop_capturer_impl.*). Each step
  falls back to the processor path when it can't be done.

Only the Windows build changes, and only inside the library: its public headers (what flutter_webrtc compiles
against) stay as they are, so the result is a drop-in libwebrtc.dll.
"""
import hashlib
import os
import shutil
import sys

lib = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))


def copy(name, dest):
    shutil.copy2(os.path.join(here, 'src', name), os.path.join(lib, dest))


def replace_once(path, old, new):
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if text.count(old) != 1:
        sys.exit(f'{path}: expected exactly one "{old[:60]}..." (found {text.count(old)}); the library changed')
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text.replace(old, new))


def replace_file(name, sha256_start):
    """Replaces one of the library's files with ours (a changed copy of it), if it's the one ours was made from."""
    path = os.path.join(lib, 'src', name)
    with open(path, 'rb') as f:
        # Line endings aside: a Windows checkout has CRLF.
        digest = hashlib.sha256(f.read().replace(b'\r\n', b'\n')).hexdigest()
    if not digest.startswith(sha256_start):
        sys.exit(f'{path} changed in the library: make src/{name} from the new one again')
    copy(name, os.path.join('src', name))


for name in ('wmf_h264_encoder.h', 'wmf_h264_encoder.cc', 'wmf_h264_factory.h', 'wmf_h264_factory.cc',
             'd3d11_video.h', 'd3d11_video.cc'):
    copy(name, os.path.join('src', 'win', name))

# Built with the Windows Media Foundation H.265 files (Windows, without the Intel Media SDK).
replace_once(os.path.join(lib, 'BUILD.gn'),
             '      "src/win/wmf_h265_factory.h",\n',
             '      "src/win/wmf_h265_factory.h",\n'
             '      "src/win/d3d11_video.cc",\n'
             '      "src/win/d3d11_video.h",\n'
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

# The screen capturer: our copy of the library's (made from webrtc-sdk/libwebrtc 030d6cb).
replace_file('rtc_desktop_capturer_impl.h', '073f456308425ea7')
replace_file('rtc_desktop_capturer_impl.cc', 'be66ca16a8bb3444')

# A frame on the graphics card that the track's adapter makes smaller (to keep up) is scaled there, not read back.
replace_once(os.path.join(lib, 'src', 'internal', 'video_capturer.cc'),
             '    webrtc::scoped_refptr<I420Buffer> scaled_buffer =\n'
             '        I420Buffer::Create(out_width, out_height);\n'
             '    scaled_buffer->ScaleFrom(*frame.video_frame_buffer()->ToI420());\n',
             '    webrtc::scoped_refptr<VideoFrameBuffer> scaled_buffer;\n'
             '    if (frame.video_frame_buffer()->type() ==\n'
             '        VideoFrameBuffer::Type::kNative) {\n'
             '      // Destinova: a frame on the graphics card is scaled there.\n'
             '      scaled_buffer = frame.video_frame_buffer()->Scale(out_width, out_height);\n'
             '    } else {\n'
             '      webrtc::scoped_refptr<I420Buffer> i420 =\n'
             '          I420Buffer::Create(out_width, out_height);\n'
             '      i420->ScaleFrom(*frame.video_frame_buffer()->ToI420());\n'
             '      scaled_buffer = i420;\n'
             '    }\n')

print('Destinova changes added to', lib)
