// Copyright 2024 libwebrtc project authors. All rights reserved.
// SPDX-License-Identifier: BSD-3-Clause

#include "src/win/wmf_h265_encoder.h"

#include <codecapi.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include "src/win/wmf_screen_gop.h"
#include "src/win/wmf_frame_headers.h"

#include <wchar.h>

#include <algorithm>
#include "rtc_base/time_utils.h"
#include <cstdio>
#include <iterator>
#include <span>
#include <string>

#include "api/video/encoded_image.h"
#include "api/video/i420_buffer.h"
#include "api/video/video_codec_type.h"
#include "common_video/libyuv/include/webrtc_libyuv.h"
#include "media/base/media_constants.h"
#include "modules/video_coding/include/video_codec_interface.h"
#include "modules/video_coding/include/video_error_codes.h"
#include "rtc_base/checks.h"
#include "rtc_base/logging.h"
#include "rtc_base/string_utils.h"
#include "third_party/libyuv/include/libyuv/convert.h"

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "mf.lib")

namespace webrtc {
namespace {

// Media Foundation HRESULTs are only recognizable in hex.
std::string HrStr(HRESULT hr) {
  char buf[16];
  std::snprintf(buf, sizeof(buf), "0x%08lX", static_cast<unsigned long>(hr));
  return std::string(buf);
}

// Upper bound on events serviced in a single Encode() call, so a misbehaving
// MFT can never spin the encoder thread forever.
constexpr int kMaxEventsPerEncode = 256;
// Upper bound on frames in flight inside the MFT that we keep timing for.
constexpr size_t kMaxPendingFrameTimings = 64;

}  // namespace

WmfH265Encoder::WmfH265Encoder(const VideoCodec& codec)
    : codec_settings_(codec) {}

WmfH265Encoder::~WmfH265Encoder() {
  Release();
}

std::unique_ptr<WmfH265Encoder> WmfH265Encoder::Create(
    const VideoCodec& codec) {
  if (!IsSupported()) {
    RTC_LOG(LS_ERROR) << "WMF H.265 encoder is not supported on this system.";
    return nullptr;
  }
  return std::make_unique<WmfH265Encoder>(codec);
}

bool WmfH265Encoder::IsSupported() {
  // Ensure COM is initialized on this thread (MF requires it)
  HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool should_uninit_com = SUCCEEDED(com_hr);

  // Check if we can activate a HEVC encoder MFT
  HRESULT hr = MFStartup(MF_VERSION);
  if (FAILED(hr)) {
    if (should_uninit_com) CoUninitialize();
    return false;
  }

  // Enumerate HEVC encoders
  MFT_REGISTER_TYPE_INFO output_type = {MFMediaType_Video,
                                        MFVideoFormat_HEVC};
  IMFActivate** activate = nullptr;
  UINT32 count = 0;

  hr = MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
                 MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_ASYNCMFT |
                     MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER,
                 nullptr, &output_type, &activate, &count);

  bool supported = SUCCEEDED(hr) && count > 0;

  // Clean up
  if (activate) {
    for (UINT32 i = 0; i < count; i++) {
      activate[i]->Release();
    }
    CoTaskMemFree(activate);
  }

  MFShutdown();
  if (should_uninit_com) CoUninitialize();
  return supported;
}

HRESULT WmfH265Encoder::InitMediaFoundation() {
  // Ensure COM is initialized on the calling thread
  HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (SUCCEEDED(com_hr)) {
    com_initialized_ = true;
  } else if (com_hr != RPC_E_CHANGED_MODE) {
    RTC_LOG(LS_ERROR) << "CoInitializeEx failed: " << static_cast<int>(com_hr);
    return com_hr;
  }

  HRESULT hr = MFStartup(MF_VERSION);
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "MFStartup failed: " << static_cast<int>(hr);
    if (com_initialized_) {
      CoUninitialize();
      com_initialized_ = false;
    }
    return hr;
  }
  mf_started_ = true;
  return S_OK;
}

HRESULT WmfH265Encoder::CreateHEVCEncoder() {
  // Enumerate and activate HEVC encoders (prefer hardware)
  MFT_REGISTER_TYPE_INFO output_type = {MFMediaType_Video,
                                        MFVideoFormat_HEVC};
  IMFActivate** activate = nullptr;
  UINT32 count = 0;

  HRESULT hr = MFTEnumEx(
      MFT_CATEGORY_VIDEO_ENCODER,
      MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_ASYNCMFT |
          MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER,
      nullptr, &output_type, &activate, &count);

  if (FAILED(hr) || count == 0) {
    RTC_LOG(LS_ERROR) << "No HEVC encoder MFT found. hr=" << static_cast<int>(hr);
    if (activate) CoTaskMemFree(activate);
    return E_FAIL;
  }

  // Log available encoders
  for (UINT32 i = 0; i < count; i++) {
    LPWSTR friendly_name = nullptr;
    UINT32 name_len = 0;
    activate[i]->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute,
                                    &friendly_name, &name_len);
    if (friendly_name) {
      RTC_LOG(LS_INFO) << "Found HEVC encoder: "
                       << webrtc::ToUtf8(friendly_name, name_len);
      CoTaskMemFree(friendly_name);
    }
  }

  // Destinova: NVIDIA's first, as in wmf_h264_encoder.cc, then the one InitEncode asks for.
  for (UINT32 i = 1; i < count; i++) {
    LPWSTR vendor = nullptr;
    UINT32 vendor_len = 0;
    if (SUCCEEDED(activate[i]->GetAllocatedString(
            MFT_ENUM_HARDWARE_VENDOR_ID_Attribute, &vendor, &vendor_len)) &&
        vendor) {
      const bool nvidia = _wcsicmp(vendor, L"VEN_10DE") == 0;
      CoTaskMemFree(vendor);
      if (nvidia) {
        std::swap(activate[0], activate[i]);
        break;
      }
    }
  }
  mft_count_ = count;
  const UINT32 pick = mft_index_ < count ? mft_index_ : 0;
  mft_name_ = "encoder";
  {
    LPWSTR friendly = nullptr;
    UINT32 friendly_len = 0;
    if (SUCCEEDED(activate[pick]->GetAllocatedString(
            MFT_FRIENDLY_NAME_Attribute, &friendly, &friendly_len)) &&
        friendly) {
      mft_name_ = webrtc::ToUtf8(friendly, friendly_len);
      CoTaskMemFree(friendly);
    }
    // The name goes between brackets in the encoder's name.
    for (char& c : mft_name_) {
      if (c == '(' || c == ')' || c == ',' || c == ';') c = ' ';
    }
  }
  // Only the first may be one that isn't on a graphics card, as before.
  UINT32 url_len = 0;
  const bool hardware = SUCCEEDED(activate[pick]->GetStringLength(
      MFT_ENUM_HARDWARE_URL_Attribute, &url_len));
  hr = pick > 0 && !hardware
           ? MF_E_NOT_FOUND
           : activate[pick]->ActivateObject(IID_PPV_ARGS(&encoder_));

  for (UINT32 i = 0; i < count; i++) {
    activate[i]->Release();
  }
  CoTaskMemFree(activate);

  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "Failed to activate HEVC encoder MFT: " << HrStr(hr);
    return hr;
  }

  Microsoft::WRL::ComPtr<IMFAttributes> attributes;
  hr = encoder_->GetAttributes(&attributes);
  if (SUCCEEDED(hr) && attributes) {
    // Hardware encoders are asynchronous MFTs and stay locked until the
    // client opts in. Every call on a locked MFT (SetInputType included)
    // fails with MF_E_TRANSFORM_ASYNC_LOCKED (0xC00D6D77).
    UINT32 is_async = 0;
    if (FAILED(attributes->GetUINT32(MF_TRANSFORM_ASYNC, &is_async))) {
      is_async = 0;
    }
    if (is_async) {
      hr = attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
      if (FAILED(hr)) {
        RTC_LOG(LS_ERROR) << "Failed to unlock async HEVC encoder MFT: "
                          << HrStr(hr);
        return hr;
      }
      is_async_ = true;
    }
    // Set low-latency mode for real-time encoding.
    attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
  }

  if (is_async_) {
    hr = encoder_.As(&event_generator_);
    if (FAILED(hr)) {
      RTC_LOG(LS_ERROR) << "Async HEVC MFT has no event generator: "
                        << HrStr(hr);
      return hr;
    }
    // Tell the hardware MFT that no DXGI device manager will be supplied, so
    // it configures itself for system-memory input.
    encoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, 0);
  }

  RTC_LOG(LS_INFO) << "HEVC encoder MFT activated successfully ("
                   << (is_async_ ? "async/hardware" : "sync") << ").";
  return S_OK;
}

HRESULT WmfH265Encoder::ConfigureRateControl() {
  Microsoft::WRL::ComPtr<ICodecAPI> codec_api;
  HRESULT hr = encoder_.As(&codec_api);
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "ICodecAPI not available, skipping rate control setup.";
    return S_OK;  // Non-fatal: MFT will use its default
  }

  // Set CBR mode — required for WebRTC real-time streaming
  VARIANT var;
  VariantInit(&var);
  var.vt = VT_UI4;
  var.ulVal = eAVEncCommonRateControlMode_CBR;
  hr = codec_api->SetValue(&CODECAPI_AVEncCommonRateControlMode, &var);
  SetScreenGop(codec_api.Get(), 2 * frame_rate_);
  gop_note_ = ScreenGopNote(codec_api.Get());
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "Failed to set CBR rate control: "
                        << static_cast<int>(hr);
  }

  return S_OK;
}

HRESULT WmfH265Encoder::ConfigureOutputType() {
  {
    // Destinova: real-time settings, as in wmf_h264_encoder.cc. Each is optional.
    Microsoft::WRL::ComPtr<ICodecAPI> api;
    if (SUCCEEDED(encoder_.As(&api))) {
      VARIANT var;
      VariantInit(&var);
      var.vt = VT_UI4;
      var.ulVal = eAVEncCommonRateControlMode_CBR;
      api->SetValue(&CODECAPI_AVEncCommonRateControlMode, &var);
      var.ulVal = std::max<UINT32>(target_bitrate_bps_, 100000);
      api->SetValue(&CODECAPI_AVEncCommonMeanBitRate, &var);
      var.ulVal = 0;
      api->SetValue(&CODECAPI_AVEncMPVDefaultBPictureCount, &var);
      SetScreenGop(api.Get(), 2 * frame_rate_);
      var.vt = VT_BOOL;
      var.boolVal = VARIANT_TRUE;
      api->SetValue(&CODECAPI_AVLowLatencyMode, &var);
    }
  }
  HRESULT hr = MFCreateMediaType(&output_type_);
  if (FAILED(hr)) return hr;

  output_type_->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  output_type_->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_HEVC);
  MFSetAttributeSize(output_type_.Get(), MF_MT_FRAME_SIZE, width_, height_);
  MFSetAttributeRatio(output_type_.Get(), MF_MT_FRAME_RATE, frame_rate_, 1);
  output_type_->SetUINT32(MF_MT_AVG_BITRATE, target_bitrate_bps_);
  output_type_->SetUINT32(MF_MT_INTERLACE_MODE,
                          MFVideoInterlace_Progressive);
  MFSetAttributeRatio(output_type_.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

  // Set HEVC profile to Main
  output_type_->SetUINT32(MF_MT_MPEG2_PROFILE, 1);  // Main profile
  {
    // Destinova: the level this size and frame rate need.
    const uint64_t picture = static_cast<uint64_t>(width_) * static_cast<uint64_t>(height_);
    const uint64_t rate = picture * (frame_rate_ > 0 ? frame_rate_ : 30);
    UINT32 level = 186;  // 6.2
    if (picture <= 2228224 && rate <= 66846720) {
      level = 120;  // 4.0
    } else if (picture <= 2228224 && rate <= 133693440) {
      level = 123;  // 4.1
    } else if (picture <= 8912896 && rate <= 267386880) {
      level = 150;  // 5.0
    } else if (picture <= 8912896 && rate <= 534773760) {
      level = 153;  // 5.1
    } else if (picture <= 8912896 && rate <= 1069547520) {
      level = 156;  // 5.2
    }
    // Main tier 4.1 and 5.0 stop at 20 and 25 Mbps respectively.
    if (max_bitrate_bps_ > 20000000) level = std::max<UINT32>(level, 153);
    output_type_->SetUINT32(MF_MT_MPEG2_LEVEL, level);
  }

  RTC_LOG(LS_INFO) << "SetOutputType output_type_: " << output_type_.Get();

  hr = encoder_->SetOutputType(output_stream_id_, output_type_.Get(), 0);
  if (FAILED(hr)) {
    // Destinova: once more with the level left to the encoder.
    output_type_->DeleteItem(MF_MT_MPEG2_LEVEL);
    hr = encoder_->SetOutputType(output_stream_id_, output_type_.Get(), 0);
  }
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "SetOutputType failed: " << HrStr(hr);
    return hr;
  }

  return S_OK;
}

HRESULT WmfH265Encoder::ConfigureInputType() {
  HRESULT hr = MFCreateMediaType(&input_type_);
  if (FAILED(hr)) return hr;

  input_type_->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  input_type_->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
  MFSetAttributeSize(input_type_.Get(), MF_MT_FRAME_SIZE, width_, height_);
  MFSetAttributeRatio(input_type_.Get(), MF_MT_FRAME_RATE, frame_rate_, 1);
  input_type_->SetUINT32(MF_MT_INTERLACE_MODE,
                         MFVideoInterlace_Progressive);
  MFSetAttributeRatio(input_type_.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

  hr = encoder_->SetInputType(input_stream_id_, input_type_.Get(), 0);
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "SetInputType failed: " << HrStr(hr);
    return hr;
  }

  return S_OK;
}

// Destinova: notes what failed, for the encoder's name.
void WmfH265Encoder::Trouble(const char* step, HRESULT hr) {
  char code[32];
  snprintf(code, sizeof(code), " 0x%08X", static_cast<unsigned int>(hr));
  if (trouble_.size() > 400) return;
  if (!trouble_.empty()) trouble_ += "; ";
  trouble_ += (mft_name_.empty() ? std::string("encoder") : mft_name_) + ": " + step + code;
}

int WmfH265Encoder::InitEncode(const VideoCodec* codec_settings,
                                const Settings& settings) {
  if (!codec_settings) {
    return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;
  }
  trouble_.clear();
  mft_name_.clear();
  dead_ = false;
  mft_count_ = 0;
  for (UINT32 index = 0; index < 4; ++index) {
    mft_index_ = index;
    if (InitEncodeOnce(codec_settings, settings) == WEBRTC_VIDEO_CODEC_OK) {
      return WEBRTC_VIDEO_CODEC_OK;
    }
    if (index + 1 >= mft_count_) break;
  }
  Release();
  Sleep(300);
  mft_index_ = 0;
  if (InitEncodeOnce(codec_settings, settings) == WEBRTC_VIDEO_CODEC_OK) {
    return WEBRTC_VIDEO_CODEC_OK;
  }
  Release();
  dead_ = true;
  RTC_LOG(LS_ERROR) << "WMF H.265 encoder not running: " << trouble_;
  // Not an error for WebRTC: it would send the screen in VP8 instead.
  return WEBRTC_VIDEO_CODEC_OK;
}

int WmfH265Encoder::InitEncodeOnce(const VideoCodec* codec_settings,
                                    const Settings& settings) {
  Release();

  blocked_since_ms_ = -1;
  key_frame_owed_ = false;
  gop_note_.clear();
  codec_settings_ = *codec_settings;
  width_ = codec_settings->width;
  height_ = codec_settings->height;
  target_bitrate_bps_ = codec_settings->startBitrate * 1000;
  max_bitrate_bps_ = codec_settings->maxBitrate * 1000;
  frame_rate_ = codec_settings->maxFramerate;
  if (frame_rate_ == 0) frame_rate_ = 30;

  HRESULT hr = InitMediaFoundation();
  if (FAILED(hr)) {
    Trouble("Media Foundation", hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  hr = CreateHEVCEncoder();
  if (FAILED(hr)) {
    Trouble("opening it", hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  // Get stream IDs
  DWORD input_count = 0, output_count = 0;
  hr = encoder_->GetStreamCount(&input_count, &output_count);
  if (SUCCEEDED(hr) && input_count > 0 && output_count > 0) {
    // Try getting explicit IDs
    std::vector<DWORD> input_ids(input_count), output_ids(output_count);
    hr = encoder_->GetStreamIDs(input_count, input_ids.data(), output_count,
                                output_ids.data());
    if (SUCCEEDED(hr)) {
      input_stream_id_ = input_ids[0];
      output_stream_id_ = output_ids[0];
    } else {
      // If E_NOTIMPL, stream IDs are sequential starting from 0
      input_stream_id_ = 0;
      output_stream_id_ = 0;
    }
  }

  // Must set output type before input type for most MF encoders
  hr = ConfigureOutputType();
  if (FAILED(hr)) {
    Trouble("output type", hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  hr = ConfigureInputType();
  if (FAILED(hr)) {
    Trouble("input type", hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  // Set rate control after media types are configured
  hr = ConfigureRateControl();
  if (FAILED(hr)) {
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  scaled_ = nullptr;

  pending_input_requests_ = 0;
  frame_timing_.clear();
  last_timing_ = FrameTiming();
  vps_.clear();
  sps_.clear();
  pps_.clear();
  params_state_ = 0;

  // Start processing
  hr = encoder_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
  hr = encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  hr = encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "Failed to start encoder streaming: " << HrStr(hr);
    Trouble("start of stream", hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  initialized_ = true;
  RTC_LOG(LS_INFO) << "WMF H.265 encoder initialized: " << width_ << "x"
                   << height_ << " @ " << frame_rate_ << "fps, "
                   << target_bitrate_bps_ / 1000 << " kbps";

  return WEBRTC_VIDEO_CODEC_OK;
}

HRESULT WmfH265Encoder::ProcessInput(const VideoFrame& frame) {
  webrtc::scoped_refptr<I420BufferInterface> i420_buffer =
      frame.video_frame_buffer()->ToI420();

  if (!i420_buffer) return E_FAIL;
  if (i420_buffer->width() != width_ || i420_buffer->height() != height_) {
    if (!scaled_) scaled_ = I420Buffer::Create(width_, height_);
    scaled_->ScaleFrom(*i420_buffer);
    i420_buffer = scaled_;
  }
  int y_stride = i420_buffer->StrideY();
  int u_stride = i420_buffer->StrideU();
  int v_stride = i420_buffer->StrideV();

  // Create NV12 buffer
  int nv12_size = width_ * height_ * 3 / 2;

  // Create MF sample
  Microsoft::WRL::ComPtr<IMFSample> sample;
  HRESULT hr = MFCreateSample(&sample);
  if (FAILED(hr)) return hr;

  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
  hr = MFCreateMemoryBuffer(nv12_size, &buffer);
  if (FAILED(hr)) return hr;

  BYTE* buffer_data = nullptr;
  hr = buffer->Lock(&buffer_data, nullptr, nullptr);
  if (FAILED(hr)) return hr;

  if (libyuv::I420ToNV12(
          i420_buffer->DataY(), y_stride, i420_buffer->DataU(), u_stride,
          i420_buffer->DataV(), v_stride, buffer_data, width_,
          buffer_data + width_ * height_, width_, width_, height_) != 0) {
    buffer->Unlock();
    return E_FAIL;
  }

  hr = buffer->Unlock();
  if (FAILED(hr)) return hr;

  hr = buffer->SetCurrentLength(nv12_size);
  if (FAILED(hr)) return hr;

  hr = sample->AddBuffer(buffer.Get());
  if (FAILED(hr)) return hr;

  // Set sample time (100-nanosecond units)
  LONGLONG sample_time = frame.timestamp_us() * 10;
  sample->SetSampleTime(sample_time);
  sample->SetSampleDuration(static_cast<LONGLONG>(10000000.0 / frame_rate_));

  hr = encoder_->ProcessInput(input_stream_id_, sample.Get(), 0);
  if (FAILED(hr)) return hr;

  // Remember the frame timing so the matching output sample can carry the
  // upstream RTP timestamp even while the MFT keeps frames in flight.
  FrameTiming timing;
  timing.timestamp_us = frame.timestamp_us();
  timing.ntp_time_ms = frame.ntp_time_ms();
  timing.rtp_timestamp = frame.rtp_timestamp();
  frame_timing_[sample_time] = timing;
  last_timing_ = timing;
  while (frame_timing_.size() > kMaxPendingFrameTimings) {
    frame_timing_.erase(frame_timing_.begin());
  }
  return S_OK;
}

int32_t WmfH265Encoder::NextNaluPosition(uint8_t* buffer,
                                          size_t buffer_size,
                                          uint8_t* sc_length) {
  if (buffer_size < 3) return -1;

  *sc_length = 0;
  for (size_t i = 0; i < buffer_size - 3; i++) {
    if (buffer[i] == 0 && buffer[i + 1] == 0) {
      if (buffer[i + 2] == 1) {
        *sc_length = 3;
        return static_cast<int32_t>(i);
      }
      if (i < buffer_size - 4 && buffer[i + 2] == 0 && buffer[i + 3] == 1) {
        *sc_length = 4;
        return static_cast<int32_t>(i);
      }
    }
  }
  return -1;
}

HRESULT WmfH265Encoder::ProcessOutput() {
  MFT_OUTPUT_DATA_BUFFER output_data = {};
  output_data.dwStreamID = output_stream_id_;

  // Check if we need to provide the output sample
  MFT_OUTPUT_STREAM_INFO stream_info = {};
  HRESULT hr = encoder_->GetOutputStreamInfo(output_stream_id_, &stream_info);
  if (FAILED(hr)) return hr;

  bool provides_samples =
      (stream_info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES);

  Microsoft::WRL::ComPtr<IMFSample> output_sample;
  if (!provides_samples) {
    hr = MFCreateSample(&output_sample);
    if (FAILED(hr)) return hr;

    DWORD buffer_size =
        std::max(stream_info.cbSize, static_cast<DWORD>(width_ * height_ * 2));
    hr = output_buffer_.Attach(output_sample.Get(), buffer_size);
    if (FAILED(hr)) return hr;

    output_data.pSample = output_sample.Get();
  }

  DWORD status = 0;
  hr = encoder_->ProcessOutput(0, 1, &output_data, &status);
  if (provides_samples) output_sample.Attach(output_data.pSample);
  if (output_data.pEvents) output_data.pEvents->Release();
  output_data.pEvents = nullptr;

  if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) {
    return hr;  // Not an error, just need more input
  }

  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "ProcessOutput failed: " << HrStr(hr);
    if (output_data.pEvents) output_data.pEvents->Release();
    return hr;
  }

  IMFSample* result_sample =
      provides_samples ? output_data.pSample : output_sample.Get();
  if (!result_sample) {
    if (output_data.pEvents) output_data.pEvents->Release();
    return E_FAIL;
  }

  // Extract encoded data
  Microsoft::WRL::ComPtr<IMFMediaBuffer> result_buffer;
  hr = result_sample->ConvertToContiguousBuffer(&result_buffer);
  if (FAILED(hr)) {
    if (output_data.pEvents) output_data.pEvents->Release();
    return hr;
  }

  BYTE* data = nullptr;
  DWORD data_length = 0;
  hr = result_buffer->Lock(&data, nullptr, &data_length);
  if (FAILED(hr)) {
    if (output_data.pEvents) output_data.pEvents->Release();
    return hr;
  }

  // Match the output sample back to the frame it was produced from; the MFT
  // may hold several frames in flight, so the newest input is not necessarily
  // the frame coming out here.
  FrameTiming timing = last_timing_;
  LONGLONG out_sample_time = 0;
  if (SUCCEEDED(result_sample->GetSampleTime(&out_sample_time))) {
    auto it = frame_timing_.find(out_sample_time);
    if (it != frame_timing_.end()) {
      timing = it->second;
      // Anything older was dropped by the encoder and will never come out.
      frame_timing_.erase(frame_timing_.begin(), std::next(it));
    }
  }

  if (data_length > 0 && callback_) {
    bool is_keyframe = false;
    // Destinova: parameter sets before every key frame.
    const uint8_t* payload = data;
    size_t payload_size = data_length;
    {
      // Keeps the parameter sets found in `bytes`; says which were there.
      auto keep_sets = [this](uint8_t* bytes, size_t byte_count, bool* vps_seen,
                              bool* sps_seen, bool* pps_seen) {
        bool irap = false;
        wmf_headers::VisitNalus(bytes, byte_count, [&](size_t first, size_t last) {
          const uint8_t kind = (bytes[first] >> 1) & 0x3F;
          if (kind >= 16 && kind <= 23) irap = true;
          if (kind == 32) {
            *vps_seen = true;
            vps_.assign(bytes + first, bytes + last);
          } else if (kind == 33) {
            *sps_seen = true;
            sps_.assign(bytes + first, bytes + last);
          } else if (kind == 34) {
            *pps_seen = true;
            pps_.assign(bytes + first, bytes + last);
          }
        });
        return irap;
      };
      bool has_vps = false, has_sps = false, has_pps = false;
      is_keyframe = keep_sets(data, data_length, &has_vps, &has_sps, &has_pps);
      if (is_keyframe && has_vps && has_sps && has_pps) {
        params_state_ = 1;
      } else if (is_keyframe) {
        bool from_header = false;
        if (vps_.empty() || sps_.empty() || pps_.empty()) {
          // None in the stream so far: some encoders give them only with their output type.
          Microsoft::WRL::ComPtr<IMFMediaType> current;
          UINT32 blob_size = 0;
          if (encoder_ &&
              SUCCEEDED(encoder_->GetOutputCurrentType(output_stream_id_, &current)) &&
              current &&
              SUCCEEDED(current->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &blob_size)) &&
              blob_size > 0) {
            std::vector<uint8_t> header(blob_size);
            bool h_vps = false, h_sps = false, h_pps = false;
            if (SUCCEEDED(current->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, header.data(),
                                           blob_size, nullptr))) {
              keep_sets(header.data(), header.size(), &h_vps, &h_sps, &h_pps);
              from_header = h_vps || h_sps || h_pps;
            }
          }
        }
        if (!vps_.empty() && !sps_.empty() && !pps_.empty()) {
          static const uint8_t kStartCode[] = {0, 0, 0, 1};
          with_params_.clear();
          for (const std::vector<uint8_t>* set : {&vps_, &sps_, &pps_}) {
            with_params_.insert(with_params_.end(), kStartCode, kStartCode + 4);
            with_params_.insert(with_params_.end(), set->begin(), set->end());
          }
          with_params_.insert(with_params_.end(), data, data + data_length);
          payload = with_params_.data();
          payload_size = with_params_.size();
          params_state_ = from_header ? 3 : 2;
        } else {
          params_state_ = 4;
        }
      }
    }

    // Create encoded image
    EncodedImage encoded_image;
    encoded_image.SetEncodedData(
        EncodedImageBuffer::Create(payload, payload_size));
    encoded_image._encodedWidth = width_;
    encoded_image._encodedHeight = height_;
    // Preserve the RTP timestamp from the upstream WebRTC frame
    // to avoid drift between encoder and RTP sender.
    encoded_image.SetRtpTimestamp(timing.rtp_timestamp);
    encoded_image.capture_time_ms_ = timing.timestamp_us / 1000;
    encoded_image.ntp_time_ms_ = timing.ntp_time_ms;
    encoded_image._frameType =
        is_keyframe ? VideoFrameType::kVideoFrameKey
                    : VideoFrameType::kVideoFrameDelta;
    encoded_image.SetSpatialIndex(0);

    // Parse bitstream for QP
    bitstream_parser_.ParseBitstream(
        std::span<const uint8_t>(data, data_length));
    
    std::optional<int> qp = bitstream_parser_.GetLastSliceQp();
    if (qp.has_value()) {
      encoded_image.qp_ = *qp;
    } 
    CodecSpecificInfo codec_info;
    codec_info.codecType = kVideoCodecH265;

    callback_->OnEncodedImage(encoded_image, &codec_info);
  }

  result_buffer->Unlock();

  if (output_data.pEvents) {
    output_data.pEvents->Release();
  }

  return S_OK;
}

HRESULT WmfH265Encoder::PumpEvent(bool wait) {
  Microsoft::WRL::ComPtr<IMFMediaEvent> event;
  HRESULT hr =
      event_generator_->GetEvent(wait ? 0 : MF_EVENT_FLAG_NO_WAIT, &event);
  if (FAILED(hr)) return hr;  // Includes MF_E_NO_EVENTS_AVAILABLE.

  MediaEventType type = MEUnknown;
  hr = event->GetType(&type);
  if (FAILED(hr)) return hr;

  switch (type) {
    case METransformNeedInput:
      ++pending_input_requests_;
      return S_OK;
    case METransformHaveOutput:
      hr = ProcessOutput();
      // The MFT is allowed to retract an output request; not an error.
      return hr == MF_E_TRANSFORM_NEED_MORE_INPUT ? S_OK : hr;
    case MEError: {
      HRESULT status = S_OK;
      event->GetStatus(&status);
      RTC_LOG(LS_ERROR) << "HEVC MFT reported MEError: " << HrStr(status);
      return FAILED(status) ? status : E_FAIL;
    }
    default:
      // METransformDrainComplete, METransformMarker, ... nothing to do.
      return S_OK;
  }
}

HRESULT WmfH265Encoder::EncodeAsync(const VideoFrame& frame) {
  int serviced = 0;

  while (!pending_input_requests_ && ++serviced <= kMaxEventsPerEncode) {
    HRESULT event = PumpEvent(/*wait=*/false);
    if (event == MF_E_NO_EVENTS_AVAILABLE) break;
    if (FAILED(event)) return event;
  }
  if (!pending_input_requests_) {
    const int64_t now = webrtc::TimeMillis();
    if (blocked_since_ms_ < 0) blocked_since_ms_ = now;
    return now - blocked_since_ms_ >= 2000 ? E_FAIL : MF_E_NOTACCEPTING;
  }
  blocked_since_ms_ = -1;

  --pending_input_requests_;
  HRESULT hr = ProcessInput(frame);
  if (FAILED(hr)) return hr;

  // Collect everything already queued, without blocking.
  while (++serviced <= kMaxEventsPerEncode) {
    hr = PumpEvent(/*wait=*/false);
    if (hr == MF_E_NO_EVENTS_AVAILABLE) break;
    if (FAILED(hr)) return hr;
  }
  return S_OK;
}

int WmfH265Encoder::Encode(const VideoFrame& input_image,
                            const std::vector<VideoFrameType>* frame_types) {
  // Destinova: no encoder could be started (its name says why); nothing goes out.
  if (dead_) return WEBRTC_VIDEO_CODEC_OK;
  if (!initialized_ || !callback_) {
    return WEBRTC_VIDEO_CODEC_UNINITIALIZED;
  }

  // Check for keyframe request
  bool force_key_frame = key_frame_owed_;
  key_frame_owed_ = false;
  if (frame_types) {
    for (const auto& frame_type : *frame_types) {
      if (frame_type == VideoFrameType::kVideoFrameKey) {
        force_key_frame = true;
        break;
      }
    }
  }

  if (force_key_frame) {
    // Request IDR from MFT via CODECAPI
    Microsoft::WRL::ComPtr<ICodecAPI> codec_api;
    HRESULT hr = encoder_.As(&codec_api);
    if (SUCCEEDED(hr)) {
      VARIANT var;
      VariantInit(&var);
      var.vt = VT_UI4;
      var.ulVal = 1;
      codec_api->SetValue(&CODECAPI_AVEncVideoForceKeyFrame, &var);
    }
  }

  if (is_async_) {
    HRESULT async_hr = EncodeAsync(input_image);
    if (async_hr == MF_E_NOTACCEPTING) {
      key_frame_owed_ = force_key_frame;
      return WEBRTC_VIDEO_CODEC_OK;
    }
    if (FAILED(async_hr)) {
      RTC_LOG(LS_ERROR) << "Async HEVC encode failed: " << HrStr(async_hr);
      return WEBRTC_VIDEO_CODEC_ERROR;
    }
    return WEBRTC_VIDEO_CODEC_OK;
  }

  // Process input
  HRESULT hr = ProcessInput(input_image);
  if (hr == MF_E_NOTACCEPTING) {
    // MFT input buffer full — drain output first, then retry
    while (true) {
      HRESULT out_hr = ProcessOutput();
      if (out_hr == MF_E_TRANSFORM_NEED_MORE_INPUT || FAILED(out_hr)) break;
    }
    hr = ProcessInput(input_image);
  }
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "ProcessInput failed: " << HrStr(hr);
    return WEBRTC_VIDEO_CODEC_ERROR;
  }

  // Try to get output
  while (true) {
    hr = ProcessOutput();
    if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) {
      break;  // Need more input before getting output
    }
    if (FAILED(hr)) {
      break;
    }
  }

  return WEBRTC_VIDEO_CODEC_OK;
}

int WmfH265Encoder::RegisterEncodeCompleteCallback(
    EncodedImageCallback* callback) {
  callback_ = callback;
  return WEBRTC_VIDEO_CODEC_OK;
}

void WmfH265Encoder::SetRates(const RateControlParameters& parameters) {
  if (!initialized_ || !encoder_) return;

  if (parameters.framerate_fps >= 1)
    frame_rate_ = static_cast<uint32_t>(parameters.framerate_fps + 0.5);
  const uint32_t bps = parameters.bitrate.get_sum_bps();
  if (!bps || bps == target_bitrate_bps_) return;

  // Update bitrate via CODECAPI
  Microsoft::WRL::ComPtr<ICodecAPI> codec_api;
  HRESULT hr = encoder_.As(&codec_api);
  if (SUCCEEDED(hr)) {
    VARIANT var;
    VariantInit(&var);
    var.vt = VT_UI4;
    var.ulVal = bps;
    if (SUCCEEDED(codec_api->SetValue(&CODECAPI_AVEncCommonMeanBitRate, &var)))
      target_bitrate_bps_ = bps;
  }
}

VideoEncoder::EncoderInfo WmfH265Encoder::GetEncoderInfo() const {
  EncoderInfo info;
  const char* params =
      params_state_ == 1   ? "key frames come with parameter sets"
      : params_state_ == 2 ? "parameter sets added to key frames"
      : params_state_ == 3 ? "parameter sets added from the output type"
      : params_state_ == 4 ? "key frames without parameter sets"
                           : "";
  std::string notes;
  auto note = [&notes](const std::string& text) {
    if (text.empty()) return;
    if (!notes.empty()) notes += "; ";
    notes += text;
  };
  if (dead_) {
    note(trouble_);
  } else {
    note(mft_name_);
    note(gop_note_);
    note(params);
    if (!trouble_.empty()) note("started after: " + trouble_);
  }
  info.implementation_name = dead_ ? "H265 encoder not running" : "WMF_H265";
  if (!notes.empty()) info.implementation_name += " (" + notes + ")";
  info.is_hardware_accelerated = true;
  info.supports_native_handle = false;
  info.supports_simulcast = false;
  info.requested_resolution_alignment = 2;  // NV12 requires even dimensions
  return info;
}

int WmfH265Encoder::Release() {
  if (encoder_) {
    // Flush before ending the stream so no trailing output is handed to a
    // callback that may already be gone.
    encoder_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    // Destinova: async hardware MFTs hold a reference to themselves until shut down.
    Microsoft::WRL::ComPtr<IMFShutdown> shutdown;
    if (SUCCEEDED(encoder_.As(&shutdown))) shutdown->Shutdown();
    encoder_.Reset();
  }

  event_generator_.Reset();
  output_buffer_.Reset();
  scaled_ = nullptr;
  input_type_.Reset();
  output_type_.Reset();

  is_async_ = false;
  pending_input_requests_ = 0;
  frame_timing_.clear();
  last_timing_ = FrameTiming();
  vps_.clear();
  sps_.clear();
  pps_.clear();

  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }

  if (com_initialized_) {
    CoUninitialize();
    com_initialized_ = false;
  }

  initialized_ = false;
  return WEBRTC_VIDEO_CODEC_OK;
}

}  // namespace webrtc
