#ifndef DESTINOVA_VIDEO_TEXTURE_H_
#define DESTINOVA_VIDEO_TEXTURE_H_

#include <flutter/texture_registrar.h>
#include <cstring>
#include <memory>
#include <mutex>
#include <vector>
#include "rtc_video_frame.h"
#include "video_device.h"

namespace destinova_video {
using Frame = libwebrtc::RTCVideoFrame;
using GetViews = BOOL (*)(Frame*, ID3D11ShaderResourceView**, ID3D11ShaderResourceView**);
inline ComPtr<IDXGIAdapter> adapter;
inline GetViews views = nullptr;

inline void SetAdapter(IDXGIAdapter* graphics) {
  adapter.Attach(graphics);  // Registrar hands us a reference.
  auto lib = GetModuleHandleW(L"libwebrtc.dll");
  if (lib) {
    auto entry = GetProcAddress(lib, "destinova_gpu_views_v1");
    static_assert(sizeof(entry) == sizeof(views));
    std::memcpy(&views, &entry, sizeof(entry));
  }
}

inline Device* ActiveDevice() {
  wchar_t enabled[2] = {};
  if (!views || !adapter || GetEnvironmentVariableW(L"DESTINOVA_GPU_VIDEO", enabled, 2) != 1 ||
      enabled[0] != L'1') return nullptr;
  static auto shared = []() -> std::unique_ptr<Device> {
    DXGI_ADAPTER_DESC desc = {};
    if (FAILED(adapter->GetDesc(&desc)) || desc.VendorId == 0x1414) return nullptr;
    auto device = std::make_unique<Device>();
    Surface probe;
    if (!device->Init(adapter.Get()) || !probe.Resize(*device, 64, 64)) return nullptr;
    return device;
  }();
  if (!shared || FAILED(shared->device->GetDeviceRemovedReason())) return nullptr;
  return shared.get();
}

// Lives as long as Flutter's texture. Used only on the raster thread.
class Texture {
 public:
  explicit Texture(Device* owner) : owner_(owner) {}

  const FlutterDesktopGpuSurfaceDescriptor* Draw(Frame* frame, bool& native) {
    const int w = frame->width(), h = frame->height();
    if (w <= 0 || h <= 0 || !surface_.Resize(*owner_, w, h)) return nullptr;
    ID3D11ShaderResourceView* y = nullptr;
    ID3D11ShaderResourceView* uv = nullptr;
    native = views(frame, &y, &uv) != FALSE;
    if (native) {
      owner_->Draw(surface_.target(), w, h, y, uv);
    } else {
      // Flutter fixes the texture type at registration. Rotated frames,
      // software decode and local previews still use the existing converter.
      pixels_.resize(static_cast<size_t>(w) * h * 4);
      if (frame->ConvertToARGB(Frame::Type::kARGB, pixels_.data(), 0, w, h) <= 0) return nullptr;
      owner_->context->UpdateSubresource(surface_.texture(), 0, nullptr, pixels_.data(), w * 4, 0);
      owner_->context->Flush();
    }
    descriptor_.struct_size = sizeof(descriptor_);
    descriptor_.width = descriptor_.visible_width = w;
    descriptor_.height = descriptor_.visible_height = h;
    descriptor_.handle = surface_.handle();
    descriptor_.format = kFlutterDesktopPixelFormatBGRA8888;
    return &descriptor_;
  }

  const FlutterDesktopGpuSurfaceDescriptor* current() const { return &descriptor_; }

 private:
  Device* owner_;
  Surface surface_;
  FlutterDesktopGpuSurfaceDescriptor descriptor_ = {};
  std::vector<uint8_t> pixels_;
};
}  // namespace destinova_video
#endif
