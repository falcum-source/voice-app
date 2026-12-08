// Destinova: shared screens on the graphics card. Captured frames are turned into NV12 (what H.264 encoders take)
// and scaled for the smaller copies by the graphics card's video processor, and the hardware encoder reads them there
// (wmf_h264_encoder.cc), so a shared game's frames don't go through the processor and main memory several times.
//
// One D3D11 device for the whole process (D3D11Video::Get), on the graphics card that has a hardware H.264 encoder
// (NVIDIA first) or, for Windows.Graphics.Capture textures, the one the texture is on. Everything here is
// thread-safe. Anything that fails returns null, and callers go back to the processor path.

#ifndef LIB_WEBRTC_WIN_D3D11_VIDEO_H_
#define LIB_WEBRTC_WIN_D3D11_VIDEO_H_

#include <d3d11_4.h>
#include <mfidl.h>
#include <mfapi.h>
#include <wrl/client.h>

#include <map>
#include <string>
#include <tuple>
#include <vector>

#include "api/scoped_refptr.h"
#include "api/video/i420_buffer.h"
#include "api/video/video_frame_buffer.h"
#include "rtc_base/synchronization/mutex.h"

namespace webrtc {

class D3D11Video;

// A frame in NV12 on the graphics card (D3D11Video's device). Its texture goes back to the pool when the last
// reference goes.
class D3D11NV12Buffer : public VideoFrameBuffer {
 public:
  // What storage_representation() returns, to tell these buffers apart (no RTTI).
  static const char kRepresentation[];

  // The buffer if `buffer` is one of these, else null.
  static D3D11NV12Buffer* From(VideoFrameBuffer* buffer);

  D3D11NV12Buffer(D3D11Video* video,
                  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture,
                  int width,
                  int height);
  ~D3D11NV12Buffer() override;

  Type type() const override;
  int width() const override;
  int height() const override;
  scoped_refptr<I420BufferInterface> ToI420() override;
  scoped_refptr<VideoFrameBuffer> CropAndScale(int offset_x,
                                               int offset_y,
                                               int crop_width,
                                               int crop_height,
                                               int scaled_width,
                                               int scaled_height) override;
  std::string storage_representation() const override;

  ID3D11Texture2D* texture() const { return texture_.Get(); }
  D3D11Video* video() const { return video_; }

 private:
  D3D11Video* const video_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture_;
  const int width_;
  const int height_;
};

class D3D11Video {
 public:
  // The process's device, made on first use on the graphics card with a hardware H.264 encoder (NVIDIA's first).
  // Null when there is none, or no usable video processor.
  static D3D11Video* Get();

  // A Windows.Graphics.Capture texture (an NT shared handle) as NV12, cropped to `crop` (x, y, width, height; width
  // 0 for all of it). Makes the device on the graphics card the texture is on when there is none yet. Null when the
  // texture can't be opened on the device or converted.
  static scoped_refptr<D3D11NV12Buffer> FromSharedTexture(HANDLE handle,
                                                          int crop_x,
                                                          int crop_y,
                                                          int crop_width,
                                                          int crop_height);

  // A frame in main memory (BGRA, as screen capturers give it) as NV12: one upload, then converted on the card.
  scoped_refptr<D3D11NV12Buffer> FromBgra(const uint8_t* data,
                                          int stride,
                                          int width,
                                          int height);

  // A frame in main memory (I420) as NV12 on the card, for an encoder that takes textures.
  scoped_refptr<D3D11NV12Buffer> FromI420(const I420BufferInterface& i420);

  // `source`'s rectangle scaled to width x height (even sizes), on the card.
  scoped_refptr<D3D11NV12Buffer> Scale(const D3D11NV12Buffer& source,
                                       int crop_x,
                                       int crop_y,
                                       int crop_width,
                                       int crop_height,
                                       int width,
                                       int height);

  // Reads a frame back into main memory (for encoders and views that need one).
  scoped_refptr<I420BufferInterface> ReadI420(const D3D11NV12Buffer& source);

  // For Media Foundation encoders (MFT_MESSAGE_SET_D3D_MANAGER). Null if it can't be made.
  IMFDXGIDeviceManager* DeviceManager();

  // "VEN_10DE" and the like, as Media Foundation names a hardware encoder's vendor.
  const std::string& vendor() const { return vendor_; }

  // Called by D3D11NV12Buffer when it goes.
  void ReturnTexture(Microsoft::WRL::ComPtr<ID3D11Texture2D> texture);

 private:
  struct Processor {
    Microsoft::WRL::ComPtr<ID3D11VideoProcessorEnumerator> enumerator;
    Microsoft::WRL::ComPtr<ID3D11VideoProcessor> processor;
  };
  using ProcessorKey = std::tuple<int, int, int, int, int>;
  using TextureKey = std::tuple<int, int, int>;

  explicit D3D11Video(Microsoft::WRL::ComPtr<ID3D11Device> device,
                      UINT vendor_id);
  ~D3D11Video();

  static D3D11Video* Create(Microsoft::WRL::ComPtr<ID3D11Device> device,
                            UINT vendor_id);
  bool Init();

  // All below: called with mutex_ held.
  Microsoft::WRL::ComPtr<ID3D11Texture2D> TakeTexture(int width,
                                                      int height,
                                                      DXGI_FORMAT format);
  Processor* GetProcessor(int in_width,
                          int in_height,
                          DXGI_FORMAT in_format,
                          int out_width,
                          int out_height);
  // Converts and scales `input`'s `source` rectangle into all of `output` (NV12).
  bool Blt(ID3D11Texture2D* input,
           DXGI_FORMAT in_format,
           int in_width,
           int in_height,
           const RECT& source,
           ID3D11Texture2D* output,
           int out_width,
           int out_height);
  // Waits (briefly) for the card to finish what was given to it, so a texture borrowed from Windows can go back.
  void WaitForCard();
  scoped_refptr<D3D11NV12Buffer> Wrap(Microsoft::WRL::ComPtr<ID3D11Texture2D> texture,
                                      int width,
                                      int height);

  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11Device1> device1_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VideoDevice> video_device_;
  Microsoft::WRL::ComPtr<ID3D11VideoContext> video_context_;
  Microsoft::WRL::ComPtr<ID3D11VideoContext1> video_context1_;
  Microsoft::WRL::ComPtr<ID3D11Multithread> multithread_;
  Microsoft::WRL::ComPtr<ID3D11Query> query_;
  Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> device_manager_;
  UINT nv12_bind_flags_ = D3D11_BIND_RENDER_TARGET;
  std::string vendor_;

  Mutex mutex_;
  std::map<ProcessorKey, Processor> processors_;
  std::map<TextureKey, std::vector<Microsoft::WRL::ComPtr<ID3D11Texture2D>>>
      pool_;
  std::vector<uint8_t> upload_;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_D3D11_VIDEO_H_
