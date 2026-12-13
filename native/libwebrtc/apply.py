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
for name in ('wmf_rate_cap.h', 'wmf_h264_encoder.h', 'wmf_h264_encoder.cc', 'wmf_h264_factory.h', 'wmf_h264_factory.cc',
             'wmf_av1_encoder.h', 'wmf_av1_encoder.cc', 'wmf_av1_factory.h', 'wmf_av1_factory.cc',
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
             '      "src/win/wmf_rate_cap.h",\n'
             '      "src/win/wmf_h264_factory.cc",\n'
             '      "src/win/wmf_h264_factory.h",\n'
             '      "src/win/wmf_av1_encoder.cc",\n'
             '      "src/win/wmf_av1_encoder.h",\n'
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
# The library's H.265 encoder: every key frame carries the stream's parameter sets (VPS, SPS, PPS). Graphics card
# encoders (NVIDIA's) put them only before the first key frame, so whoever started watching later got key frames they
# couldn't decode and saw black, while those watching from the start (or after the encoder restarted) saw it fine.
# Done as in wmf_h264_encoder.cc: the last ones seen are kept and put before a key frame that comes without them.
replace_once(os.path.join(lib, 'src', 'win', 'wmf_h265_encoder.h'),
             '  H265BitstreamParser bitstream_parser_;\n',
             '  H265BitstreamParser bitstream_parser_;\n'
             '  // Destinova: the last parameter sets (without start codes), for key frames that come without them.\n'
             '  std::vector<uint8_t> vps_, sps_, pps_, with_params_;\n'
             '  // Destinova: where the last key frame got them (0 none yet, 1 its own, 2 an earlier key frame,\n'
             '  // 3 the output type, 4 nowhere); shown in the encoder name.\n'
             '  int params_state_ = 0;\n')
replace_once(h265_encoder,
             '    // Create encoded image\n'
             '    EncodedImage encoded_image;\n'
             '    encoded_image.SetEncodedData(\n'
             '        EncodedImageBuffer::Create(data, data_length));\n',
             '    // Destinova: parameter sets before every key frame (see apply.py).\n'
             '    const uint8_t* payload = data;\n'
             '    size_t payload_size = data_length;\n'
             '    {\n'
             '      // Keeps the parameter sets found in `bytes`; says which were there.\n'
             '      auto keep_sets = [this](uint8_t* bytes, size_t byte_count, bool* vps_seen,\n'
             '                              bool* sps_seen, bool* pps_seen) {\n'
             '        std::vector<size_t> code_at, nalu_at;\n'
             '        size_t pos = 0;\n'
             '        uint8_t code = 0;\n'
             '        while (pos < byte_count) {\n'
             '          int found = NextNaluPosition(bytes + pos, byte_count - pos, &code);\n'
             '          if (found < 0) break;\n'
             '          code_at.push_back(pos + found);\n'
             '          nalu_at.push_back(pos + found + code);\n'
             '          pos += found + code;\n'
             '        }\n'
             '        for (size_t i = 0; i < nalu_at.size(); i++) {\n'
             '          const size_t first = nalu_at[i];\n'
             '          const size_t last = i + 1 < nalu_at.size() ? code_at[i + 1] : byte_count;\n'
             '          if (first >= last) continue;\n'
             '          const uint8_t kind = (bytes[first] >> 1) & 0x3F;\n'
             '          if (kind == 32) {\n'
             '            *vps_seen = true;\n'
             '            vps_.assign(bytes + first, bytes + last);\n'
             '          } else if (kind == 33) {\n'
             '            *sps_seen = true;\n'
             '            sps_.assign(bytes + first, bytes + last);\n'
             '          } else if (kind == 34) {\n'
             '            *pps_seen = true;\n'
             '            pps_.assign(bytes + first, bytes + last);\n'
             '          }\n'
             '        }\n'
             '      };\n'
             '      bool has_vps = false, has_sps = false, has_pps = false;\n'
             '      keep_sets(data, data_length, &has_vps, &has_sps, &has_pps);\n'
             '      if (is_keyframe && has_vps && has_sps && has_pps) {\n'
             '        params_state_ = 1;\n'
             '      } else if (is_keyframe) {\n'
             '        bool from_header = false;\n'
             '        if (vps_.empty() || sps_.empty() || pps_.empty()) {\n'
             '          // None in the stream so far: some encoders give them only with their output type.\n'
             '          Microsoft::WRL::ComPtr<IMFMediaType> current;\n'
             '          UINT32 blob_size = 0;\n'
             '          if (encoder_ &&\n'
             '              SUCCEEDED(encoder_->GetOutputCurrentType(output_stream_id_, &current)) &&\n'
             '              current &&\n'
             '              SUCCEEDED(current->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &blob_size)) &&\n'
             '              blob_size > 0) {\n'
             '            std::vector<uint8_t> header(blob_size);\n'
             '            bool h_vps = false, h_sps = false, h_pps = false;\n'
             '            if (SUCCEEDED(current->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, header.data(),\n'
             '                                           blob_size, nullptr))) {\n'
             '              keep_sets(header.data(), header.size(), &h_vps, &h_sps, &h_pps);\n'
             '              from_header = h_vps || h_sps || h_pps;\n'
             '            }\n'
             '          }\n'
             '        }\n'
             '        if (!vps_.empty() && !sps_.empty() && !pps_.empty()) {\n'
             '          static const uint8_t kStartCode[] = {0, 0, 0, 1};\n'
             '          with_params_.clear();\n'
             '          for (const std::vector<uint8_t>* set : {&vps_, &sps_, &pps_}) {\n'
             '            with_params_.insert(with_params_.end(), kStartCode, kStartCode + 4);\n'
             '            with_params_.insert(with_params_.end(), set->begin(), set->end());\n'
             '          }\n'
             '          with_params_.insert(with_params_.end(), data, data + data_length);\n'
             '          payload = with_params_.data();\n'
             '          payload_size = with_params_.size();\n'
             '          params_state_ = from_header ? 3 : 2;\n'
             '        } else {\n'
             '          params_state_ = 4;\n'
             '        }\n'
             '      }\n'
             '    }\n'
             '\n'
             '    // Create encoded image\n'
             '    EncodedImage encoded_image;\n'
             '    encoded_image.SetEncodedData(\n'
             '        EncodedImageBuffer::Create(payload, payload_size));\n')
# The encoder's name says which encoder it is and where its key frames get their parameter sets, so a performance
# report from the sharer shows it: the voice server only starts sending a stream to a viewer at a key frame that
# carries them. When no encoder could be started it says why instead (see InitEncode below).
replace_once(h265_encoder,
             '  info.implementation_name = "WMF_H265";\n',
             '  // Destinova: see apply.py.\n'
             '  const char* params =\n'
             '      params_state_ == 1   ? "key frames come with parameter sets"\n'
             '      : params_state_ == 2 ? "parameter sets added to key frames"\n'
             '      : params_state_ == 3 ? "parameter sets added from the output type"\n'
             '      : params_state_ == 4 ? "key frames without parameter sets"\n'
             '                           : "";\n'
             '  std::string notes;\n'
             '  auto note = [&notes](const std::string& text) {\n'
             '    if (text.empty()) return;\n'
             '    if (!notes.empty()) notes += "; ";\n'
             '    notes += text;\n'
             '  };\n'
             '  if (dead_) {\n'
             '    note(trouble_);\n'
             '  } else {\n'
             '    note(mft_name_);\n'
             '    note(params);\n'
             '    if (!trouble_.empty()) note("started after: " + trouble_);\n'
             '  }\n'
             '  info.implementation_name = dead_ ? "H265 encoder not running" : "WMF_H265";\n'
             '  if (!notes.empty()) info.implementation_name += " (" + notes + ")";\n')
# A new encoder starts without the old one's parameter sets (another size has other ones).
replace_once(h265_encoder,
             '  last_timing_ = FrameTiming();\n'
             '\n'
             '  // Start processing\n',
             '  last_timing_ = FrameTiming();\n'
             '  vps_.clear();\n'
             '  sps_.clear();\n'
             '  pps_.clear();\n'
             '  params_state_ = 0;\n'
             '\n'
             '  // Start processing\n')
# The library's H.265 encoder always asked for level 4.0, which holds 1080p at 30 fps at most: a 1080p 60 fps or
# 1440p screen is above it. The level the picture's size and frame rate need instead (H.265 table A.8; the value is
# 30 times the level), and left to the encoder if it turns that down.
replace_once(h265_encoder,
             '  output_type_->SetUINT32(MF_MT_MPEG2_LEVEL, 120);   // Level 4.0\n',
             '  {\n'
             '    // Destinova: the level this size and frame rate need (see apply.py).\n'
             '    const uint64_t picture = static_cast<uint64_t>(width_) * static_cast<uint64_t>(height_);\n'
             '    const uint64_t rate = picture * (frame_rate_ > 0 ? frame_rate_ : 30);\n'
             '    UINT32 level = 186;  // 6.2\n'
             '    if (picture <= 2228224 && rate <= 66846720) {\n'
             '      level = 120;  // 4.0\n'
             '    } else if (picture <= 2228224 && rate <= 133693440) {\n'
             '      level = 123;  // 4.1\n'
             '    } else if (picture <= 8912896 && rate <= 267386880) {\n'
             '      level = 150;  // 5.0\n'
             '    } else if (picture <= 8912896 && rate <= 534773760) {\n'
             '      level = 153;  // 5.1\n'
             '    } else if (picture <= 8912896 && rate <= 1069547520) {\n'
             '      level = 156;  // 5.2\n'
             '    }\n'
             '    output_type_->SetUINT32(MF_MT_MPEG2_LEVEL, level);\n'
             '  }\n')
replace_once(h265_encoder,
             '  hr = encoder_->SetOutputType(output_stream_id_, output_type_.Get(), 0);\n'
             '  if (FAILED(hr)) {\n'
             '    RTC_LOG(LS_ERROR) << "SetOutputType failed: " << HrStr(hr);\n',
             '  hr = encoder_->SetOutputType(output_stream_id_, output_type_.Get(), 0);\n'
             '  if (FAILED(hr)) {\n'
             '    // Destinova: once more with the level left to the encoder.\n'
             '    output_type_->DeleteItem(MF_MT_MPEG2_LEVEL);\n'
             '    hr = encoder_->SetOutputType(output_stream_id_, output_type_.Get(), 0);\n'
             '  }\n'
             '  if (FAILED(hr)) {\n'
             '    RTC_LOG(LS_ERROR) << "SetOutputType failed: " << HrStr(hr);\n')

# The library's H.265 encoder let go of the graphics card's encoder without shutting it down. Windows asks for that
# of every asynchronous (hardware) encoder: left out, the encoder keeps itself alive, and with it its place on the
# graphics card (NVIDIA cards give out only a few). WebRTC starts the encoder anew every time a shared screen gets its
# first viewer again, so after a few of those no new one could start: WebRTC then quietly sent the screen in VP8 on
# the processor, which the voice server doesn't pass on for a stream announced as H.265 (viewers saw black, "no video
# arriving"). As in wmf_h264_encoder.cc.
replace_once(h265_encoder,
             '    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);\n'
             '    encoder_.Reset();\n',
             '    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);\n'
             '    // Destinova: async hardware MFTs hold a reference to themselves until shut down.\n'
             '    Microsoft::WRL::ComPtr<IMFShutdown> shutdown;\n'
             '    if (SUCCEEDED(encoder_.As(&shutdown))) shutdown->Shutdown();\n'
             '    encoder_.Reset();\n')
# Starting it no longer fails for WebRTC, which answers a failed start by sending VP8 (see above). Every hardware
# H.265 encoder Windows lists is tried, NVIDIA's first as for H.264 (the library took only the first of the list: on a
# computer with two graphics cards that can be the one that isn't in use), then the first once more after a moment (a
# graphics card still letting go of the encoder just released turns a new one down). If none starts, the encoder
# stays quiet and its name says which step failed with which error ("H265 encoder not running (…)"): the app reads
# that, shares the screen in H.264 instead and keeps the reason for the performance report.
replace_once(os.path.join(lib, 'src', 'win', 'wmf_h265_encoder.h'),
             '  int params_state_ = 0;\n',
             '  int params_state_ = 0;\n'
             '  // Destinova: starting the encoder (see apply.py). InitEncodeOnce tries the encoder numbered mft_index_\n'
             '  // of mft_count_; trouble_ collects what failed; dead_ when none could be started.\n'
             '  int InitEncodeOnce(const VideoCodec* codec_settings,\n'
             '                     const Settings& settings);\n'
             '  void Trouble(const char* step, HRESULT hr);\n'
             '  UINT32 mft_index_ = 0;\n'
             '  UINT32 mft_count_ = 0;\n'
             '  std::string mft_name_;\n'
             '  std::string trouble_;\n'
             '  bool dead_ = false;\n')
replace_once(h265_encoder,
             '#include <algorithm>\n',
             '#include <wchar.h>\n'
             '\n'
             '#include <algorithm>\n')
replace_once(h265_encoder,
             'int WmfH265Encoder::InitEncode(const VideoCodec* codec_settings,\n'
             '                                const Settings& settings) {\n'
             '  if (!codec_settings) {\n'
             '    return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;\n'
             '  }\n'
             '\n'
             '  Release();\n',
             '// Destinova: see apply.py.\n'
             'void WmfH265Encoder::Trouble(const char* step, HRESULT hr) {\n'
             '  char code[32];\n'
             '  snprintf(code, sizeof(code), " 0x%08X", static_cast<unsigned int>(hr));\n'
             '  if (trouble_.size() > 400) return;\n'
             '  if (!trouble_.empty()) trouble_ += "; ";\n'
             '  trouble_ += (mft_name_.empty() ? std::string("encoder") : mft_name_) + ": " + step + code;\n'
             '}\n'
             '\n'
             'int WmfH265Encoder::InitEncode(const VideoCodec* codec_settings,\n'
             '                                const Settings& settings) {\n'
             '  if (!codec_settings) {\n'
             '    return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;\n'
             '  }\n'
             '  trouble_.clear();\n'
             '  mft_name_.clear();\n'
             '  dead_ = false;\n'
             '  mft_count_ = 0;\n'
             '  for (UINT32 index = 0; index < 4; ++index) {\n'
             '    mft_index_ = index;\n'
             '    if (InitEncodeOnce(codec_settings, settings) == WEBRTC_VIDEO_CODEC_OK) {\n'
             '      return WEBRTC_VIDEO_CODEC_OK;\n'
             '    }\n'
             '    if (index + 1 >= mft_count_) break;\n'
             '  }\n'
             '  Release();\n'
             '  Sleep(300);\n'
             '  mft_index_ = 0;\n'
             '  if (InitEncodeOnce(codec_settings, settings) == WEBRTC_VIDEO_CODEC_OK) {\n'
             '    return WEBRTC_VIDEO_CODEC_OK;\n'
             '  }\n'
             '  Release();\n'
             '  dead_ = true;\n'
             '  RTC_LOG(LS_ERROR) << "WMF H.265 encoder not running: " << trouble_;\n'
             '  // Not an error for WebRTC: it would send the screen in VP8 instead (see apply.py).\n'
             '  return WEBRTC_VIDEO_CODEC_OK;\n'
             '}\n'
             '\n'
             'int WmfH265Encoder::InitEncodeOnce(const VideoCodec* codec_settings,\n'
             '                                    const Settings& settings) {\n'
             '  Release();\n')
replace_once(h265_encoder,
             '  HRESULT hr = InitMediaFoundation();\n'
             '  if (FAILED(hr)) {\n',
             '  HRESULT hr = InitMediaFoundation();\n'
             '  if (FAILED(hr)) {\n'
             '    Trouble("Media Foundation", hr);\n')
replace_once(h265_encoder,
             '  hr = CreateHEVCEncoder();\n'
             '  if (FAILED(hr)) {\n',
             '  hr = CreateHEVCEncoder();\n'
             '  if (FAILED(hr)) {\n'
             '    Trouble("opening it", hr);\n')
replace_once(h265_encoder,
             '  hr = ConfigureOutputType();\n'
             '  if (FAILED(hr)) {\n',
             '  hr = ConfigureOutputType();\n'
             '  if (FAILED(hr)) {\n'
             '    Trouble("output type", hr);\n')
replace_once(h265_encoder,
             '  hr = ConfigureInputType();\n'
             '  if (FAILED(hr)) {\n',
             '  hr = ConfigureInputType();\n'
             '  if (FAILED(hr)) {\n'
             '    Trouble("input type", hr);\n')
replace_once(h265_encoder,
             '    RTC_LOG(LS_ERROR) << "Failed to start encoder streaming: " << HrStr(hr);\n',
             '    RTC_LOG(LS_ERROR) << "Failed to start encoder streaming: " << HrStr(hr);\n'
             '    Trouble("start of stream", hr);\n')
replace_once(h265_encoder,
             '  // Activate the first (highest priority) encoder\n'
             '  hr = activate[0]->ActivateObject(IID_PPV_ARGS(&encoder_));\n',
             '  // Destinova: NVIDIA\'s first, as in wmf_h264_encoder.cc, then the one InitEncode asks for (see apply.py).\n'
             '  for (UINT32 i = 1; i < count; i++) {\n'
             '    LPWSTR vendor = nullptr;\n'
             '    UINT32 vendor_len = 0;\n'
             '    if (SUCCEEDED(activate[i]->GetAllocatedString(\n'
             '            MFT_ENUM_HARDWARE_VENDOR_ID_Attribute, &vendor, &vendor_len)) &&\n'
             '        vendor) {\n'
             '      const bool nvidia = _wcsicmp(vendor, L"VEN_10DE") == 0;\n'
             '      CoTaskMemFree(vendor);\n'
             '      if (nvidia) {\n'
             '        std::swap(activate[0], activate[i]);\n'
             '        break;\n'
             '      }\n'
             '    }\n'
             '  }\n'
             '  mft_count_ = count;\n'
             '  const UINT32 pick = mft_index_ < count ? mft_index_ : 0;\n'
             '  mft_name_ = "encoder";\n'
             '  {\n'
             '    LPWSTR friendly = nullptr;\n'
             '    UINT32 friendly_len = 0;\n'
             '    if (SUCCEEDED(activate[pick]->GetAllocatedString(\n'
             '            MFT_FRIENDLY_NAME_Attribute, &friendly, &friendly_len)) &&\n'
             '        friendly) {\n'
             '      mft_name_ = webrtc::ToUtf8(friendly, friendly_len);\n'
             '      CoTaskMemFree(friendly);\n'
             '    }\n'
             '    // The name goes between brackets in the encoder\'s name.\n'
             '    for (char& c : mft_name_) {\n'
             '      if (c == \'(\' || c == \')\' || c == \',\' || c == \';\') c = \' \';\n'
             '    }\n'
             '  }\n'
             '  // Only the first may be one that isn\'t on a graphics card, as before.\n'
             '  UINT32 url_len = 0;\n'
             '  const bool hardware = SUCCEEDED(activate[pick]->GetStringLength(\n'
             '      MFT_ENUM_HARDWARE_URL_Attribute, &url_len));\n'
             '  hr = pick > 0 && !hardware\n'
             '           ? MF_E_NOT_FOUND\n'
             '           : activate[pick]->ActivateObject(IID_PPV_ARGS(&encoder_));\n')
replace_once(h265_encoder,
             '  if (!initialized_ || !callback_) {\n'
             '    return WEBRTC_VIDEO_CODEC_UNINITIALIZED;\n'
             '  }\n',
             '  // Destinova: no encoder could be started (its name says why); nothing goes out.\n'
             '  if (dead_) return WEBRTC_VIDEO_CODEC_OK;\n'
             '  if (!initialized_ || !callback_) {\n'
             '    return WEBRTC_VIDEO_CODEC_UNINITIALIZED;\n'
             '  }\n')
# The factory asked Windows for its H.265 encoders once more before making each encoder and made none when that
# failed: WebRTC answers that, too, by sending VP8. The encoder itself now says what's wrong (above).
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
             '#include "rtc_base/time_utils.h"\n'
             '\n'
             '// Destinova: a buffer of its own for each captured frame, from a pool shared by the capturers.\n'
             'static std::mutex* I420PoolLock() {\n'
             '  static std::mutex* lock = new std::mutex();\n'
             '  return lock;\n'
             '}\n'
             'static webrtc::VideoFrameBufferPool* I420Pool() {\n'
             '  static webrtc::VideoFrameBufferPool* pool =\n'
             '      new webrtc::VideoFrameBufferPool(false, 16);\n'
             '  return pool;\n'
             '}\n'
             'static webrtc::scoped_refptr<webrtc::I420Buffer> NewI420Buffer(int width,\n'
             '                                                                int height) {\n'
             '  webrtc::scoped_refptr<webrtc::I420Buffer> buffer;\n'
             '  {\n'
             '    std::lock_guard<std::mutex> hold(*I420PoolLock());\n'
             '    buffer = I420Pool()->CreateI420Buffer(width, height);\n'
             '  }\n'
             '  return buffer ? buffer : webrtc::I420Buffer::Create(width, height);\n'
             '}\n'
             '// Destinova: once a share stops, the pool\'s spare buffers go back (a 1440p share kept up to 16 of 5.5 MB\n'
             '// for the rest of the session). Buffers still in use by the encoder stay alive through their own references.\n'
             'static void ReleaseI420Pool() {\n'
             '  std::lock_guard<std::mutex> hold(*I420PoolLock());\n'
             '  I420Pool()->Release();\n'
             '}\n')
replace_once(capturer,
             '  thread_->Stop();\n'
             '  capturer_.reset();\n'
             '}\n',
             '  thread_->Stop();\n'
             '  capturer_.reset();\n'
             '  ReleaseI420Pool();\n'
             '}\n')
replace_once(capturer,
             '    if (!i420_buffer_ || !i420_buffer_.get() ||\n'
             '        i420_buffer_->width() * i420_buffer_->height() != width * height) {\n'
             '      i420_buffer_ = webrtc::I420Buffer::Create(width, height);\n'
             '    }\n',
             '    i420_buffer_ = NewI420Buffer(width, height);\n')
replace_once(capturer,
             '  if (!i420_buffer_ || i420_buffer_->width() != width ||\n'
             '      i420_buffer_->height() != height) {\n'
             '    i420_buffer_ = webrtc::I420Buffer::Create(width, height);\n'
             '  }\n',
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
             '    // Starting, or far behind (the computer was busy): from now, without a burst to catch up.\n'
             '    if (next_us == 0 || now_us - next_us > 2 * interval_us) next_us = now_us;\n'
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

# Screens and windows in Go live, lighter (the list stays open for the rest of the session once it has been opened):
# - Previews made small straight from the captured picture. Each source kept a full-size copy of its last picture
#   (11 MB for a 5120x1440 screen), and each preview went through two more full-size copies (one of them 22 MB).
# - The capturer the previews use (on screens, Windows' desktop duplication, with full-size pictures of each screen
#   it has looked at) is let go 15 seconds after the list was last used, and made again when it opens. Shares don't
#   use it: each has its own capturer.
media_list = os.path.join(lib, 'src', 'rtc_desktop_media_list_impl.cc')
media_list_h = os.path.join(lib, 'src', 'rtc_desktop_media_list_impl.h')
replace_once(media_list,
             '#include <fstream>\n',
             '#include <algorithm>\n#include <fstream>\n')
replace_once(media_list_h,
             '  std::vector<unsigned char> thumbnail_;\n'
             '  webrtc::scoped_refptr<webrtc::I420Buffer> i420_buffer_;\n',
             '  std::vector<unsigned char> thumbnail_;\n')
replace_once(media_list_h,
             ' private:\n'
             '  std::unique_ptr<CallbackProxy> callback_;\n',
             ' private:\n'
             '  // Destinova: made when needed, let go when the list hasn\'t been used for a while (on thread_).\n'
             '  bool EnsureCapturer();\n'
             '  void ReleaseCapturerLater();\n'
             '  uint64_t capturer_use_ = 0;\n'
             '  std::unique_ptr<CallbackProxy> callback_;\n')
replace_once(media_list,
             '  callback_ = std::make_unique<CallbackProxy>();\n'
             '  thread_->BlockingCall([this, type] {\n'
             '    if (type == kScreen) {\n'
             '      capturer_ = webrtc::DesktopCapturer::CreateScreenCapturer(options_);\n'
             '    } else {\n'
             '      capturer_ = webrtc::DesktopCapturer::CreateWindowCapturer(options_);\n'
             '    }\n'
             '    capturer_->Start(callback_.get());\n'
             '  });\n'
             '}\n',
             '  callback_ = std::make_unique<CallbackProxy>();\n'
             '}\n'
             '\n'
             'bool RTCDesktopMediaListImpl::EnsureCapturer() {\n'
             '  ++capturer_use_;\n'
             '  if (!capturer_) {\n'
             '    if (type_ == kScreen) {\n'
             '      capturer_ = webrtc::DesktopCapturer::CreateScreenCapturer(options_);\n'
             '    } else {\n'
             '      capturer_ = webrtc::DesktopCapturer::CreateWindowCapturer(options_);\n'
             '    }\n'
             '    if (capturer_) capturer_->Start(callback_.get());\n'
             '  }\n'
             '  return capturer_ != nullptr;\n'
             '}\n'
             '\n'
             'void RTCDesktopMediaListImpl::ReleaseCapturerLater() {\n'
             '  const uint64_t use = capturer_use_;\n'
             '  thread_->PostDelayedTask(\n'
             '      [this, use]() {\n'
             '        if (use == capturer_use_) capturer_.reset();\n'
             '      },\n'
             '      webrtc::TimeDelta::Seconds(15));\n'
             '}\n')
replace_once(media_list,
             '      [this, &new_sources] { capturer_->GetSourceList(&new_sources); });\n',
             '      [this, &new_sources] {\n'
             '        if (EnsureCapturer()) {\n'
             '          capturer_->GetSourceList(&new_sources);\n'
             '          ReleaseCapturerLater();\n'
             '        }\n'
             '      });\n')
replace_once(media_list,
             '    if (capturer_->SelectSource(source_impl->source_id())) {\n',
             '    if (EnsureCapturer() && capturer_->SelectSource(source_impl->source_id())) {\n')
replace_once(media_list,
             '      capturer_->CaptureFrame();\n'
             '    }\n'
             '  });\n',
             '      capturer_->CaptureFrame();\n'
             '    }\n'
             '    if (capturer_) ReleaseCapturerLater();\n'
             '  });\n')
replace_once(media_list,
             '  int width = frame->size().width();\n'
             '  int height = frame->size().height();\n'
             '#ifdef WEBRTC_WIN\n'
             '  webrtc::DesktopRect rect_ = webrtc::DesktopRect::MakeWH(width, height);\n'
             '\n'
             '  if (type_ != kScreen) {\n'
             '    webrtc::GetWindowRect(reinterpret_cast<HWND>(source_id()), &rect_);\n'
             '  }\n'
             '\n'
             '  __try\n'
             '#endif\n'
             '  {\n'
             '\n'
             '    if (!i420_buffer_ || !i420_buffer_.get() ||\n'
             '        i420_buffer_->width() * i420_buffer_->height() != width * height) {\n'
             '      i420_buffer_ = webrtc::I420Buffer::Create(width, height);\n'
             '    }\n'
             '\n'
             '    libyuv::ConvertToI420(frame->data(), 0, i420_buffer_->MutableDataY(),\n'
             '                          i420_buffer_->StrideY(), i420_buffer_->MutableDataU(),\n'
             '                          i420_buffer_->StrideU(), i420_buffer_->MutableDataV(),\n'
             '                          i420_buffer_->StrideV(), 0, 0,\n'
             '#ifdef WEBRTC_WIN\n'
             '                          rect_.width(), rect_.height(),\n'
             '#else\n'
             '                          width, height,\n'
             '#endif\n'
             '                          width, height, libyuv::kRotate0, libyuv::FOURCC_ARGB);\n'
             '\n'
             '    webrtc::VideoFrame input_frame(i420_buffer_, 0, 0,\n'
             '                                   webrtc::kVideoRotation_0);\n'
             '\n'
             '    const int kColorPlanes = 3;  // R, G and B.\n'
             '    size_t rgb_len = input_frame.height() * input_frame.width() * kColorPlanes;\n'
             '    std::unique_ptr<uint8_t[]> rgb_buf(new uint8_t[rgb_len]);\n'
             '\n'
             '    // kRGB24 actually corresponds to FourCC 24BG which is 24-bit BGR.\n'
             '    if (ConvertFromI420(input_frame, webrtc::VideoType::kRGB24, 0,\n'
             '                        rgb_buf.get()) < 0) {\n'
             '      RTC_LOG(LS_ERROR) << "Could not convert input frame to RGB.";\n'
             '      return;\n'
             '    }\n'
             '\n'
             '    // Create a thumbnail image from the captured frame.\n'
             '    thumbnail_ = EncodeRGBToJpeg((const unsigned char*)rgb_buf.get(),\n'
             '                                 input_frame.width(), input_frame.height(),\n'
             '                                 kColorPlanes, 75);\n'
             '  }\n'
             '#ifdef WEBRTC_WIN\n'
             '  __except (filterException(GetExceptionCode(), GetExceptionInformation())) {\n'
             '  }\n'
             '#endif\n',
             '  // Destinova: the preview made small straight from the captured picture (the app shows it at most 480 wide), with\n'
             '  // nothing kept: a full-size picture of each screen and window used to stay for the rest of the session.\n'
             '  const int width = frame->size().width();\n'
             '  const int height = frame->size().height();\n'
             '  if (width <= 0 || height <= 0 || !frame->data()) return;\n'
             '#ifdef WEBRTC_WIN\n'
             '  __try\n'
             '#endif\n'
             '  {\n'
             '    const double scale = std::min(1.0, std::min(640.0 / width, 640.0 / height));\n'
             '    const int small_width = std::max(1, static_cast<int>(width * scale));\n'
             '    const int small_height = std::max(1, static_cast<int>(height * scale));\n'
             '    std::vector<uint8_t> argb(static_cast<size_t>(small_width) * small_height * 4);\n'
             '    libyuv::ARGBScale(frame->data(), frame->stride(), width, height,\n'
             '                      argb.data(), small_width * 4, small_width, small_height,\n'
             '                      libyuv::kFilterBox);\n'
             '    const int kColorPlanes = 3;  // R, G and B.\n'
             '    std::vector<uint8_t> rgb(static_cast<size_t>(small_width) * small_height *\n'
             '                             kColorPlanes);\n'
             '    // 24-bit BGR, as before (I420 to kRGB24).\n'
             '    libyuv::ARGBToRGB24(argb.data(), small_width * 4, rgb.data(),\n'
             '                        small_width * kColorPlanes, small_width, small_height);\n'
             '    thumbnail_ = EncodeRGBToJpeg(rgb.data(), small_width, small_height,\n'
             '                                 kColorPlanes, 75);\n'
             '  }\n'
             '#ifdef WEBRTC_WIN\n'
             '  __except (filterException(GetExceptionCode(), GetExceptionInformation())) {\n'
             '  }\n'
             '#endif\n')

print('Hardware H.264, lighter screen capture and a steady microphone added to', lib)
