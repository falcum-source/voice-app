// Destinova: H.264 and H.265 decoding on the graphics card (DXVA through Direct3D 11) with Windows' own H.264 decoder (Media
// Foundation), for watching shared screens and cameras without loading the processor.
//
// Windows' H.264 and H.265 decoders only use the graphics card when it's given a Direct3D device; this gives it one, and gives
// up if it can't use it (no graphics card that decodes H.264, a remote desktop, ...). Each decoded picture is copied
// back from the graphics card (much cheaper than decoding it) for the app to draw. Anything that fails hands over to
// the CPU decoder (FFmpeg) for that video: see wmf_h264_decoder_factory.h.

#ifndef LIB_WEBRTC_WIN_WMF_H264_DECODER_H_
#define LIB_WEBRTC_WIN_WMF_H264_DECODER_H_

#include <d3d11.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mftransform.h>
#include <wrl/client.h>

#include <cstdint>
#include <map>
#include <optional>
#include <string>

#include "api/scoped_refptr.h"
#include "api/video/color_space.h"
#include "api/video/i420_buffer.h"
#include "api/video/video_codec_type.h"
#include "api/video_codecs/video_decoder.h"
#include "common_video/include/video_frame_buffer_pool.h"

namespace webrtc {

class WmfH264Decoder : public VideoDecoder {
 public:
  // `codec`: kVideoCodecH264 or kVideoCodecH265.
  explicit WmfH264Decoder(VideoCodecType codec = kVideoCodecH264);
  ~WmfH264Decoder() override;

  // Whether Windows has a decoder for `codec` that can use the graphics card (checked once per codec; a graphics card
  // that can't decode the video is found out when it starts, and the CPU decoder takes over then).
  static bool IsSupported(VideoCodecType codec);

  bool Configure(const Settings& settings) override;
  int32_t Decode(const EncodedImage& input_image, bool missing_frames,
                 int64_t render_time_ms) override;
  int32_t RegisterDecodeCompleteCallback(
      DecodedImageCallback* callback) override;
  int32_t Release() override;
  DecoderInfo GetDecoderInfo() const override;
  const char* ImplementationName() const override;

 private:
  struct FrameTiming {
    uint32_t rtp_timestamp = 0;
    int64_t ntp_time_ms = 0;
    std::optional<ColorSpace> color_space;
  };

  static bool Check(VideoCodecType codec);
  HRESULT CreateDevice();
  HRESULT CreateDecoder();
  HRESULT SetOutputNv12();
  HRESULT FeedInput(const EncodedImage& image);
  // Gets every decoded picture that's ready; S_OK once the decoder wants more input.
  HRESULT DrainOutput();
  HRESULT Deliver(IMFSample* sample);
  // Copies a picture the decoder left on the graphics card into `staging_` and from there into an I420 frame.
  scoped_refptr<I420Buffer> ReadBack(IMFMediaBuffer* buffer);
  // The same, for a picture the decoder made in memory (if it didn't use the graphics card after all).
  scoped_refptr<I420Buffer> ReadMemory(IMFMediaBuffer* buffer);

  const VideoCodecType codec_;
  DecodedImageCallback* callback_ = nullptr;
  bool initialized_ = false;
  bool mf_started_ = false;
  bool com_initialized_ = false;
  std::string name_;

  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> staging_;
  Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> device_manager_;
  UINT reset_token_ = 0;
  Microsoft::WRL::ComPtr<IMFTransform> decoder_;
  DWORD input_stream_id_ = 0;
  DWORD output_stream_id_ = 0;
  bool output_provides_samples_ = true;
  DWORD output_buffer_size_ = 0;

  // The picture's size (without the decoder's padding) and where it starts, from the output type, and the padded
  // size the decoder works in.
  UINT32 coded_width_ = 0;
  UINT32 coded_height_ = 0;
  LONG stride_ = 0;
  UINT32 width_ = 0;
  UINT32 height_ = 0;
  UINT32 offset_x_ = 0;
  UINT32 offset_y_ = 0;

  // Each sample's time going in is a counter (the decoder keeps it on the picture that comes out); its frame's times.
  LONGLONG next_sample_time_ = 0;
  std::map<LONGLONG, FrameTiming> timings_;
  VideoFrameBufferPool pool_;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_H264_DECODER_H_
