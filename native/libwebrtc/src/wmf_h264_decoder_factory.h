// Destinova: adds H.264 and H.265 decoding on the graphics card (see wmf_h264_decoder.h) in front of another decoder
// factory.

#ifndef LIB_WEBRTC_WIN_WMF_H264_DECODER_FACTORY_H_
#define LIB_WEBRTC_WIN_WMF_H264_DECODER_FACTORY_H_

#include <memory>

#include "api/video_codecs/video_decoder_factory.h"

namespace webrtc {

// H.264 and H.265 are decoded on the graphics card where this computer can, with `builtin`'s decoder (on the
// processor) taking over a video if the graphics card can't start it or fails while decoding. Everything else goes
// to `builtin`.
// The formats offered are `builtin`'s.
std::unique_ptr<VideoDecoderFactory> CreateWmfH264DecoderFactory(
    std::unique_ptr<VideoDecoderFactory> builtin);

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_H264_DECODER_FACTORY_H_
