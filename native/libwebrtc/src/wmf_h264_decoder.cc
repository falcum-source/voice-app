// Destinova: H.264 and H.265 decoding on the graphics card. See wmf_h264_decoder.h.
// Follows wmf_h265_decoder.cc from webrtc-sdk/libwebrtc (BSD-3-Clause), plus the Direct3D device that makes Windows'
// decoder use the graphics card.

#include "src/win/wmf_h264_decoder.h"

#include <codecapi.h>
#include <d3d10.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <iterator>
#include <vector>

#include "api/video/encoded_image.h"
#include "api/video/video_frame.h"
#include "modules/video_coding/include/video_error_codes.h"
#include "rtc_base/logging.h"
#include "rtc_base/string_utils.h"
#include "third_party/libyuv/include/libyuv/convert.h"

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "mf.lib")
#pragma comment(lib, "d3d11.lib")

namespace webrtc {
namespace {

std::string HrStr(HRESULT hr) {
  char buf[16];
  std::snprintf(buf, sizeof(buf), "0x%08lX", static_cast<unsigned long>(hr));
  return std::string(buf);
}

// Pictures waiting in the decoder: a frame not seen within this many later ones was dropped by it.
constexpr size_t kMaxPendingTimings = 32;
// Pictures handed out per Decode at most (one, sometimes two, come out at a time).
constexpr int kMaxOutputsPerDecode = 16;

const GUID& SubtypeFor(VideoCodecType codec) {
  return codec == kVideoCodecH265 ? MFVideoFormat_HEVC : MFVideoFormat_H264;
}

// Windows' decoders for `codec` that run in the calling thread (asynchronous ones need an event loop; Windows' own
// decoders, the ones with graphics card support, are synchronous), best first. The caller releases them and frees
// the array.
HRESULT EnumDecoders(VideoCodecType codec, IMFActivate*** activate,
                     UINT32* count) {
  MFT_REGISTER_TYPE_INFO input = {MFMediaType_Video, SubtypeFor(codec)};
  HRESULT hr = MFTEnumEx(
      MFT_CATEGORY_VIDEO_DECODER,
      MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_LOCALMFT | MFT_ENUM_FLAG_SORTANDFILTER,
      &input, nullptr, activate, count);
  if (FAILED(hr)) return hr;
  return *count > 0 ? S_OK : E_FAIL;
}

std::string FriendlyName(IMFActivate* activate) {
  LPWSTR name = nullptr;
  UINT32 len = 0;
  std::string result = "video decoder";
  if (SUCCEEDED(activate->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute,
                                             &name, &len)) &&
      name) {
    result = webrtc::ToUtf8(name, len);
    CoTaskMemFree(name);
  }
  return result;
}

void SetCodecBool(ICodecAPI* api, const GUID& key, bool value) {
  VARIANT var;
  VariantInit(&var);
  var.vt = VT_BOOL;
  var.boolVal = value ? VARIANT_TRUE : VARIANT_FALSE;
  api->SetValue(&key, &var);
}

}  // namespace

WmfH264Decoder::WmfH264Decoder(VideoCodecType codec)
    : codec_(codec), pool_(/*zero_initialize=*/false) {}

WmfH264Decoder::~WmfH264Decoder() {
  Release();
}

bool WmfH264Decoder::IsSupported(VideoCodecType codec) {
  static const bool h264 = Check(kVideoCodecH264);
  static const bool h265 = Check(kVideoCodecH265);
  return codec == kVideoCodecH265 ? h265 : h264;
}

bool WmfH264Decoder::Check(VideoCodecType codec) {
  {
    HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool uninit_com = SUCCEEDED(com_hr);
    if (FAILED(MFStartup(MF_VERSION))) {
      if (uninit_com) CoUninitialize();
      return false;
    }
    bool found = false;
    IMFActivate** activate = nullptr;
    UINT32 count = 0;
    if (SUCCEEDED(EnumDecoders(codec, &activate, &count))) {
      for (UINT32 i = 0; i < count && !found; i++) {
        UINT32 d3d11_aware = 0;
        found = SUCCEEDED(activate[i]->GetUINT32(MF_SA_D3D11_AWARE,
                                                 &d3d11_aware)) &&
                d3d11_aware;
      }
    }
    if (activate) {
      for (UINT32 i = 0; i < count; i++) activate[i]->Release();
      CoTaskMemFree(activate);
    }
    MFShutdown();
    if (uninit_com) CoUninitialize();
    // Without a graphics card (or a driver for it), Direct3D can't make a hardware device.
    if (found) {
      Microsoft::WRL::ComPtr<ID3D11Device> device;
      found = SUCCEEDED(D3D11CreateDevice(
          nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
          D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
          &device, nullptr, nullptr));
    }
    RTC_LOG(LS_INFO) << (codec == kVideoCodecH265 ? "H.265" : "H.264")
                     << (found ? " is decoded on the graphics card where it can be."
                               : ": no graphics card decoder; decoded on the processor.");
    return found;
  }
}

HRESULT WmfH264Decoder::CreateDevice() {
  const D3D_FEATURE_LEVEL levels[] = {
      D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0, D3D_FEATURE_LEVEL_9_3};
  const UINT flags = D3D11_CREATE_DEVICE_VIDEO_SUPPORT;
  HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                 flags, levels, ARRAYSIZE(levels),
                                 D3D11_SDK_VERSION, &device_, nullptr,
                                 &context_);
  if (hr == E_INVALIDARG) {
    // Windows without Direct3D 11.1 doesn't know the first level.
    hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
                           levels + 1, ARRAYSIZE(levels) - 1,
                           D3D11_SDK_VERSION, &device_, nullptr, &context_);
  }
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "H.264 decoder: no Direct3D device: " << HrStr(hr);
    return hr;
  }
  // The decoder uses the device from its own threads too.
  Microsoft::WRL::ComPtr<ID3D10Multithread> multithread;
  if (SUCCEEDED(device_.As(&multithread))) {
    multithread->SetMultithreadProtected(TRUE);
  }
  hr = MFCreateDXGIDeviceManager(&reset_token_, &device_manager_);
  if (FAILED(hr)) return hr;
  return device_manager_->ResetDevice(device_.Get(), reset_token_);
}

HRESULT WmfH264Decoder::CreateDecoder() {
  IMFActivate** activate = nullptr;
  UINT32 count = 0;
  HRESULT hr = EnumDecoders(codec_, &activate, &count);
  if (FAILED(hr)) {
    if (activate) CoTaskMemFree(activate);
    return hr;
  }
  hr = E_FAIL;
  for (UINT32 i = 0; i < count && !decoder_; i++) {
    UINT32 d3d11_aware = 0;
    if (FAILED(activate[i]->GetUINT32(MF_SA_D3D11_AWARE, &d3d11_aware)) ||
        !d3d11_aware) {
      continue;
    }
    Microsoft::WRL::ComPtr<IMFTransform> decoder;
    if (FAILED(activate[i]->ActivateObject(IID_PPV_ARGS(&decoder)))) continue;
    // The graphics card: a decoder that won't take the device isn't used (the CPU decoder is better then).
    hr = decoder->ProcessMessage(
        MFT_MESSAGE_SET_D3D_MANAGER,
        reinterpret_cast<ULONG_PTR>(device_manager_.Get()));
    if (FAILED(hr)) {
      RTC_LOG(LS_WARNING) << FriendlyName(activate[i])
                          << " won't use the graphics card: " << HrStr(hr);
      activate[i]->ShutdownObject();
      continue;
    }
    name_ = FriendlyName(activate[i]);
    decoder_ = decoder;
  }
  for (UINT32 i = 0; i < count; i++) activate[i]->Release();
  CoTaskMemFree(activate);
  if (!decoder_) return FAILED(hr) ? hr : E_FAIL;

  // Each picture out as soon as it's decoded (WebRTC's H.264 and H.265 have no B-frames to wait for).
  Microsoft::WRL::ComPtr<IMFAttributes> attributes;
  if (SUCCEEDED(decoder_->GetAttributes(&attributes)) && attributes) {
    attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
  }
  Microsoft::WRL::ComPtr<ICodecAPI> api;
  if (SUCCEEDED(decoder_.As(&api))) {
    SetCodecBool(api.Get(), CODECAPI_AVLowLatencyMode, true);
    if (codec_ == kVideoCodecH264) {
      SetCodecBool(api.Get(), CODECAPI_AVDecVideoAcceleration_H264, true);
    }
  }
  return S_OK;
}

HRESULT WmfH264Decoder::SetOutputNv12() {
  for (DWORD i = 0;; i++) {
    Microsoft::WRL::ComPtr<IMFMediaType> type;
    HRESULT hr = decoder_->GetOutputAvailableType(output_stream_id_, i, &type);
    if (FAILED(hr)) return hr;  // MF_E_NO_MORE_TYPES: no NV12
    GUID subtype = GUID_NULL;
    if (FAILED(type->GetGUID(MF_MT_SUBTYPE, &subtype)) ||
        subtype != MFVideoFormat_NV12) {
      continue;
    }
    hr = decoder_->SetOutputType(output_stream_id_, type.Get(), 0);
    if (FAILED(hr)) return hr;

    UINT32 w = 0, h = 0;
    MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &w, &h);
    coded_width_ = w;
    coded_height_ = h;
    UINT32 stride = 0;
    stride_ = SUCCEEDED(type->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride))
                  ? static_cast<LONG>(stride)
                  : static_cast<LONG>(w);
    // The picture without the decoder's padding (a 1080p video is decoded 1088 high).
    MFVideoArea area = {};
    UINT32 area_size = 0;
    if (SUCCEEDED(type->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE,
                                reinterpret_cast<UINT8*>(&area), sizeof(area),
                                &area_size)) &&
        area_size == sizeof(area) && area.Area.cx > 0 && area.Area.cy > 0) {
      offset_x_ = static_cast<UINT32>(std::max<LONG>(area.OffsetX.value, 0));
      offset_y_ = static_cast<UINT32>(std::max<LONG>(area.OffsetY.value, 0));
      width_ = std::min<UINT32>(area.Area.cx, w - std::min(offset_x_, w));
      height_ = std::min<UINT32>(area.Area.cy, h - std::min(offset_y_, h));
    } else {
      offset_x_ = offset_y_ = 0;
      width_ = w;
      height_ = h;
    }
    // Even offsets and sizes: the colour planes are half size.
    offset_x_ &= ~1u;
    offset_y_ &= ~1u;
    width_ &= ~1u;
    height_ &= ~1u;

    MFT_OUTPUT_STREAM_INFO info = {};
    if (SUCCEEDED(decoder_->GetOutputStreamInfo(output_stream_id_, &info))) {
      output_provides_samples_ =
          (info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES |
                           MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES)) != 0;
      output_buffer_size_ = info.cbSize;
    }
    staging_.Reset();
    RTC_LOG(LS_INFO) << name_ << ": decoding " << width_ << "x" << height_
                     << " on the graphics card";
    return S_OK;
  }
}

bool WmfH264Decoder::Configure(const Settings& settings) {
  Release();

  HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (SUCCEEDED(com_hr)) {
    com_initialized_ = true;
  } else if (com_hr != RPC_E_CHANGED_MODE) {
    return false;
  }
  if (FAILED(MFStartup(MF_VERSION))) {
    Release();
    return false;
  }
  mf_started_ = true;

  if (FAILED(CreateDevice()) || FAILED(CreateDecoder())) {
    Release();
    return false;
  }

  DWORD input_count = 0, output_count = 0;
  if (SUCCEEDED(decoder_->GetStreamCount(&input_count, &output_count)) &&
      input_count > 0 && output_count > 0) {
    std::vector<DWORD> input_ids(input_count), output_ids(output_count);
    if (SUCCEEDED(decoder_->GetStreamIDs(input_count, input_ids.data(),
                                         output_count, output_ids.data()))) {
      input_stream_id_ = input_ids[0];
      output_stream_id_ = output_ids[0];
    }
  }

  Microsoft::WRL::ComPtr<IMFMediaType> input;
  HRESULT hr = MFCreateMediaType(&input);
  if (SUCCEEDED(hr)) {
    input->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    input->SetGUID(MF_MT_SUBTYPE, SubtypeFor(codec_));
    input->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    RenderResolution size = settings.max_render_resolution();
    if (size.Valid()) {
      MFSetAttributeSize(input.Get(), MF_MT_FRAME_SIZE, size.Width(),
                         size.Height());
    }
    hr = decoder_->SetInputType(input_stream_id_, input.Get(), 0);
  }
  if (SUCCEEDED(hr)) hr = SetOutputNv12();
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << name_ << ": setting up failed: " << HrStr(hr);
    Release();
    return false;
  }

  decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  if (std::optional<int> size = settings.buffer_pool_size()) {
    static_cast<void>(pool_.Resize(*size));
  }
  initialized_ = true;
  return true;
}

HRESULT WmfH264Decoder::FeedInput(const EncodedImage& image) {
  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
  HRESULT hr = MFCreateMemoryBuffer(static_cast<DWORD>(image.size()), &buffer);
  if (FAILED(hr)) return hr;
  BYTE* dst = nullptr;
  hr = buffer->Lock(&dst, nullptr, nullptr);
  if (FAILED(hr)) return hr;
  std::memcpy(dst, image.data(), image.size());
  buffer->Unlock();
  buffer->SetCurrentLength(static_cast<DWORD>(image.size()));

  Microsoft::WRL::ComPtr<IMFSample> sample;
  hr = MFCreateSample(&sample);
  if (FAILED(hr)) return hr;
  sample->AddBuffer(buffer.Get());
  const LONGLONG time = next_sample_time_;
  sample->SetSampleTime(time);
  sample->SetSampleDuration(1);
  if (image.IsKey()) {
    sample->SetUINT32(MFSampleExtension_CleanPoint, TRUE);
  }

  hr = decoder_->ProcessInput(input_stream_id_, sample.Get(), 0);
  if (FAILED(hr)) return hr;
  ++next_sample_time_;

  FrameTiming timing;
  timing.rtp_timestamp = image.RtpTimestamp();
  timing.ntp_time_ms = image.NtpTimeMs();
  if (const ColorSpace* color_space = image.ColorSpace()) {
    timing.color_space = *color_space;
  }
  timings_[time] = timing;
  while (timings_.size() > kMaxPendingTimings) timings_.erase(timings_.begin());
  return S_OK;
}

HRESULT WmfH264Decoder::DrainOutput() {
  for (int i = 0; i < kMaxOutputsPerDecode; i++) {
    MFT_OUTPUT_DATA_BUFFER output = {};
    output.dwStreamID = output_stream_id_;
    Microsoft::WRL::ComPtr<IMFSample> own_sample;
    if (!output_provides_samples_) {
      HRESULT hr = MFCreateSample(&own_sample);
      if (FAILED(hr)) return hr;
      Microsoft::WRL::ComPtr<IMFMediaBuffer> own_buffer;
      DWORD size = std::max<DWORD>(
          output_buffer_size_, std::max<UINT32>(coded_width_, 16) *
                                   std::max<UINT32>(coded_height_, 16) * 3 / 2);
      hr = MFCreateMemoryBuffer(size, &own_buffer);
      if (FAILED(hr)) return hr;
      own_sample->AddBuffer(own_buffer.Get());
      output.pSample = own_sample.Get();
    }

    DWORD status = 0;
    HRESULT hr = decoder_->ProcessOutput(0, 1, &output, &status);
    if (output.pEvents) {
      output.pEvents->Release();
      output.pEvents = nullptr;
    }
    if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return S_OK;
    if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
      // The video's size is known (first key frame) or changed: the output is set up again.
      hr = SetOutputNv12();
      if (FAILED(hr)) return hr;
      continue;
    }
    if (FAILED(hr)) {
      RTC_LOG(LS_ERROR) << name_ << ": ProcessOutput failed: " << HrStr(hr);
      return hr;
    }

    // A sample the decoder made is ours to release.
    Microsoft::WRL::ComPtr<IMFSample> sample;
    if (output_provides_samples_) {
      sample.Attach(output.pSample);
    } else {
      sample = own_sample;
    }
    if (sample) {
      hr = Deliver(sample.Get());
      if (FAILED(hr)) return hr;
    }
  }
  return S_OK;
}

scoped_refptr<I420Buffer> WmfH264Decoder::ReadBack(IMFMediaBuffer* buffer) {
  Microsoft::WRL::ComPtr<IMFDXGIBuffer> dxgi;
  if (FAILED(buffer->QueryInterface(IID_PPV_ARGS(&dxgi)))) return nullptr;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
  if (FAILED(dxgi->GetResource(IID_PPV_ARGS(&texture)))) return nullptr;
  UINT subresource = 0;
  dxgi->GetSubresourceIndex(&subresource);

  D3D11_TEXTURE2D_DESC desc = {};
  texture->GetDesc(&desc);
  if (desc.Format != DXGI_FORMAT_NV12) return nullptr;
  D3D11_TEXTURE2D_DESC staging_desc = {};
  if (staging_) staging_->GetDesc(&staging_desc);
  if (!staging_ || staging_desc.Width != desc.Width ||
      staging_desc.Height != desc.Height) {
    staging_.Reset();
    D3D11_TEXTURE2D_DESC want = {};
    want.Width = desc.Width;
    want.Height = desc.Height;
    want.MipLevels = 1;
    want.ArraySize = 1;
    want.Format = DXGI_FORMAT_NV12;
    want.SampleDesc.Count = 1;
    want.Usage = D3D11_USAGE_STAGING;
    want.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    if (FAILED(device_->CreateTexture2D(&want, nullptr, &staging_))) {
      return nullptr;
    }
  }

  // One picture of the decoder's set (a texture array) into the copy the processor can read.
  context_->CopySubresourceRegion(staging_.Get(), 0, 0, 0, 0, texture.Get(),
                                  subresource, nullptr);
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  if (FAILED(context_->Map(staging_.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
    return nullptr;
  }
  const UINT32 width = std::min(width_, desc.Width - std::min(offset_x_, desc.Width)) & ~1u;
  const UINT32 height = std::min(height_, desc.Height - std::min(offset_y_, desc.Height)) & ~1u;
  scoped_refptr<I420Buffer> frame;
  if (width > 0 && height > 0) {
    frame = pool_.CreateI420Buffer(width, height);
    if (!frame) frame = I420Buffer::Create(width, height);
    const uint8_t* y = static_cast<const uint8_t*>(mapped.pData);
    const int pitch = static_cast<int>(mapped.RowPitch);
    // NV12: the colour plane comes right after the full-height brightness plane.
    const uint8_t* uv = y + static_cast<size_t>(pitch) * desc.Height;
    libyuv::NV12ToI420(y + offset_y_ * pitch + offset_x_, pitch,
                       uv + (offset_y_ / 2) * pitch + offset_x_, pitch,
                       frame->MutableDataY(), frame->StrideY(),
                       frame->MutableDataU(), frame->StrideU(),
                       frame->MutableDataV(), frame->StrideV(), width, height);
  }
  context_->Unmap(staging_.Get(), 0);
  return frame;
}

scoped_refptr<I420Buffer> WmfH264Decoder::ReadMemory(IMFMediaBuffer* buffer) {
  BYTE* data = nullptr;
  DWORD length = 0;
  if (FAILED(buffer->Lock(&data, nullptr, &length))) return nullptr;
  const int pitch = stride_ > 0 ? stride_ : static_cast<int>(coded_width_);
  const size_t needed = static_cast<size_t>(pitch) * coded_height_ * 3 / 2;
  scoped_refptr<I420Buffer> frame;
  if (width_ > 0 && height_ > 0 && length >= needed) {
    frame = pool_.CreateI420Buffer(width_, height_);
    if (!frame) frame = I420Buffer::Create(width_, height_);
    const uint8_t* y = data;
    const uint8_t* uv = data + static_cast<size_t>(pitch) * coded_height_;
    libyuv::NV12ToI420(y + offset_y_ * pitch + offset_x_, pitch,
                       uv + (offset_y_ / 2) * pitch + offset_x_, pitch,
                       frame->MutableDataY(), frame->StrideY(),
                       frame->MutableDataU(), frame->StrideU(),
                       frame->MutableDataV(), frame->StrideV(), width_,
                       height_);
  }
  buffer->Unlock();
  return frame;
}

HRESULT WmfH264Decoder::Deliver(IMFSample* sample) {
  FrameTiming timing;
  LONGLONG time = -1;
  if (SUCCEEDED(sample->GetSampleTime(&time))) {
    auto it = timings_.find(time);
    if (it != timings_.end()) {
      timing = it->second;
      timings_.erase(timings_.begin(), std::next(it));
    } else if (!timings_.empty()) {
      // Shouldn't happen; the oldest frame waiting is the best guess.
      timing = timings_.begin()->second;
      timings_.erase(timings_.begin());
    }
  }

  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
  HRESULT hr = sample->GetBufferByIndex(0, &buffer);
  if (FAILED(hr)) return hr;
  scoped_refptr<I420Buffer> frame = ReadBack(buffer.Get());
  if (!frame) {
    Microsoft::WRL::ComPtr<IMFMediaBuffer> contiguous;
    if (SUCCEEDED(sample->ConvertToContiguousBuffer(&contiguous))) {
      frame = ReadMemory(contiguous.Get());
    }
  }
  if (!frame) {
    RTC_LOG(LS_ERROR) << name_ << ": couldn't read a decoded picture";
    return E_FAIL;
  }
  if (!callback_) return S_OK;

  VideoFrame::Builder builder;
  builder.set_video_frame_buffer(frame)
      .set_rtp_timestamp(timing.rtp_timestamp)
      .set_ntp_time_ms(timing.ntp_time_ms);
  if (timing.color_space) builder.set_color_space(*timing.color_space);
  VideoFrame decoded = builder.build();
  callback_->Decoded(decoded, std::nullopt, std::nullopt);
  return S_OK;
}

int32_t WmfH264Decoder::Decode(const EncodedImage& input_image,
                               bool missing_frames,
                               int64_t render_time_ms) {
  if (!initialized_ || !callback_) return WEBRTC_VIDEO_CODEC_UNINITIALIZED;
  if (!input_image.data() || input_image.size() == 0) {
    return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;
  }

  HRESULT hr = FeedInput(input_image);
  if (hr == MF_E_NOTACCEPTING) {
    // Full: take out what's decoded, then try again.
    hr = DrainOutput();
    if (SUCCEEDED(hr)) hr = FeedInput(input_image);
  }
  if (SUCCEEDED(hr)) hr = DrainOutput();
  if (FAILED(hr)) {
    // The CPU decoder takes over this video (see the factory); it asks for a key frame to start from.
    RTC_LOG(LS_ERROR) << name_ << ": decoding failed (" << HrStr(hr)
                      << "), using the software decoder.";
    return WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE;
  }
  return WEBRTC_VIDEO_CODEC_OK;
}

int32_t WmfH264Decoder::RegisterDecodeCompleteCallback(
    DecodedImageCallback* callback) {
  callback_ = callback;
  return WEBRTC_VIDEO_CODEC_OK;
}

int32_t WmfH264Decoder::Release() {
  if (decoder_) {
    decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
    decoder_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    decoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, 0);
    decoder_.Reset();
  }
  staging_.Reset();
  device_manager_.Reset();
  context_.Reset();
  device_.Reset();
  timings_.clear();
  next_sample_time_ = 0;
  coded_width_ = coded_height_ = width_ = height_ = 0;
  offset_x_ = offset_y_ = 0;
  stride_ = 0;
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

const char* WmfH264Decoder::ImplementationName() const {
  return codec_ == kVideoCodecH265 ? "WMF_H265 (graphics card)"
                                   : "WMF_H264 (graphics card)";
}

VideoDecoder::DecoderInfo WmfH264Decoder::GetDecoderInfo() const {
  DecoderInfo info;
  info.implementation_name = ImplementationName();
  info.is_hardware_accelerated = true;
  return info;
}

}  // namespace webrtc
