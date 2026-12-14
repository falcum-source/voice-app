// Run the exact precompiled shaders on D3D11 WARP. Two separate input
// planes let the test run on Windows images without NV12 decode support.
#include "video_device.h"
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <vector>

using namespace destinova_video;

int main() {
  Device gpu;
  assert(gpu.Init(nullptr, true));
  Surface output;
  constexpr UINT w = 512, h = 512;
  assert(output.Resize(gpu, 128, 128, false));
  assert(output.Resize(gpu, w, h - 8, false));
  std::vector<BYTE> y(w * h), uv(w * h / 2);
  for (UINT i = 0; i < w * h; ++i) y[i] = static_cast<BYTE>(i * 13 + i / w);
  for (UINT i = 0; i < w * h / 4; ++i) {
    uv[i * 2] = static_cast<BYTE>(i);
    uv[i * 2 + 1] = static_cast<BYTE>(i >> 8);
  }
  auto plane = [&](DXGI_FORMAT format, UINT divisor, BYTE* bytes) {
    D3D11_TEXTURE2D_DESC desc = {};
    desc.Width = w / divisor;
    desc.Height = h / divisor;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = format;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    D3D11_SUBRESOURCE_DATA data = {bytes, w, 0};
    ComPtr<ID3D11Texture2D> texture;
    ComPtr<ID3D11ShaderResourceView> view;
    assert(SUCCEEDED(gpu.device->CreateTexture2D(&desc, &data, &texture)));
    assert(SUCCEEDED(gpu.device->CreateShaderResourceView(texture.Get(), nullptr, &view)));
    return view;
  };
  auto luma = plane(DXGI_FORMAT_R8_UNORM, 1, y.data());
  auto chroma = plane(DXGI_FORMAT_R8G8_UNORM, 2, uv.data());
  gpu.Draw(output.target(), w, h - 8, luma.Get(), chroma.Get());
  D3D11_TEXTURE2D_DESC desc;
  output.texture()->GetDesc(&desc);
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  desc.BindFlags = 0;
  ComPtr<ID3D11Texture2D> staging;
  assert(SUCCEEDED(gpu.device->CreateTexture2D(&desc, nullptr, &staging)));
  gpu.context->CopyResource(staging.Get(), output.texture());
  D3D11_MAPPED_SUBRESOURCE map = {};
  assert(SUCCEEDED(gpu.context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map)));
  auto clip = [](int channel) { return (std::clamp)(channel >> 6, 0, 255); };
  for (UINT row = 0; row < desc.Height; ++row) {
    const auto* pixels = static_cast<BYTE*>(map.pData) + row * map.RowPitch;
    for (UINT x = 0; x < w; ++x) {
      int base = ((y[row * w + x] * 257 * 18997) >> 16) - 1160;
      int offset = (row / 2) * w + (x & ~1u);
      int u = uv[offset] - 128, v = uv[offset + 1] - 128;
      if (pixels[4*x] != clip(base + 128*u) || pixels[4*x+1] != clip(base - 25*u - 52*v) ||
          pixels[4*x+2] != clip(base + 102*v) || pixels[4*x+3] != 255) {
        std::printf("Mismatch at %u,%u\n", x, row);
        return 1;
      }
    }
  }
  gpu.context->Unmap(staging.Get(), 0);
  std::puts("D3D11 shader matched 258048 pixels including chroma, clipping, orientation and padding.");
}
