#include <windows.h>
#include "../src/wmf_video_io.h"
#include <initializer_list>
#include <cassert>

int main() {
  assert(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)));
  assert(SUCCEEDED(MFStartup(MF_VERSION)));
  {
    webrtc::WmfOutputBuffer storage;
    Microsoft::WRL::ComPtr<IMFMediaBuffer> previous;
    for (DWORD size : {4096UL, 4096UL, 8192UL}) {
      Microsoft::WRL::ComPtr<IMFSample> sample;
      assert(SUCCEEDED(MFCreateSample(&sample)));
      assert(SUCCEEDED(storage.Attach(sample.Get(), size)));
      Microsoft::WRL::ComPtr<IMFMediaBuffer> buffer;
      assert(SUCCEEDED(sample->GetBufferByIndex(0, &buffer)));
      DWORD used = 1;
      assert(SUCCEEDED(buffer->GetCurrentLength(&used)) && used == 0);
      if (previous) assert((previous.Get() == buffer.Get()) == (size == 4096));
      assert(SUCCEEDED(buffer->SetCurrentLength(size)));
      previous = buffer;
    }
  }
  {
    // An encoder may keep a frame's buffer: only one nobody holds is used again.
    webrtc::WmfInputBuffers buffers;
    Microsoft::WRL::ComPtr<IMFMediaBuffer> first, second, third;
    assert(SUCCEEDED(buffers.Take(4096, &first)));
    assert(SUCCEEDED(buffers.Take(4096, &second)));
    assert(first.Get() != second.Get());
    IMFMediaBuffer* let_go = first.Get();
    assert(SUCCEEDED(first->SetCurrentLength(4096)));
    first.Reset();
    assert(SUCCEEDED(buffers.Take(4096, &third)));
    assert(third.Get() == let_go);
    DWORD used = 1, room = 0;
    assert(SUCCEEDED(third->GetCurrentLength(&used)) && used == 0);
    second.Reset();
    assert(SUCCEEDED(buffers.Take(8192, &second)));  // a new size: none of the old ones
    assert(SUCCEEDED(second->GetMaxLength(&room)) && room >= 8192);
  }
  MFShutdown();
  CoUninitialize();
}
