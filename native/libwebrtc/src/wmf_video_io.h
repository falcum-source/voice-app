#ifndef LIB_WEBRTC_WIN_WMF_VIDEO_IO_H_
#define LIB_WEBRTC_WIN_WMF_VIDEO_IO_H_

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <wrl/client.h>
#include <cstddef>
#include <vector>

namespace webrtc {

// Only for caller-provided ProcessOutput storage. Each sample has fresh
// timestamps and attributes. Deliver copies the bytes before the next drain.
// ProcessInput, in contrast, may retain its buffer across many submissions (see WmfInputBuffers).
class WmfOutputBuffer {
 public:
  HRESULT Attach(IMFSample* sample, DWORD bytes) {
    if (!buffer_ || bytes != size_) {
      Reset();
      HRESULT hr = MFCreateAlignedMemoryBuffer(bytes, MF_64_BYTE_ALIGNMENT, &buffer_);
      if (FAILED(hr)) return hr;
      size_ = bytes;
    }
    HRESULT hr = buffer_->SetCurrentLength(0);
    if (FAILED(hr)) return hr;
    return sample->AddBuffer(buffer_.Get());
  }

  void Reset() {
    buffer_.Reset();
    size_ = 0;
  }

 private:
  Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer_;
  DWORD size_ = 0;
};

// The buffers frames go to the encoder in. A new one for every frame meant 3 MB of fresh memory (and Windows clearing it)
// 60 times a second. The encoder may keep one for as long as it likes: only those nobody holds any more are used again.
class WmfInputBuffers {
 public:
  HRESULT Take(DWORD bytes, Microsoft::WRL::ComPtr<IMFMediaBuffer>* out) {
    if (bytes != size_) {
      Reset();
      size_ = bytes;
    }
    for (const auto& buffer : buffers_) {
      buffer->AddRef();
      if (buffer->Release() == 1) {
        *out = buffer;
        return buffer->SetCurrentLength(0);
      }
    }
    Microsoft::WRL::ComPtr<IMFMediaBuffer> fresh;
    const HRESULT hr = MFCreateAlignedMemoryBuffer(bytes, MF_64_BYTE_ALIGNMENT, &fresh);
    if (FAILED(hr)) return hr;
    if (buffers_.size() < kMost) buffers_.push_back(fresh);
    *out = fresh;
    return S_OK;
  }

  void Reset() {
    buffers_.clear();
    size_ = 0;
  }

 private:
  static constexpr size_t kMost = 8;

  std::vector<Microsoft::WRL::ComPtr<IMFMediaBuffer>> buffers_;
  DWORD size_ = 0;
};

}  // namespace webrtc
#endif  // LIB_WEBRTC_WIN_WMF_VIDEO_IO_H_
