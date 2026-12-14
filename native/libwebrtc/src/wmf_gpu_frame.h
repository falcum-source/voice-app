#ifndef LIB_WEBRTC_WIN_WMF_GPU_FRAME_H_
#define LIB_WEBRTC_WIN_WMF_GPU_FRAME_H_

#include <d3d11.h>
#include <wrl/client.h>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

#include "api/make_ref_counted.h"
#include "api/video/i420_buffer.h"
#include "third_party/libyuv/include/libyuv/convert.h"

namespace webrtc {

// Keep a private GPU copy, never a Media Foundation sample. Holding the
// decoder's own surfaces while WebRTC queues frames can stall the decoder.
struct WmfSurface {
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
  Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> y, uv;
  UINT width = 0, height = 0;

  bool Init(ID3D11Device* device, UINT w, UINT h) {
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = width = w;
    desc.Height = height = h;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_NV12;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, &texture))) return false;
    D3D11_SHADER_RESOURCE_VIEW_DESC view = {};
    view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    view.Texture2D.MipLevels = 1;
    view.Format = DXGI_FORMAT_R8_UNORM;
    if (FAILED(device->CreateShaderResourceView(texture.Get(), &view, &y))) return false;
    view.Format = DXGI_FORMAT_R8G8_UNORM;
    return SUCCEEDED(device->CreateShaderResourceView(texture.Get(), &view, &uv));
  }
};

// WebRTC still sees an ordinary I420 picture. Only a CPU consumer (snapshot,
// rotation, software rendering) needs to materialize the planes.
class WmfGpuFrame : public I420BufferInterface {
 public:
  WmfGpuFrame(std::shared_ptr<WmfSurface> surface, int width, int height)
      : surface_(std::move(surface)), width_(width), height_(height) {
    auto& table = Live();
    std::lock_guard<std::mutex> guard(table.lock);
    table.frames.emplace(this, surface_.get());
  }
  ~WmfGpuFrame() override {
    auto& table = Live();
    std::lock_guard<std::mutex> guard(table.lock);
    table.frames.erase(this);
  }

  // Borrowed for the lifetime of the caller's frame reference. Never cast
  // arbitrary I420 buffers from other codecs or cameras to our private type.
  static bool Views(const VideoFrameBuffer* frame, ID3D11ShaderResourceView** y,
                    ID3D11ShaderResourceView** uv) {
    auto& table = Live();
    std::lock_guard<std::mutex> guard(table.lock);
    auto it = table.frames.find(frame);
    if (it == table.frames.end()) return false;
    *y = it->second->y.Get();
    *uv = it->second->uv.Get();
    return true;
  }

  int width() const override { return width_; }
  int height() const override { return height_; }
  int StrideY() const override { return width_; }
  int StrideU() const override { return (width_ + 1) / 2; }
  int StrideV() const override { return StrideU(); }
  const uint8_t* DataY() const override { return Planes()->DataY(); }
  const uint8_t* DataU() const override { return Planes()->DataU(); }
  const uint8_t* DataV() const override { return Planes()->DataV(); }

 private:
  struct Registry {
    std::mutex lock;
    std::unordered_map<const VideoFrameBuffer*, WmfSurface*> frames;
  };
  static Registry& Live() {
    static auto* registry = new Registry();
    return *registry;
  }

  const I420Buffer* Planes() const {
    std::call_once(once_, [this] {
      cpu_ = I420Buffer::Create(width_, height_, StrideY(), StrideU(), StrideV());
      if (!ReadBack()) I420Buffer::SetBlack(cpu_.get());
    });
    return cpu_.get();
  }

  bool ReadBack() const {
    Microsoft::WRL::ComPtr<ID3D11Device> device;
    surface_->texture->GetDevice(&device);
    D3D11_TEXTURE2D_DESC desc;
    surface_->texture->GetDesc(&desc);
    desc.Usage = D3D11_USAGE_STAGING;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    desc.BindFlags = 0;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> staging;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, &staging))) return false;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    device->GetImmediateContext(&context);
    context->CopyResource(staging.Get(), surface_->texture.Get());
    D3D11_MAPPED_SUBRESOURCE mapped = {};
    if (FAILED(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return false;
    const auto* y = static_cast<const uint8_t*>(mapped.pData);
    const int pitch = static_cast<int>(mapped.RowPitch);
    const auto* uv = y + static_cast<size_t>(pitch) * desc.Height;
    int result = libyuv::NV12ToI420(y, pitch, uv, pitch, cpu_->MutableDataY(), StrideY(),
        cpu_->MutableDataU(), StrideU(), cpu_->MutableDataV(), StrideV(), width_, height_);
    context->Unmap(staging.Get(), 0);
    return result == 0;
  }

  const std::shared_ptr<WmfSurface> surface_;
  const int width_, height_;
  mutable std::once_flag once_;
  mutable scoped_refptr<I420Buffer> cpu_;
};

class WmfSurfacePool {
 public:
  scoped_refptr<I420BufferInterface> Copy(ID3D11Device* device, ID3D11DeviceContext* context,
      ID3D11Texture2D* src, UINT index, const D3D11_TEXTURE2D_DESC& desc, UINT width, UINT height) {
    if (width > desc.Width || height > desc.Height || desc.MipLevels != 1 ||
        desc.SampleDesc.Count != 1 || index >= desc.ArraySize || unsupported_) return nullptr;
    if (width_ != desc.Width || height_ != desc.Height) {
      pool_.clear();
      width_ = desc.Width;
      height_ = desc.Height;
    }
    std::shared_ptr<WmfSurface> next;
    for (auto& entry : pool_) {
      if (entry.use_count() == 1) {
        next = entry;
        break;
      }
    }
    if (!next) {
      if (pool_.size() >= 6) return nullptr;
      next = std::make_shared<WmfSurface>();
      if (!next->Init(device, width_, height_)) {
        unsupported_ = true;
        return nullptr;
      }
      pool_.push_back(next);
    }
    context->CopySubresourceRegion(next->texture.Get(), 0, 0, 0, 0, src, index, nullptr);
    return make_ref_counted<WmfGpuFrame>(std::move(next), static_cast<int>(width), static_cast<int>(height));
  }

 private:
  bool unsupported_ = false;
  UINT width_ = 0, height_ = 0;
  std::vector<std::shared_ptr<WmfSurface>> pool_;
};

}  // namespace webrtc
#endif
