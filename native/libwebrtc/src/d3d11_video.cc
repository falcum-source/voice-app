// Destinova: shared screens on the graphics card. See d3d11_video.h.

#include "src/win/d3d11_video.h"

#include <dxgi1_2.h>
#include <mferror.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cwctype>
#include <utility>

#include "api/make_ref_counted.h"
#include "rtc_base/logging.h"
#include "rtc_base/time_utils.h"
#include "third_party/libyuv/include/libyuv/convert.h"
#include "third_party/libyuv/include/libyuv/convert_from.h"

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfuuid.lib")

using Microsoft::WRL::ComPtr;

namespace webrtc {
namespace {

constexpr UINT kNvidia = 0x10DE;
// The most textures of one size kept for reuse.
constexpr size_t kPoolSize = 8;
// The most video processors (one per input and output size) kept.
constexpr size_t kMaxProcessors = 16;
// How long a borrowed texture is waited on at most.
constexpr int64_t kMaxWaitMs = 100;

// Created once and never freed: encoders and buffers may use the device until the process ends.
Mutex* CreationMutex() {
  static Mutex* mutex = new Mutex();
  return mutex;
}
D3D11Video* g_video = nullptr;
bool g_tried_device = false;
bool g_tried_texture_device = false;

std::string VendorString(UINT vendor_id) {
  char buf[16];
  std::snprintf(buf, sizeof(buf), "VEN_%04X", vendor_id);
  return std::string(buf);
}

// The vendors ("VEN_10DE", ...) of this computer's hardware H.264 encoders.
std::vector<std::string> HardwareEncoderVendors() {
  std::vector<std::string> vendors;
  HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (SUCCEEDED(MFStartup(MF_VERSION))) {
    MFT_REGISTER_TYPE_INFO output_type = {MFMediaType_Video, MFVideoFormat_H264};
    IMFActivate** activate = nullptr;
    UINT32 count = 0;
    if (SUCCEEDED(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
                            MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER,
                            nullptr, &output_type, &activate, &count))) {
      for (UINT32 i = 0; i < count; i++) {
        LPWSTR vendor = nullptr;
        UINT32 len = 0;
        if (SUCCEEDED(activate[i]->GetAllocatedString(
                MFT_ENUM_HARDWARE_VENDOR_ID_Attribute, &vendor, &len)) &&
            vendor) {
          std::string name;
          for (UINT32 c = 0; c < len; c++) {
            name.push_back(static_cast<char>(towupper(vendor[c])));
          }
          vendors.push_back(name);
          CoTaskMemFree(vendor);
        }
        activate[i]->Release();
      }
      CoTaskMemFree(activate);
    }
    MFShutdown();
  }
  if (SUCCEEDED(com_hr)) CoUninitialize();
  return vendors;
}

bool HasEncoderFor(const std::vector<std::string>& vendors, UINT vendor_id) {
  const std::string want = VendorString(vendor_id);
  for (const std::string& v : vendors) {
    if (v == want) return true;
  }
  return false;
}

// The hardware graphics cards, NVIDIA's first.
std::vector<ComPtr<IDXGIAdapter1>> Adapters() {
  std::vector<ComPtr<IDXGIAdapter1>> first, rest;
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return first;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND;
       i++) {
    DXGI_ADAPTER_DESC1 desc;
    if (SUCCEEDED(adapter->GetDesc1(&desc)) &&
        !(desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) {
      (desc.VendorId == kNvidia ? first : rest).push_back(adapter);
    }
    adapter.Reset();
  }
  first.insert(first.end(), rest.begin(), rest.end());
  return first;
}

UINT VendorOf(IDXGIAdapter1* adapter) {
  DXGI_ADAPTER_DESC1 desc;
  return SUCCEEDED(adapter->GetDesc1(&desc)) ? desc.VendorId : 0;
}

ComPtr<ID3D11Device> CreateDevice(IDXGIAdapter1* adapter) {
  const UINT flags =
      D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT;
  const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1,
                                      D3D_FEATURE_LEVEL_11_0};
  ComPtr<ID3D11Device> device;
  HRESULT hr = D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                 flags, levels, 2, D3D11_SDK_VERSION, &device,
                                 nullptr, nullptr);
  if (hr == E_INVALIDARG) {
    // Windows without 11.1.
    hr = D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, flags,
                           levels + 1, 1, D3D11_SDK_VERSION, &device, nullptr,
                           nullptr);
  }
  if (FAILED(hr)) device.Reset();
  return device;
}

// Holds the device's lock (the one Media Foundation's encoders take too) for a run of calls.
class DeviceLock {
 public:
  explicit DeviceLock(ID3D11Multithread* multithread) : mt_(multithread) {
    if (mt_) mt_->Enter();
  }
  ~DeviceLock() {
    if (mt_) mt_->Leave();
  }
  DeviceLock(const DeviceLock&) = delete;
  DeviceLock& operator=(const DeviceLock&) = delete;

 private:
  ID3D11Multithread* mt_;
};

}  // namespace

// ---------- D3D11NV12Buffer ----------

const char D3D11NV12Buffer::kRepresentation[] = "Destinova D3D11 NV12";

D3D11NV12Buffer* D3D11NV12Buffer::From(VideoFrameBuffer* buffer) {
  if (!buffer || buffer->type() != Type::kNative ||
      buffer->storage_representation() != kRepresentation) {
    return nullptr;
  }
  return static_cast<D3D11NV12Buffer*>(buffer);
}

D3D11NV12Buffer::D3D11NV12Buffer(D3D11Video* video,
                                 ComPtr<ID3D11Texture2D> texture,
                                 int width,
                                 int height)
    : video_(video), texture_(std::move(texture)), width_(width), height_(height) {}

D3D11NV12Buffer::~D3D11NV12Buffer() {
  video_->ReturnTexture(std::move(texture_));
}

VideoFrameBuffer::Type D3D11NV12Buffer::type() const {
  return Type::kNative;
}

int D3D11NV12Buffer::width() const {
  return width_;
}

int D3D11NV12Buffer::height() const {
  return height_;
}

std::string D3D11NV12Buffer::storage_representation() const {
  return kRepresentation;
}

scoped_refptr<I420BufferInterface> D3D11NV12Buffer::ToI420() {
  scoped_refptr<I420BufferInterface> i420 = video_->ReadI420(*this);
  if (!i420) {
    // Black rather than nothing: callers expect a frame.
    scoped_refptr<I420Buffer> black = I420Buffer::Create(width_, height_);
    I420Buffer::SetBlack(black.get());
    i420 = black;
  }
  return i420;
}

scoped_refptr<VideoFrameBuffer> D3D11NV12Buffer::CropAndScale(
    int offset_x,
    int offset_y,
    int crop_width,
    int crop_height,
    int scaled_width,
    int scaled_height) {
  scoped_refptr<D3D11NV12Buffer> scaled =
      video_->Scale(*this, offset_x, offset_y, crop_width, crop_height,
                    scaled_width, scaled_height);
  if (scaled) return scaled;
  // The processor way, as for any frame.
  return VideoFrameBuffer::CropAndScale(offset_x, offset_y, crop_width,
                                        crop_height, scaled_width,
                                        scaled_height);
}

// ---------- D3D11Video ----------

D3D11Video::D3D11Video(ComPtr<ID3D11Device> device, UINT vendor_id)
    : device_(std::move(device)), vendor_(VendorString(vendor_id)) {}

D3D11Video::~D3D11Video() = default;

D3D11Video* D3D11Video::Create(ComPtr<ID3D11Device> device, UINT vendor_id) {
  D3D11Video* video = new D3D11Video(std::move(device), vendor_id);
  if (!video->Init()) {
    delete video;
    return nullptr;
  }
  return video;
}

bool D3D11Video::Init() {
  device_.As(&device1_);  // Optional: only for shared textures.
  device_->GetImmediateContext(&context_);
  if (!context_ || FAILED(device_.As(&video_device_)) ||
      FAILED(context_.As(&video_context_))) {
    RTC_LOG(LS_WARNING) << "D3D11Video: no video processor on this device.";
    return false;
  }
  context_.As(&video_context1_);  // Optional: exact color spaces.
  if (FAILED(device_.As(&multithread_))) return false;
  // Encoders use the device from their own threads.
  multithread_->SetMultithreadProtected(TRUE);

  D3D11_QUERY_DESC query = {D3D11_QUERY_EVENT, 0};
  if (FAILED(device_->CreateQuery(&query, &query_))) return false;

  UINT support = 0;
  if (FAILED(device_->CheckFormatSupport(DXGI_FORMAT_NV12, &support)) ||
      !(support & D3D11_FORMAT_SUPPORT_RENDER_TARGET) ||
      !(support & D3D11_FORMAT_SUPPORT_VIDEO_PROCESSOR_OUTPUT)) {
    RTC_LOG(LS_WARNING) << "D3D11Video: NV12 can't be drawn into here.";
    return false;
  }
  nv12_bind_flags_ = D3D11_BIND_RENDER_TARGET;
  if (support & (D3D11_FORMAT_SUPPORT_SHADER_LOAD |
                 D3D11_FORMAT_SUPPORT_SHADER_SAMPLE)) {
    nv12_bind_flags_ |= D3D11_BIND_SHADER_RESOURCE;
  }
  RTC_LOG(LS_INFO) << "D3D11Video: shared screens on the graphics card ("
                   << vendor_ << ").";
  return true;
}

// static
D3D11Video* D3D11Video::Get() {
  MutexLock lock(CreationMutex());
  if (g_video || g_tried_device) return g_video;
  g_tried_device = true;
  const std::vector<std::string> vendors = HardwareEncoderVendors();
  for (const ComPtr<IDXGIAdapter1>& adapter : Adapters()) {
    const UINT vendor = VendorOf(adapter.Get());
    if (!HasEncoderFor(vendors, vendor)) continue;
    ComPtr<ID3D11Device> device = CreateDevice(adapter.Get());
    if (!device) continue;
    g_video = Create(std::move(device), vendor);
    if (g_video) break;
  }
  if (!g_video) {
    RTC_LOG(LS_INFO) << "D3D11Video: no graphics card with a hardware H.264 "
                        "encoder; shared screens use the processor.";
  }
  return g_video;
}

// static
scoped_refptr<D3D11NV12Buffer> D3D11Video::FromSharedTexture(
    HANDLE handle,
    int crop_x,
    int crop_y,
    int crop_width,
    int crop_height) {
  D3D11Video* video = nullptr;
  ComPtr<ID3D11Texture2D> texture;
  {
    MutexLock lock(CreationMutex());
    if (g_video) {
      if (g_video->device1_) {
        DeviceLock device_lock(g_video->multithread_.Get());
        g_video->device1_->OpenSharedResource1(handle, IID_PPV_ARGS(&texture));
      }
      video = g_video;
    } else if (!g_tried_texture_device) {
      // The device goes on the card the texture is on (on a laptop, often the built-in one), if it can encode.
      g_tried_texture_device = true;
      const std::vector<std::string> vendors = HardwareEncoderVendors();
      for (const ComPtr<IDXGIAdapter1>& adapter : Adapters()) {
        const UINT vendor = VendorOf(adapter.Get());
        if (!HasEncoderFor(vendors, vendor)) continue;
        ComPtr<ID3D11Device> device = CreateDevice(adapter.Get());
        ComPtr<ID3D11Device1> device1;
        if (!device || FAILED(device.As(&device1)) ||
            FAILED(device1->OpenSharedResource1(handle,
                                                IID_PPV_ARGS(&texture)))) {
          texture.Reset();
          continue;
        }
        g_video = Create(std::move(device), vendor);
        if (g_video) {
          g_tried_device = true;
          video = g_video;
          break;
        }
        texture.Reset();
      }
    }
  }
  if (!video || !texture) return nullptr;

  D3D11_TEXTURE2D_DESC desc;
  texture->GetDesc(&desc);
  const int full_width = static_cast<int>(desc.Width);
  const int full_height = static_cast<int>(desc.Height);
  int x = std::min(std::max(crop_x, 0), full_width);
  int y = std::min(std::max(crop_y, 0), full_height);
  int width = crop_width > 0 ? std::min(crop_width, full_width - x)
                             : full_width - x;
  int height = crop_height > 0 ? std::min(crop_height, full_height - y)
                               : full_height - y;
  const int out_width = width & ~1;
  const int out_height = height & ~1;
  if (out_width < 2 || out_height < 2) return nullptr;

  MutexLock lock(&video->mutex_);
  ComPtr<ID3D11Texture2D> output =
      video->TakeTexture(out_width, out_height, DXGI_FORMAT_NV12);
  if (!output) return nullptr;
  RECT source = {x, y, x + out_width, y + out_height};
  if (!video->Blt(texture.Get(), desc.Format, full_width, full_height, source,
                  output.Get(), out_width, out_height)) {
    video->pool_[TextureKey(out_width, out_height, DXGI_FORMAT_NV12)]
        .push_back(output);
    return nullptr;
  }
  // The texture is Windows' and goes back to it after this: let the card finish reading it first.
  video->WaitForCard();
  return video->Wrap(std::move(output), out_width, out_height);
}

scoped_refptr<D3D11NV12Buffer> D3D11Video::FromBgra(const uint8_t* data,
                                                    int stride,
                                                    int width,
                                                    int height) {
  const int out_width = width & ~1;
  const int out_height = height & ~1;
  if (!data || out_width < 2 || out_height < 2) return nullptr;
  MutexLock lock(&mutex_);
  ComPtr<ID3D11Texture2D> input =
      TakeTexture(out_width, out_height, DXGI_FORMAT_B8G8R8A8_UNORM);
  ComPtr<ID3D11Texture2D> output =
      TakeTexture(out_width, out_height, DXGI_FORMAT_NV12);
  if (!input || !output) return nullptr;
  bool ok;
  {
    DeviceLock device_lock(multithread_.Get());
    context_->UpdateSubresource(input.Get(), 0, nullptr, data, stride, 0);
    RECT source = {0, 0, out_width, out_height};
    ok = Blt(input.Get(), DXGI_FORMAT_B8G8R8A8_UNORM, out_width, out_height,
             source, output.Get(), out_width, out_height);
  }
  pool_[TextureKey(out_width, out_height, DXGI_FORMAT_B8G8R8A8_UNORM)]
      .push_back(input);
  if (!ok) {
    pool_[TextureKey(out_width, out_height, DXGI_FORMAT_NV12)].push_back(
        output);
    return nullptr;
  }
  return Wrap(std::move(output), out_width, out_height);
}

scoped_refptr<D3D11NV12Buffer> D3D11Video::FromI420(
    const I420BufferInterface& i420) {
  const int width = i420.width() & ~1;
  const int height = i420.height() & ~1;
  if (width < 2 || height < 2) return nullptr;
  MutexLock lock(&mutex_);
  ComPtr<ID3D11Texture2D> output = TakeTexture(width, height, DXGI_FORMAT_NV12);
  if (!output) return nullptr;
  // Written through a staging texture: the dependable way into NV12 on every driver.
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_NV12;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
  ComPtr<ID3D11Texture2D> staging;
  {
    DeviceLock device_lock(multithread_.Get());
    D3D11_MAPPED_SUBRESOURCE map;
    if (FAILED(device_->CreateTexture2D(&desc, nullptr, &staging)) ||
        FAILED(context_->Map(staging.Get(), 0, D3D11_MAP_WRITE, 0, &map))) {
      pool_[TextureKey(width, height, DXGI_FORMAT_NV12)].push_back(output);
      return nullptr;
    }
    uint8_t* y = static_cast<uint8_t*>(map.pData);
    uint8_t* uv = y + static_cast<size_t>(map.RowPitch) * height;
    libyuv::I420ToNV12(i420.DataY(), i420.StrideY(), i420.DataU(),
                       i420.StrideU(), i420.DataV(), i420.StrideV(), y,
                       map.RowPitch, uv, map.RowPitch, width, height);
    context_->Unmap(staging.Get(), 0);
    context_->CopyResource(output.Get(), staging.Get());
  }
  return Wrap(std::move(output), width, height);
}

scoped_refptr<D3D11NV12Buffer> D3D11Video::Scale(const D3D11NV12Buffer& source,
                                                 int crop_x,
                                                 int crop_y,
                                                 int crop_width,
                                                 int crop_height,
                                                 int width,
                                                 int height) {
  const int out_width = width & ~1;
  const int out_height = height & ~1;
  if (out_width < 2 || out_height < 2 || crop_width < 1 || crop_height < 1 ||
      crop_x < 0 || crop_y < 0 || crop_x + crop_width > source.width() ||
      crop_y + crop_height > source.height()) {
    return nullptr;
  }
  MutexLock lock(&mutex_);
  ComPtr<ID3D11Texture2D> output =
      TakeTexture(out_width, out_height, DXGI_FORMAT_NV12);
  if (!output) return nullptr;
  RECT rect = {crop_x, crop_y, crop_x + crop_width, crop_y + crop_height};
  if (!Blt(source.texture(), DXGI_FORMAT_NV12, source.width(), source.height(),
           rect, output.Get(), out_width, out_height)) {
    pool_[TextureKey(out_width, out_height, DXGI_FORMAT_NV12)].push_back(
        output);
    return nullptr;
  }
  return Wrap(std::move(output), out_width, out_height);
}

scoped_refptr<I420BufferInterface> D3D11Video::ReadI420(
    const D3D11NV12Buffer& source) {
  const int width = source.width();
  const int height = source.height();
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_NV12;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  MutexLock lock(&mutex_);
  DeviceLock device_lock(multithread_.Get());
  ComPtr<ID3D11Texture2D> staging;
  if (FAILED(device_->CreateTexture2D(&desc, nullptr, &staging))) return nullptr;
  context_->CopyResource(staging.Get(), source.texture());
  D3D11_MAPPED_SUBRESOURCE map;
  if (FAILED(context_->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map))) {
    return nullptr;
  }
  scoped_refptr<I420Buffer> i420 = I420Buffer::Create(width, height);
  const uint8_t* y = static_cast<const uint8_t*>(map.pData);
  const uint8_t* uv = y + static_cast<size_t>(map.RowPitch) * height;
  libyuv::NV12ToI420(y, map.RowPitch, uv, map.RowPitch, i420->MutableDataY(),
                     i420->StrideY(), i420->MutableDataU(), i420->StrideU(),
                     i420->MutableDataV(), i420->StrideV(), width, height);
  context_->Unmap(staging.Get(), 0);
  return i420;
}

IMFDXGIDeviceManager* D3D11Video::DeviceManager() {
  MutexLock lock(&mutex_);
  if (!device_manager_) {
    UINT token = 0;
    ComPtr<IMFDXGIDeviceManager> manager;
    if (FAILED(MFCreateDXGIDeviceManager(&token, &manager)) ||
        FAILED(manager->ResetDevice(device_.Get(), token))) {
      RTC_LOG(LS_WARNING) << "D3D11Video: no Media Foundation device manager.";
      return nullptr;
    }
    device_manager_ = manager;
  }
  return device_manager_.Get();
}

void D3D11Video::ReturnTexture(ComPtr<ID3D11Texture2D> texture) {
  if (!texture) return;
  D3D11_TEXTURE2D_DESC desc;
  texture->GetDesc(&desc);
  MutexLock lock(&mutex_);
  std::vector<ComPtr<ID3D11Texture2D>>& spare =
      pool_[TextureKey(desc.Width, desc.Height, desc.Format)];
  if (spare.size() < kPoolSize) spare.push_back(std::move(texture));
}

ComPtr<ID3D11Texture2D> D3D11Video::TakeTexture(int width,
                                                int height,
                                                DXGI_FORMAT format) {
  std::vector<ComPtr<ID3D11Texture2D>>& spare =
      pool_[TextureKey(width, height, format)];
  if (!spare.empty()) {
    ComPtr<ID3D11Texture2D> texture = std::move(spare.back());
    spare.pop_back();
    return texture;
  }
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = width;
  desc.Height = height;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = format;
  desc.SampleDesc.Count = 1;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = format == DXGI_FORMAT_NV12
                       ? nv12_bind_flags_
                       : D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  ComPtr<ID3D11Texture2D> texture;
  DeviceLock device_lock(multithread_.Get());
  if (FAILED(device_->CreateTexture2D(&desc, nullptr, &texture))) {
    RTC_LOG(LS_WARNING) << "D3D11Video: no " << width << "x" << height
                        << " texture.";
    texture.Reset();
  }
  return texture;
}

D3D11Video::Processor* D3D11Video::GetProcessor(int in_width,
                                                int in_height,
                                                DXGI_FORMAT in_format,
                                                int out_width,
                                                int out_height) {
  const ProcessorKey key(in_width, in_height, static_cast<int>(in_format),
                         out_width, out_height);
  auto it = processors_.find(key);
  if (it != processors_.end()) return &it->second;
  if (processors_.size() >= kMaxProcessors) processors_.clear();

  D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc = {};
  desc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  desc.InputFrameRate = {60, 1};
  desc.InputWidth = in_width;
  desc.InputHeight = in_height;
  desc.OutputFrameRate = {60, 1};
  desc.OutputWidth = out_width;
  desc.OutputHeight = out_height;
  desc.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
  Processor processor;
  DeviceLock device_lock(multithread_.Get());
  if (FAILED(video_device_->CreateVideoProcessorEnumerator(
          &desc, &processor.enumerator))) {
    return nullptr;
  }
  UINT in_support = 0, out_support = 0;
  if (FAILED(processor.enumerator->CheckVideoProcessorFormat(in_format,
                                                             &in_support)) ||
      !(in_support & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_INPUT) ||
      FAILED(processor.enumerator->CheckVideoProcessorFormat(
          DXGI_FORMAT_NV12, &out_support)) ||
      !(out_support & D3D11_VIDEO_PROCESSOR_FORMAT_SUPPORT_OUTPUT)) {
    RTC_LOG(LS_WARNING) << "D3D11Video: the video processor can't convert "
                           "format "
                        << static_cast<int>(in_format) << " to NV12.";
    return nullptr;
  }
  if (FAILED(video_device_->CreateVideoProcessor(processor.enumerator.Get(), 0,
                                                 &processor.processor))) {
    return nullptr;
  }
  ID3D11VideoProcessor* vp = processor.processor.Get();
  video_context_->VideoProcessorSetStreamFrameFormat(
      vp, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  video_context_->VideoProcessorSetStreamAutoProcessingMode(vp, 0, FALSE);
  // Colors as the processor path makes them (libyuv: BT.601, limited range), so viewers see the same either way.
  const bool rgb_in = in_format != DXGI_FORMAT_NV12;
  if (video_context1_) {
    video_context1_->VideoProcessorSetStreamColorSpace1(
        vp, 0,
        rgb_in ? DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709
               : DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P601);
    video_context1_->VideoProcessorSetOutputColorSpace1(
        vp, DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P601);
  } else {
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE in = {};
    in.RGB_Range = 0;     // 0-255
    in.YCbCr_Matrix = 0;  // BT.601
    in.Nominal_Range = static_cast<UINT>(D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235);
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE out = {};
    out.YCbCr_Matrix = 0;
    out.Nominal_Range = static_cast<UINT>(D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235);
    video_context_->VideoProcessorSetStreamColorSpace(vp, 0, &in);
    video_context_->VideoProcessorSetOutputColorSpace(vp, &out);
  }
  auto inserted = processors_.emplace(key, std::move(processor));
  return &inserted.first->second;
}

bool D3D11Video::Blt(ID3D11Texture2D* input,
                     DXGI_FORMAT in_format,
                     int in_width,
                     int in_height,
                     const RECT& source,
                     ID3D11Texture2D* output,
                     int out_width,
                     int out_height) {
  Processor* p =
      GetProcessor(in_width, in_height, in_format, out_width, out_height);
  if (!p) return false;
  DeviceLock device_lock(multithread_.Get());
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC in_desc = {};
  in_desc.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  ComPtr<ID3D11VideoProcessorInputView> in_view;
  HRESULT hr = video_device_->CreateVideoProcessorInputView(
      input, p->enumerator.Get(), &in_desc, &in_view);
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "D3D11Video: input view failed: " << hr;
    return false;
  }
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC out_desc = {};
  out_desc.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  ComPtr<ID3D11VideoProcessorOutputView> out_view;
  hr = video_device_->CreateVideoProcessorOutputView(
      output, p->enumerator.Get(), &out_desc, &out_view);
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "D3D11Video: output view failed: " << hr;
    return false;
  }
  ID3D11VideoProcessor* vp = p->processor.Get();
  RECT dest = {0, 0, out_width, out_height};
  video_context_->VideoProcessorSetStreamSourceRect(vp, 0, TRUE, &source);
  video_context_->VideoProcessorSetStreamDestRect(vp, 0, TRUE, &dest);
  video_context_->VideoProcessorSetOutputTargetRect(vp, TRUE, &dest);
  D3D11_VIDEO_PROCESSOR_STREAM stream = {};
  stream.Enable = TRUE;
  stream.pInputSurface = in_view.Get();
  hr = video_context_->VideoProcessorBlt(vp, out_view.Get(), 0, 1, &stream);
  if (FAILED(hr)) {
    RTC_LOG(LS_WARNING) << "D3D11Video: VideoProcessorBlt failed: " << hr;
    return false;
  }
  return true;
}

void D3D11Video::WaitForCard() {
  {
    DeviceLock device_lock(multithread_.Get());
    context_->End(query_.Get());
    context_->Flush();
  }
  const int64_t start = TimeMillis();
  int spins = 0;
  while (TimeMillis() - start < kMaxWaitMs) {
    BOOL done = FALSE;
    HRESULT hr;
    {
      DeviceLock device_lock(multithread_.Get());
      hr = context_->GetData(query_.Get(), &done, sizeof(done),
                             D3D11_ASYNC_GETDATA_DONOTFLUSH);
    }
    if (hr != S_FALSE) return;  // Done, or the device is gone.
    // Usually well under a millisecond: spin a little before sleeping.
    if (++spins < 20) {
      SwitchToThread();
    } else {
      Sleep(1);
    }
  }
}

scoped_refptr<D3D11NV12Buffer> D3D11Video::Wrap(ComPtr<ID3D11Texture2D> texture,
                                                int width,
                                                int height) {
  return make_ref_counted<D3D11NV12Buffer>(this, std::move(texture), width,
                                           height);
}

}  // namespace webrtc
