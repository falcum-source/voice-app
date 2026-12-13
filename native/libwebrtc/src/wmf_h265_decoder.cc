// Destinova: H.265 decoding through Windows Media Foundation. See wmf_h265_decoder.h.

#include "src/win/wmf_h265_decoder.h"

#include <codecapi.h>
#include <d3d11_4.h>
#include <strmif.h>
#include <wmcodecdsp.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <functional>
#include <iterator>
#include <mutex>
#include <string>

#include "api/video/i420_buffer.h"
#include "api/video/video_frame_buffer.h"
#include "modules/video_coding/include/video_error_codes.h"
#include "rtc_base/logging.h"
#include "rtc_base/string_utils.h"
#include "third_party/libyuv/include/libyuv/convert.h"

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "mf.lib")

namespace webrtc {
namespace {

std::string HrStr(HRESULT hr) {
  char buf[16];
  std::snprintf(buf, sizeof(buf), "0x%08lX", static_cast<unsigned long>(hr));
  return std::string(buf);
}

// Sample times handed to the decoder: one frame at 60 fps apart, in 100 ns units. Only used to match a decoded
// picture to the frame it came from.
constexpr int64_t kSampleStep = 166667;
constexpr size_t kMaxPending = 64;
// Frames fed without a picture coming out before the decoder is taken as stuck.
constexpr int kMaxFramesWithoutPicture = 90;
// Failures in a row on the graphics card before it decodes on the processor instead.
constexpr int kMaxGpuErrors = 3;
// Pictures taken out per frame at most (one is usual).
constexpr int kMaxDrains = 16;

// The first synchronous decoder that takes H.265 (Microsoft's, from the HEVC Video Extensions; hardware decoders are
// asynchronous and need a different way of driving, so they are left out). Activated and with its input type set.
HRESULT FindDecoder(const GUID& subtype, Microsoft::WRL::ComPtr<IMFTransform>* out) {
  MFT_REGISTER_TYPE_INFO input = {MFMediaType_Video, subtype};
  IMFActivate** activate = nullptr;
  UINT32 count = 0;
  HRESULT hr = MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER,
                         MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_LOCALMFT |
                             MFT_ENUM_FLAG_SORTANDFILTER,
                         &input, nullptr, &activate, &count);
  if (FAILED(hr) || count == 0) {
    if (activate) CoTaskMemFree(activate);
    return FAILED(hr) ? hr : MF_E_TOPO_CODEC_NOT_FOUND;
  }
  hr = MF_E_TOPO_CODEC_NOT_FOUND;
  for (UINT32 i = 0; i < count; i++) {
    if (SUCCEEDED(hr)) {
      activate[i]->Release();
      continue;
    }
    Microsoft::WRL::ComPtr<IMFTransform> transform;
    if (FAILED(activate[i]->ActivateObject(IID_PPV_ARGS(&transform)))) {
      activate[i]->Release();
      continue;
    }
    UINT32 async = 0;
    Microsoft::WRL::ComPtr<IMFAttributes> attributes;
    if (SUCCEEDED(transform->GetAttributes(&attributes)) && attributes) {
      attributes->GetUINT32(MF_TRANSFORM_ASYNC, &async);
    }
    Microsoft::WRL::ComPtr<IMFMediaType> type;
    bool takes_hevc = !async && SUCCEEDED(MFCreateMediaType(&type)) &&
                      SUCCEEDED(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) &&
                      SUCCEEDED(type->SetGUID(MF_MT_SUBTYPE, subtype)) &&
                      SUCCEEDED(type->SetUINT32(MF_MT_INTERLACE_MODE,
                                                MFVideoInterlace_Progressive)) &&
                      SUCCEEDED(transform->SetInputType(0, type.Get(), 0));
    LPWSTR name = nullptr;
    UINT32 name_len = 0;
    activate[i]->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute, &name, &name_len);
    std::string friendly = name ? ToUtf8(name, name_len) : std::string("?");
    if (name) CoTaskMemFree(name);
    if (takes_hevc) {
      RTC_LOG(LS_INFO) << "Video decoder: " << friendly;
      *out = transform;
      hr = S_OK;
    } else {
      RTC_LOG(LS_INFO) << "Video decoder left out: " << friendly << (async ? " (asynchronous)" : "");
      activate[i]->ShutdownObject();
    }
    activate[i]->Release();
  }
  CoTaskMemFree(activate);
  return hr;
}

// FFmpeg's H.265 decoder, for computers without Windows' (no HEVC Video Extensions): its LGPL DLLs ship next to the
// app (build.yml) and are loaded when needed, so nothing of FFmpeg is built into this library. Only functions are
// called, and only the first fields of AVPacket and AVFrame are read, which have stayed the same since FFmpeg 4.
struct FfPacket {  // AVPacket's first fields
  void* buf;
  int64_t pts;
  int64_t dts;
  uint8_t* data;
  int size;
};
struct FfFrame {  // AVFrame's first fields
  uint8_t* data[8];
  int linesize[8];
  uint8_t** extended_data;
  int width;
  int height;
  int nb_samples;
  int format;  // 0: yuv420p
};
constexpr int kFfPadding = 64;  // AV_INPUT_BUFFER_PADDING_SIZE

struct Ffmpeg {
  const void* (*find_decoder_by_name)(const char*) = nullptr;
  void* (*alloc_context3)(const void*) = nullptr;
  int (*open2)(void*, const void*, void**) = nullptr;
  void (*free_context)(void**) = nullptr;
  int (*send_packet)(void*, const void*) = nullptr;
  int (*receive_frame)(void*, void*) = nullptr;
  void (*flush_buffers)(void*) = nullptr;
  void* (*packet_alloc)() = nullptr;
  void (*packet_free)(void**) = nullptr;
  void* (*frame_alloc)() = nullptr;
  void (*frame_free)(void**) = nullptr;
  void (*frame_unref)(void*) = nullptr;
  int (*opt_set)(void*, const char*, const char*, int) = nullptr;
  bool ok = false;
};

template <typename T>
bool Load(HMODULE module, const char* name, T* fn) {
  *fn = reinterpret_cast<T>(GetProcAddress(module, name));
  return *fn != nullptr;
}

const Ffmpeg& LoadFfmpeg() {
  static Ffmpeg ff;
  static std::once_flag once;
  std::call_once(once, [] {
    // Newest first: avcodec 62 / avutil 60 is FFmpeg 8, 61 / 59 is 7, 60 / 58 is 6.
    static const wchar_t* const kVersions[][2] = {
        {L"avcodec-62.dll", L"avutil-60.dll"},
        {L"avcodec-61.dll", L"avutil-59.dll"},
        {L"avcodec-60.dll", L"avutil-58.dll"}};
    for (const auto& names : kVersions) {
      HMODULE avcodec = LoadLibraryExW(names[0], nullptr, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS |
                                                              LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
      if (!avcodec) continue;
      HMODULE avutil = LoadLibraryExW(names[1], nullptr, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS |
                                                             LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
      if (!avutil) {
        FreeLibrary(avcodec);
        continue;
      }
      bool ok = Load(avcodec, "avcodec_find_decoder_by_name", &ff.find_decoder_by_name) &&
                Load(avcodec, "avcodec_alloc_context3", &ff.alloc_context3) &&
                Load(avcodec, "avcodec_open2", &ff.open2) &&
                Load(avcodec, "avcodec_free_context", &ff.free_context) &&
                Load(avcodec, "avcodec_send_packet", &ff.send_packet) &&
                Load(avcodec, "avcodec_receive_frame", &ff.receive_frame) &&
                Load(avcodec, "avcodec_flush_buffers", &ff.flush_buffers) &&
                Load(avcodec, "av_packet_alloc", &ff.packet_alloc) &&
                Load(avcodec, "av_packet_free", &ff.packet_free) &&
                Load(avutil, "av_frame_alloc", &ff.frame_alloc) &&
                Load(avutil, "av_frame_free", &ff.frame_free) &&
                Load(avutil, "av_frame_unref", &ff.frame_unref) &&
                Load(avutil, "av_opt_set", &ff.opt_set) &&
                ff.find_decoder_by_name("hevc") != nullptr;
      if (ok) {
        ff.ok = true;
        RTC_LOG(LS_INFO) << "FFmpeg H.265 decoder found: " << ToUtf8(names[0], wcslen(names[0]));
        return;  // the DLLs stay loaded
      }
      FreeLibrary(avutil);
      FreeLibrary(avcodec);
    }
    RTC_LOG(LS_INFO) << "No FFmpeg H.265 decoder next to the app";
  });
  return ff;
}

// For testing FFmpeg's decoder on a computer that has Windows' one: DESTINOVA_H265=ffmpeg in the environment.
bool ForceFfmpeg() {
  wchar_t value[16] = {};
  DWORD n = GetEnvironmentVariableW(L"DESTINOVA_H265", value, 16);
  return n > 0 && n < 16 && _wcsicmp(value, L"ffmpeg") == 0;
}

}  // namespace

WmfH265Decoder::WmfH265Decoder(bool h264) : h264_(h264) {}

const GUID& WmfH265Decoder::Subtype() const {
  return h264_ ? MFVideoFormat_H264 : MFVideoFormat_HEVC;
}

bool WmfH265Decoder::IsH264Supported() {
  static std::once_flag once;
  static bool supported = false;
  std::call_once(once, [] {
    HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (SUCCEEDED(MFStartup(MF_VERSION))) {
      Microsoft::WRL::ComPtr<IMFTransform> decoder;
      supported = SUCCEEDED(FindDecoder(MFVideoFormat_H264, &decoder));
      decoder.Reset();
      MFShutdown();
    }
    if (SUCCEEDED(com)) CoUninitialize();
    RTC_LOG(LS_INFO) << "Windows H.264 decoder " << (supported ? "found" : "not found");
  });
  return supported;
}

WmfH265Decoder::~WmfH265Decoder() {
  Release();
}

std::unique_ptr<WmfH265Decoder> WmfH265Decoder::Create() {
  if (!IsSupported()) return nullptr;
  return std::make_unique<WmfH265Decoder>();
}

bool WmfH265Decoder::IsSupported() {
  static std::once_flag once;
  static bool supported = false;
  std::call_once(once, [] {
    HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (!ForceFfmpeg() && SUCCEEDED(MFStartup(MF_VERSION))) {
      Microsoft::WRL::ComPtr<IMFTransform> decoder;
      supported = SUCCEEDED(FindDecoder(MFVideoFormat_HEVC, &decoder));
      decoder.Reset();
      MFShutdown();
    }
    if (SUCCEEDED(com)) CoUninitialize();
    if (!supported) {
      RTC_LOG(LS_WARNING) << "No Windows H.265 decoder (HEVC Video Extensions not installed?), trying FFmpeg's";
      supported = LoadFfmpeg().ok;
    }
  });
  return supported;
}

bool WmfH265Decoder::Configure(const Settings& settings) {
  // The decoder is started with the first frame, on the thread that decodes.
  Release();
  return true;
}

HRESULT WmfH265Decoder::SetUpGpu() {
  static const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0};
  HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                 D3D11_CREATE_DEVICE_VIDEO_SUPPORT, levels,
                                 static_cast<UINT>(std::size(levels)), D3D11_SDK_VERSION,
                                 &device_, nullptr, nullptr);
  if (FAILED(hr)) {
    hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                           D3D11_CREATE_DEVICE_VIDEO_SUPPORT, levels + 1, 1,
                           D3D11_SDK_VERSION, &device_, nullptr, nullptr);
  }
  if (FAILED(hr)) return hr;
  // The decoder uses the device from its own threads too.
  Microsoft::WRL::ComPtr<ID3D11Multithread> multithread;
  if (SUCCEEDED(device_.As(&multithread))) multithread->SetMultithreadProtected(TRUE);
  hr = MFCreateDXGIDeviceManager(&reset_token_, &device_manager_);
  if (FAILED(hr)) return hr;
  hr = device_manager_->ResetDevice(device_.Get(), reset_token_);
  if (FAILED(hr)) return hr;
  hr = decoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                                reinterpret_cast<ULONG_PTR>(device_manager_.Get()));
  return hr;
}

HRESULT WmfH265Decoder::Start(bool use_gpu) {
  Stop();
  if (wmf_failed_) return StartFfmpeg();
  HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (SUCCEEDED(com)) com_initialized_ = true;  // left on for this thread: it may be another thread that stops us
  HRESULT hr = MFStartup(MF_VERSION);
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << "MFStartup failed: " << HrStr(hr);
    return hr;
  }
  mf_started_ = true;

  hr = !h264_ && ForceFfmpeg() ? MF_E_TOPO_CODEC_NOT_FOUND : FindDecoder(Subtype(), &decoder_);
  if (FAILED(hr)) {
    Stop();
    // H.264: WebRTC's own decoder takes over (see GetDecoderInfo's caller, the fallback wrapper).
    return h264_ ? hr : StartFfmpeg();
  }

  Microsoft::WRL::ComPtr<IMFAttributes> attributes;
  UINT32 d3d11_aware = 0;
  if (SUCCEEDED(decoder_->GetAttributes(&attributes)) && attributes) {
    attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
    attributes->GetUINT32(MF_SA_D3D11_AWARE, &d3d11_aware);
  }
  Microsoft::WRL::ComPtr<ICodecAPI> api;
  if (SUCCEEDED(decoder_.As(&api))) {
    VARIANT value;
    VariantInit(&value);
    value.vt = VT_BOOL;
    value.boolVal = VARIANT_TRUE;
    api->SetValue(&CODECAPI_AVLowLatencyMode, &value);
  }

  DWORD input_count = 0, output_count = 0;
  input_stream_id_ = output_stream_id_ = 0;
  if (SUCCEEDED(decoder_->GetStreamCount(&input_count, &output_count)) && input_count == 1 &&
      output_count == 1) {
    DWORD in_id = 0, out_id = 0;
    if (SUCCEEDED(decoder_->GetStreamIDs(1, &in_id, 1, &out_id))) {
      input_stream_id_ = in_id;
      output_stream_id_ = out_id;
    }
  }

  gpu_ = false;
  if (use_gpu && d3d11_aware) {
    hr = SetUpGpu();
    if (SUCCEEDED(hr)) {
      gpu_ = true;
    } else {
      RTC_LOG(LS_WARNING) << Name() << ": no graphics card (" << HrStr(hr) << ")";
      decoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, 0);
      device_manager_.Reset();
      device_.Reset();
    }
  }

  // H.264 only on the graphics card: on the processor, WebRTC's own decoder does as well (the fallback wrapper).
  if (h264_ && !gpu_) {
    Stop();
    return E_FAIL;
  }

  // The input type again (FindDecoder set it, but the graphics card can change what the decoder takes).
  Microsoft::WRL::ComPtr<IMFMediaType> input;
  hr = MFCreateMediaType(&input);
  if (SUCCEEDED(hr)) hr = input->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  if (SUCCEEDED(hr)) hr = input->SetGUID(MF_MT_SUBTYPE, Subtype());
  if (SUCCEEDED(hr)) hr = input->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  if (SUCCEEDED(hr)) hr = decoder_->SetInputType(input_stream_id_, input.Get(), 0);
  if (SUCCEEDED(hr)) hr = SetOutputType();
  if (FAILED(hr)) {
    RTC_LOG(LS_ERROR) << Name() << " setup failed: " << HrStr(hr) << (gpu_ ? " (graphics card)" : "");
    bool was_gpu = gpu_;
    Stop();
    if (h264_) return hr;
    return was_gpu ? Start(false) : StartFfmpeg();
  }

  decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
  started_ = true;
  need_key_frame_ = true;
  errors_ = 0;
  frames_without_picture_ = 0;
  RTC_LOG(LS_INFO) << Name() << " started " << (gpu_ ? "on the graphics card" : "on the processor");
  return S_OK;
}

HRESULT WmfH265Decoder::StartFfmpeg() {
  const Ffmpeg& ff = LoadFfmpeg();
  if (!ff.ok) {
    RTC_LOG(LS_ERROR) << "No H.265 decoder at all";
    return MF_E_TOPO_CODEC_NOT_FOUND;
  }
  const void* codec = ff.find_decoder_by_name("hevc");
  ff_context_ = ff.alloc_context3(codec);
  if (!ff_context_) return E_OUTOFMEMORY;
  // Each picture out as soon as it's in, on a few of the processor's cores.
  ff.opt_set(ff_context_, "flags", "low_delay", 0);
  ff.opt_set(ff_context_, "threads", "4", 0);
  ff.opt_set(ff_context_, "thread_type", "slice", 0);
  if (ff.open2(ff_context_, codec, nullptr) < 0) {
    ff.free_context(&ff_context_);
    return E_FAIL;
  }
  ff_packet_ = ff.packet_alloc();
  ff_frame_ = ff.frame_alloc();
  if (!ff_packet_ || !ff_frame_) {
    Stop();
    return E_OUTOFMEMORY;
  }
  software_ = true;
  started_ = true;
  need_key_frame_ = true;
  errors_ = 0;
  frames_without_picture_ = 0;
  RTC_LOG(LS_INFO) << "H.265 decoder started: FFmpeg, on the processor";
  return S_OK;
}

int32_t WmfH265Decoder::DecodeFfmpeg(const EncodedImage& input_image) {
  const Ffmpeg& ff = LoadFfmpeg();
  ff_input_.assign(input_image.data(), input_image.data() + input_image.size());
  ff_input_.resize(input_image.size() + kFfPadding, 0);
  auto* packet = static_cast<FfPacket*>(ff_packet_);
  packet->data = ff_input_.data();
  packet->size = static_cast<int>(input_image.size());
  packet->pts = next_sample_time_;
  packet->dts = next_sample_time_;
  int sent = ff.send_packet(ff_context_, ff_packet_);
  packet->data = nullptr;
  packet->size = 0;
  if (sent < 0) return Fail(E_FAIL, "FFmpeg input");
  need_key_frame_ = false;
  frames_without_picture_++;

  // Pictures come out in the order they went in (low delay, and screens are sent without B-frames).
  while (ff.receive_frame(ff_context_, ff_frame_) == 0) {
    frames_without_picture_ = 0;
    auto* frame = static_cast<FfFrame*>(ff_frame_);
    Pending from = {};
    bool have = !pending_.empty();
    if (have) {
      from = pending_.front();
      pending_.pop_front();
    }
    if (have && callback_ && frame->format == 0 && frame->width > 0 && frame->height > 0) {
      scoped_refptr<I420Buffer> i420 = I420Buffer::Create(frame->width, frame->height);
      libyuv::I420Copy(frame->data[0], frame->linesize[0], frame->data[1], frame->linesize[1],
                       frame->data[2], frame->linesize[2], i420->MutableDataY(), i420->StrideY(),
                       i420->MutableDataU(), i420->StrideU(), i420->MutableDataV(), i420->StrideV(),
                       frame->width, frame->height);
      VideoFrame decoded = VideoFrame::Builder()
                               .set_video_frame_buffer(i420)
                               .set_timestamp_rtp(from.rtp_timestamp)
                               .set_ntp_time_ms(from.ntp_time_ms)
                               .build();
      callback_->Decoded(decoded);
    }
    ff.frame_unref(ff_frame_);
  }
  if (frames_without_picture_ > kMaxFramesWithoutPicture) {
    frames_without_picture_ = 0;
    return Fail(E_FAIL, "FFmpeg making pictures");
  }
  errors_ = 0;
  return WEBRTC_VIDEO_CODEC_OK;
}

void WmfH265Decoder::Stop() {
  if (software_ || ff_context_ || ff_packet_ || ff_frame_) {
    const Ffmpeg& ff = LoadFfmpeg();
    if (ff_frame_) ff.frame_free(&ff_frame_);
    if (ff_packet_) ff.packet_free(&ff_packet_);
    if (ff_context_) ff.free_context(&ff_context_);
    software_ = false;
  }
  if (decoder_) {
    if (started_) {
      decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
      decoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    }
    if (device_manager_) decoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, 0);
    decoder_.Reset();
  }
  staging_.Reset();
  context_.Reset();
  device_manager_.Reset();
  device_.Reset();
  if (mf_started_) {
    MFShutdown();
    mf_started_ = false;
  }
  started_ = false;
  gpu_ = false;
  pending_.clear();
  coded_width_ = coded_height_ = visible_width_ = visible_height_ = 0;
}

HRESULT WmfH265Decoder::SetOutputType() {
  HRESULT hr = MF_E_INVALIDMEDIATYPE;
  for (DWORD i = 0;; i++) {
    Microsoft::WRL::ComPtr<IMFMediaType> type;
    HRESULT enum_hr = decoder_->GetOutputAvailableType(output_stream_id_, i, &type);
    if (FAILED(enum_hr)) break;
    GUID subtype = GUID_NULL;
    if (FAILED(type->GetGUID(MF_MT_SUBTYPE, &subtype)) || subtype != MFVideoFormat_NV12) continue;
    hr = decoder_->SetOutputType(output_stream_id_, type.Get(), 0);
    if (FAILED(hr)) continue;

    UINT32 width = 0, height = 0;
    MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &width, &height);
    coded_width_ = width;
    coded_height_ = height;
    visible_width_ = width;
    visible_height_ = height;
    MFVideoArea area = {};
    UINT32 area_size = 0;
    if (SUCCEEDED(type->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE, reinterpret_cast<UINT8*>(&area),
                                sizeof(area), &area_size)) &&
        area_size == sizeof(area) && area.Area.cx > 0 && area.Area.cy > 0) {
      visible_width_ = std::min<UINT32>(static_cast<UINT32>(area.Area.cx), width);
      visible_height_ = std::min<UINT32>(static_cast<UINT32>(area.Area.cy), height);
    }
    UINT32 stride = 0;
    default_stride_ = SUCCEEDED(type->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride))
                          ? std::abs(static_cast<LONG>(static_cast<INT32>(stride)))
                          : static_cast<LONG>(width);

    MFT_OUTPUT_STREAM_INFO info = {};
    if (SUCCEEDED(decoder_->GetOutputStreamInfo(output_stream_id_, &info))) {
      provides_samples_ = (info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES |
                                           MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES)) != 0;
      output_size_ = info.cbSize;
    }
    RTC_LOG(LS_INFO) << Name() << " output: NV12 " << width << "x" << height << ", showing "
                     << visible_width_ << "x" << visible_height_;
    return S_OK;
  }
  return hr;
}

HRESULT WmfH265Decoder::Feed(const uint8_t* data, size_t size, int64_t sample_time, bool key) {
  Microsoft::WRL::ComPtr<IMFSample> sample;
  HRESULT hr = MFCreateSample(&sample);
  if (FAILED(hr)) return hr;
  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
  hr = MFCreateMemoryBuffer(static_cast<DWORD>(size), &buffer);
  if (FAILED(hr)) return hr;
  BYTE* dst = nullptr;
  hr = buffer->Lock(&dst, nullptr, nullptr);
  if (FAILED(hr)) return hr;
  std::memcpy(dst, data, size);
  buffer->Unlock();
  buffer->SetCurrentLength(static_cast<DWORD>(size));
  sample->AddBuffer(buffer.Get());
  sample->SetSampleTime(sample_time);
  sample->SetSampleDuration(kSampleStep);
  if (key) sample->SetUINT32(MFSampleExtension_CleanPoint, TRUE);

  hr = decoder_->ProcessInput(input_stream_id_, sample.Get(), 0);
  if (hr == MF_E_NOTACCEPTING) {
    // Pictures waiting to be taken out first.
    for (int i = 0; i < kMaxDrains; i++) {
      HRESULT out = Drain();
      if (out == MF_E_TRANSFORM_NEED_MORE_INPUT) break;
      if (FAILED(out)) return out;
    }
    hr = decoder_->ProcessInput(input_stream_id_, sample.Get(), 0);
  }
  return hr;
}

HRESULT WmfH265Decoder::Drain() {
  MFT_OUTPUT_DATA_BUFFER output = {};
  output.dwStreamID = output_stream_id_;
  Microsoft::WRL::ComPtr<IMFSample> own;
  if (!provides_samples_) {
    HRESULT hr = MFCreateSample(&own);
    if (FAILED(hr)) return hr;
    DWORD size = std::max<DWORD>(output_size_, (std::max<UINT32>(coded_width_, 16) *
                                                std::max<UINT32>(coded_height_, 16) * 3) / 2);
    Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
    hr = MFCreateAlignedMemoryBuffer(size, MF_64_BYTE_ALIGNMENT, &buffer);
    if (FAILED(hr)) return hr;
    own->AddBuffer(buffer.Get());
    output.pSample = own.Get();
  }
  DWORD status = 0;
  HRESULT hr = decoder_->ProcessOutput(0, 1, &output, &status);
  if (output.pEvents) {
    output.pEvents->Release();
    output.pEvents = nullptr;
  }
  IMFSample* made = provides_samples_ ? output.pSample : nullptr;
  if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
    if (made) made->Release();
    HRESULT set = SetOutputType();
    return FAILED(set) ? set : S_FALSE;  // try again with the new picture size
  }
  if (SUCCEEDED(hr) && output.pSample && !DeliverPicture(output.pSample) && !h264_) {
    hr = E_FAIL;
  }
  if (made) made->Release();
  return hr;
}

bool WmfH265Decoder::DeliverPicture(IMFSample* sample) {
  if (h264_) frames_without_picture_ = 0;
  // The frame this picture came from.
  LONGLONG time = 0;
  sample->GetSampleTime(&time);
  while (!pending_.empty() && pending_.front().sample_time < time) pending_.pop_front();
  if (pending_.empty()) return false;
  Pending from = pending_.front();
  if (from.sample_time == time) pending_.pop_front();
  if (!callback_ || visible_width_ == 0 || visible_height_ == 0) return false;

  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->GetBufferByIndex(0, &buffer))) return false;

  const uint8_t* y = nullptr;
  const uint8_t* uv = nullptr;
  LONG pitch = 0;
  UINT32 rows = coded_height_;  // the rows the luma plane takes before the chroma one starts
  std::function<void()> unlock;

  Microsoft::WRL::ComPtr<IMFDXGIBuffer> dxgi;
  Microsoft::WRL::ComPtr<IMF2DBuffer> buffer2d;
  if (SUCCEEDED(buffer.As(&dxgi))) {
    // On the graphics card: copied to a texture the processor can read.
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    UINT index = 0;
    if (FAILED(dxgi->GetResource(IID_PPV_ARGS(&texture))) || FAILED(dxgi->GetSubresourceIndex(&index))) return false;
    D3D11_TEXTURE2D_DESC desc = {};
    texture->GetDesc(&desc);
    if (desc.Format != DXGI_FORMAT_NV12) return false;
    if (!device_) return false;
    if (!context_) device_->GetImmediateContext(&context_);
    D3D11_TEXTURE2D_DESC have = {};
    if (staging_) staging_->GetDesc(&have);
    if (!staging_ || have.Width != desc.Width || have.Height != desc.Height) {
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
      if (FAILED(device_->CreateTexture2D(&want, nullptr, &staging_))) return false;
    }
    context_->CopySubresourceRegion(staging_.Get(), 0, 0, 0, 0, texture.Get(), index, nullptr);
    D3D11_MAPPED_SUBRESOURCE mapped = {};
    if (FAILED(context_->Map(staging_.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return false;
    y = static_cast<const uint8_t*>(mapped.pData);
    pitch = static_cast<LONG>(mapped.RowPitch);
    rows = desc.Height;
    unlock = [this] { context_->Unmap(staging_.Get(), 0); };
  } else if (SUCCEEDED(buffer.As(&buffer2d))) {
    BYTE* scan0 = nullptr;
    if (FAILED(buffer2d->Lock2D(&scan0, &pitch))) return false;
    if (pitch < 0) {  // bottom-up: never for NV12, but not read wrongly if it is
      buffer2d->Unlock2D();
      return false;
    }
    y = scan0;
    unlock = [buffer2d] { buffer2d->Unlock2D(); };
  } else {
    BYTE* data = nullptr;
    DWORD length = 0;
    if (FAILED(buffer->Lock(&data, nullptr, &length))) return false;
    pitch = default_stride_ > 0 ? default_stride_ : static_cast<LONG>(coded_width_);
    if (length < static_cast<DWORD>(pitch) * rows * 3 / 2) {
      buffer->Unlock();
      return false;
    }
    y = data;
    unlock = [buffer] { buffer->Unlock(); };
  }
  uv = y + static_cast<size_t>(pitch) * rows;

  scoped_refptr<I420Buffer> i420 =
      I420Buffer::Create(static_cast<int>(visible_width_), static_cast<int>(visible_height_));
  libyuv::NV12ToI420(y, pitch, uv, pitch, i420->MutableDataY(), i420->StrideY(),
                     i420->MutableDataU(), i420->StrideU(), i420->MutableDataV(), i420->StrideV(),
                     static_cast<int>(visible_width_), static_cast<int>(visible_height_));
  unlock();

  VideoFrame frame = VideoFrame::Builder()
                         .set_video_frame_buffer(i420)
                         .set_timestamp_rtp(from.rtp_timestamp)
                         .set_ntp_time_ms(from.ntp_time_ms)
                         .build();
  callback_->Decoded(frame);
  frames_without_picture_ = 0;
  errors_ = 0;
  return true;
}

int32_t WmfH265Decoder::Fail(HRESULT hr, const char* where) {
  RTC_LOG(LS_WARNING) << Name() << ": " << where << " failed: " << HrStr(hr)
                      << (gpu_ ? " (graphics card)" : "");
  errors_++;
  need_key_frame_ = true;
  pending_.clear();
  if (h264_ && (errors_ >= kMaxGpuErrors || hr == E_FAIL)) {
    // WebRTC's own H.264 decoder takes over for this stream.
    RTC_LOG(LS_WARNING) << Name() << ": handing over to WebRTC's decoder";
    Stop();
    return WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE;
  }
  // A transform can accept every input but never deliver a usable picture.
  // Change only the local decoder. WebRTC requests a fresh HEVC key frame.
  if (!h264_ && !software_ && (errors_ >= kMaxGpuErrors || hr == E_FAIL) && LoadFfmpeg().ok) {
    RTC_LOG(LS_WARNING) << Name() << ": retrying H.265 with FFmpeg";
    wmf_failed_ = true;
    Stop();
  } else if (gpu_ && (errors_ >= kMaxGpuErrors || hr == E_FAIL)) {
    RTC_LOG(LS_WARNING) << Name() << ": decoding on the processor from now on";
    gpu_failed_ = true;
    Stop();
  } else if (decoder_) {
    decoder_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
  } else if (software_ && ff_context_) {
    LoadFfmpeg().flush_buffers(ff_context_);
  }
  // An error makes WebRTC ask the sender for a new key frame.
  return WEBRTC_VIDEO_CODEC_ERROR;
}

int32_t WmfH265Decoder::Decode(const EncodedImage& input_image, bool missing_frames,
                               int64_t render_time_ms) {
  if (!callback_) return WEBRTC_VIDEO_CODEC_UNINITIALIZED;
  if (input_image.data() == nullptr || input_image.size() == 0) {
    return WEBRTC_VIDEO_CODEC_ERR_PARAMETER;
  }
  if (!started_ && FAILED(Start(!gpu_failed_))) {
    return h264_ ? WEBRTC_VIDEO_CODEC_FALLBACK_SOFTWARE : WEBRTC_VIDEO_CODEC_ERROR;
  }

  bool key = input_image._frameType == VideoFrameType::kVideoFrameKey;
  if (need_key_frame_ && !key) return WEBRTC_VIDEO_CODEC_ERROR;  // nothing to decode it from: asks for a key frame

  int64_t time = next_sample_time_;
  next_sample_time_ += kSampleStep;
  pending_.push_back({time, input_image.RtpTimestamp(), input_image.ntp_time_ms_});
  while (pending_.size() > kMaxPending) pending_.pop_front();

  if (software_) return DecodeFfmpeg(input_image);

  HRESULT hr = Feed(input_image.data(), input_image.size(), time, key);
  if (FAILED(hr)) return Fail(hr, "input");
  need_key_frame_ = false;
  frames_without_picture_++;

  for (int i = 0; i < kMaxDrains; i++) {
    hr = Drain();
    if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) break;
    if (hr == S_FALSE) continue;
    if (FAILED(hr)) return Fail(hr, "output");
  }
  if (frames_without_picture_ > kMaxFramesWithoutPicture) {
    frames_without_picture_ = 0;
    return Fail(E_FAIL, "making pictures");
  }
  // HEVC errors clear only after a picture reaches WebRTC.
  if (h264_) errors_ = 0;
  return WEBRTC_VIDEO_CODEC_OK;
}

int32_t WmfH265Decoder::RegisterDecodeCompleteCallback(DecodedImageCallback* callback) {
  callback_ = callback;
  return WEBRTC_VIDEO_CODEC_OK;
}

int32_t WmfH265Decoder::Release() {
  Stop();
  wmf_failed_ = false;
  need_key_frame_ = true;
  errors_ = 0;
  return WEBRTC_VIDEO_CODEC_OK;
}

const char* WmfH265Decoder::Name() const {
  return h264_ ? "H.264 decoder" : "H.265 decoder";
}

// The names the app shows ("Playing on your graphics card / processor", voice.dart's onGraphicsCard): WMF_… on the
// graphics card; FFmpeg_… and MF_… (Microsoft's decoder on the processor) not.
const char* WmfH265Decoder::ImplementationName() const {
  if (software_) return "FFmpeg_H265";
  if (h264_) return "WMF_H264";
  return started_ && !gpu_ ? "MF_H265_processor" : "WMF_H265";
}

VideoDecoder::DecoderInfo WmfH265Decoder::GetDecoderInfo() const {
  DecoderInfo info;
  info.implementation_name = ImplementationName();
  info.is_hardware_accelerated = gpu_;
  return info;
}

}  // namespace webrtc
