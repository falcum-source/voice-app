#ifndef DESTINOVA_VIDEO_DEVICE_H_
#define DESTINOVA_VIDEO_DEVICE_H_

#include <d3d11_4.h>
#include <wrl/client.h>
#include "screen_vs.h"
#include "screen_ps.h"

#pragma comment(lib, "d3d11.lib")

namespace destinova_video {
using Microsoft::WRL::ComPtr;

class Device {
 public:
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;

  bool Init(IDXGIAdapter* adapter, bool test_warp = false) {
    const auto driver = test_warp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_UNKNOWN;
    const UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT |
                       (test_warp ? 0u : static_cast<UINT>(D3D11_CREATE_DEVICE_VIDEO_SUPPORT));
    const D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
    if (FAILED(D3D11CreateDevice(adapter, driver, nullptr, flags, &level, 1,
                                 D3D11_SDK_VERSION, &device, nullptr, &context))) return false;
    if (FAILED(context.As(&guard_))) return false;
    guard_->SetMultithreadProtected(TRUE);
    return SUCCEEDED(device->CreateVertexShader(kScreenVS, sizeof(kScreenVS), nullptr, &vs_)) &&
           SUCCEEDED(device->CreatePixelShader(kScreenPS, sizeof(kScreenPS), nullptr, &ps_));
  }

  void Draw(ID3D11RenderTargetView* target, UINT width, UINT height,
            ID3D11ShaderResourceView* y, ID3D11ShaderResourceView* uv) {
    // One immediate context shared with the Media Foundation decoder. Never
    // hold this lock while calling WebRTC, Flutter, or reading back a frame.
    guard_->Enter();
    D3D11_VIEWPORT viewport = {0, 0, static_cast<float>(width), static_cast<float>(height), 0, 1};
    context->RSSetViewports(1, &viewport);
    context->IASetInputLayout(nullptr);
    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context->VSSetShader(vs_.Get(), nullptr, 0);
    context->PSSetShader(ps_.Get(), nullptr, 0);
    context->OMSetRenderTargets(1, &target, nullptr);
    ID3D11ShaderResourceView* planes[] = {y, uv};
    context->PSSetShaderResources(0, 2, planes);
    context->Draw(3, 0);
    ID3D11ShaderResourceView* empty[] = {nullptr, nullptr};
    context->PSSetShaderResources(0, 2, empty);
    context->OMSetRenderTargets(0, nullptr, nullptr);
    context->Flush();  // Publish to Flutter's other D3D device.
    guard_->Leave();
  }

 private:
  ComPtr<ID3D11Multithread> guard_;
  ComPtr<ID3D11VertexShader> vs_;
  ComPtr<ID3D11PixelShader> ps_;
};

class Surface {
 public:
  bool Resize(Device& owner, UINT width, UINT height, bool shared = true) {
    if (width_ == width && height_ == height && target_) return true;
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = width;
    desc.Height = height;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
    if (shared) desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
    ComPtr<ID3D11Texture2D> texture;
    ComPtr<ID3D11RenderTargetView> target;
    if (FAILED(owner.device->CreateTexture2D(&desc, nullptr, &texture)) ||
        FAILED(owner.device->CreateRenderTargetView(texture.Get(), nullptr, &target))) return false;
    HANDLE handle = nullptr;
    if (shared) {
      ComPtr<IDXGIResource> resource;
      if (FAILED(texture.As(&resource)) || FAILED(resource->GetSharedHandle(&handle)) || !handle) return false;
    }
    // Allocate before releasing the old surface. Flutter caches by handle.
    texture_ = texture;
    target_ = target;
    width_ = width;
    height_ = height;
    handle_ = handle;
    return true;
  }

  ID3D11Texture2D* texture() const { return texture_.Get(); }
  ID3D11RenderTargetView* target() const { return target_.Get(); }
  HANDLE handle() const { return handle_; }

 private:
  ComPtr<ID3D11Texture2D> texture_;
  ComPtr<ID3D11RenderTargetView> target_;
  UINT width_ = 0, height_ = 0;
  HANDLE handle_ = nullptr;
};
}  // namespace destinova_video
#endif
