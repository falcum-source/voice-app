// The encoder feed against Windows' own Media Foundation, with a pretend graphics card encoder that takes as long as it's
// told to. libwebrtc.yml builds and runs it on Windows before the library. fake_webrtc is what it needs of WebRTC.
#include <windows.h>

#include "src/win/wmf_encoder_feed.h"

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <set>
#include <thread>
#include <vector>

using Microsoft::WRL::ComPtr;
using webrtc::I420Buffer;
using webrtc::VideoFrame;
using webrtc::WmfEncoderFeed;

#define CHECK(what)                                  \
  do {                                               \
    if (!(what)) {                                   \
      std::printf("line %d: %s\n", __LINE__, #what); \
      std::fflush(stdout);                           \
      std::_Exit(1);                                 \
    }                                                \
  } while (0)

namespace {

int64_t NowUs() {
  return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

std::atomic<int> encoders_alive{0};

// Takes [depth] frames at a time and finishes one every [work_ms].
class FakeEncoder final : public IMFTransform, public IMFMediaEventGenerator, public ICodecAPI {
 public:
  FakeEncoder(int depth, int work_ms) : work_ms_(work_ms) {
    ++encoders_alive;
    CHECK(SUCCEEDED(MFCreateEventQueue(&events_)));
    for (int i = 0; i < depth; ++i) Event(METransformNeedInput);
    worker_ = std::thread([this] { Work(); });
  }

  void Close() {
    {
      std::lock_guard<std::mutex> hold(lock_);
      closed_ = true;
    }
    wake_.notify_all();
    if (worker_.joinable()) worker_.join();
    events_->Shutdown();
  }

  void SetWork(int work_ms) { work_ms_ = work_ms; }
  void Break() { events_->QueueEventParamVar(MEError, GUID_NULL, E_ABORT, nullptr); }
  int key_frames() const { return key_frames_; }
  std::set<IMFMediaBuffer*> buffers() {
    std::lock_guard<std::mutex> hold(lock_);
    return buffers_;
  }

  STDMETHODIMP QueryInterface(REFIID iid, void** object) override {
    if (iid == __uuidof(IUnknown) || iid == __uuidof(IMFTransform)) {
      *object = static_cast<IMFTransform*>(this);
    } else if (iid == __uuidof(IMFMediaEventGenerator)) {
      *object = static_cast<IMFMediaEventGenerator*>(this);
    } else if (iid == __uuidof(ICodecAPI)) {
      *object = static_cast<ICodecAPI*>(this);
    } else {
      *object = nullptr;
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return ++references_; }
  STDMETHODIMP_(ULONG) Release() override {
    const ULONG left = --references_;
    if (!left) delete this;
    return left;
  }

  // IMFMediaEventGenerator
  STDMETHODIMP GetEvent(DWORD flags, IMFMediaEvent** event) override { return events_->GetEvent(flags, event); }
  STDMETHODIMP BeginGetEvent(IMFAsyncCallback* callback, IUnknown* state) override {
    return events_->BeginGetEvent(callback, state);
  }
  STDMETHODIMP EndGetEvent(IMFAsyncResult* result, IMFMediaEvent** event) override {
    return events_->EndGetEvent(result, event);
  }
  STDMETHODIMP QueueEvent(MediaEventType, REFGUID, HRESULT, const PROPVARIANT*) override { return E_NOTIMPL; }

  // IMFTransform
  STDMETHODIMP ProcessInput(DWORD, IMFSample* sample, DWORD) override {
    std::lock_guard<std::mutex> hold(lock_);
    if (asked_ <= 0) return MF_E_NOTACCEPTING;
    --asked_;
    ComPtr<IMFMediaBuffer> buffer;
    sample->GetBufferByIndex(0, &buffer);
    buffers_.insert(buffer.Get());
    inside_.push_back(sample);
    wake_.notify_all();
    return S_OK;
  }
  STDMETHODIMP ProcessOutput(DWORD, DWORD, MFT_OUTPUT_DATA_BUFFER* out, DWORD*) override {
    std::lock_guard<std::mutex> hold(lock_);
    if (done_.empty()) return MF_E_TRANSFORM_NEED_MORE_INPUT;
    out->pSample = done_.front().Detach();
    done_.pop_front();
    return S_OK;
  }
  STDMETHODIMP GetStreamLimits(DWORD*, DWORD*, DWORD*, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetStreamCount(DWORD*, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetStreamIDs(DWORD, DWORD*, DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStreamInfo(DWORD, MFT_INPUT_STREAM_INFO*) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputStreamInfo(DWORD, MFT_OUTPUT_STREAM_INFO*) override { return E_NOTIMPL; }
  STDMETHODIMP GetAttributes(IMFAttributes**) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStreamAttributes(DWORD, IMFAttributes**) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputStreamAttributes(DWORD, IMFAttributes**) override { return E_NOTIMPL; }
  STDMETHODIMP DeleteInputStream(DWORD) override { return E_NOTIMPL; }
  STDMETHODIMP AddInputStreams(DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputAvailableType(DWORD, DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputAvailableType(DWORD, DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP SetInputType(DWORD, IMFMediaType*, DWORD) override { return E_NOTIMPL; }
  STDMETHODIMP SetOutputType(DWORD, IMFMediaType*, DWORD) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputCurrentType(DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputCurrentType(DWORD, IMFMediaType**) override { return E_NOTIMPL; }
  STDMETHODIMP GetInputStatus(DWORD, DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP GetOutputStatus(DWORD*) override { return E_NOTIMPL; }
  STDMETHODIMP SetOutputBounds(LONGLONG, LONGLONG) override { return E_NOTIMPL; }
  STDMETHODIMP ProcessEvent(DWORD, IMFMediaEvent*) override { return E_NOTIMPL; }
  STDMETHODIMP ProcessMessage(MFT_MESSAGE_TYPE, ULONG_PTR) override { return E_NOTIMPL; }

  // ICodecAPI
  STDMETHODIMP SetValue(const GUID* key, VARIANT*) override {
    if (*key == CODECAPI_AVEncVideoForceKeyFrame) ++key_frames_;
    return S_OK;
  }
  STDMETHODIMP IsSupported(const GUID*) override { return E_NOTIMPL; }
  STDMETHODIMP IsModifiable(const GUID*) override { return E_NOTIMPL; }
  STDMETHODIMP GetParameterRange(const GUID*, VARIANT*, VARIANT*, VARIANT*) override { return E_NOTIMPL; }
  STDMETHODIMP GetParameterValues(const GUID*, VARIANT**, ULONG*) override { return E_NOTIMPL; }
  STDMETHODIMP GetDefaultValue(const GUID*, VARIANT*) override { return E_NOTIMPL; }
  STDMETHODIMP GetValue(const GUID*, VARIANT*) override { return E_NOTIMPL; }
  STDMETHODIMP RegisterForEvent(const GUID*, LONG_PTR) override { return E_NOTIMPL; }
  STDMETHODIMP UnregisterForEvent(const GUID*) override { return E_NOTIMPL; }
  STDMETHODIMP SetAllDefaults() override { return E_NOTIMPL; }
  STDMETHODIMP SetValueWithNotify(const GUID*, VARIANT*, GUID**, ULONG*) override { return E_NOTIMPL; }
  STDMETHODIMP SetAllDefaultsWithNotify(GUID**, ULONG*) override { return E_NOTIMPL; }
  STDMETHODIMP GetAllSettings(IStream*) override { return E_NOTIMPL; }
  STDMETHODIMP SetAllSettings(IStream*) override { return E_NOTIMPL; }
  STDMETHODIMP SetAllSettingsWithNotify(IStream*, GUID**, ULONG*) override { return E_NOTIMPL; }

 private:
  ~FakeEncoder() { --encoders_alive; }

  void Event(MediaEventType type) {
    if (type == METransformNeedInput) {
      std::lock_guard<std::mutex> hold(lock_);
      ++asked_;
    }
    events_->QueueEventParamVar(type, GUID_NULL, S_OK, nullptr);
  }

  void Work() {
    while (true) {
      ComPtr<IMFSample> sample;
      {
        std::unique_lock<std::mutex> hold(lock_);
        wake_.wait(hold, [this] { return closed_ || !inside_.empty(); });
        if (closed_) return;
        sample = inside_.front();
        inside_.pop_front();
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(work_ms_));
      LONGLONG time = 0;
      sample->GetSampleTime(&time);
      sample.Reset();  // the encoder is done with the frame's buffer
      ComPtr<IMFSample> encoded;
      MFCreateSample(&encoded);
      encoded->SetSampleTime(time);
      {
        std::lock_guard<std::mutex> hold(lock_);
        done_.push_back(encoded);
      }
      Event(METransformHaveOutput);
      Event(METransformNeedInput);
    }
  }

  std::atomic<ULONG> references_{1};
  std::atomic<int> work_ms_;
  std::atomic<int> key_frames_{0};
  ComPtr<IMFMediaEventQueue> events_;
  std::mutex lock_;
  std::condition_variable wake_;
  std::deque<ComPtr<IMFSample>> inside_, done_;
  std::set<IMFMediaBuffer*> buffers_;
  int asked_ = 0;
  bool closed_ = false;
  std::thread worker_;
};

// What an encoder class does around the feed.
struct Owner {
  explicit Owner(int depth, int work_ms, int slow_ms = 0) : slow_ms_(slow_ms) {
    encoder.Attach(new FakeEncoder(depth, work_ms));
    CHECK(SUCCEEDED(feed.Start(encoder.Get(), encoder.Get(), 0, [this] { return Collect(); })));
  }
  ~Owner() { Close(); }

  void Close() {
    if (!encoder) return;
    feed.Stop();
    stopped = true;
    encoder->Close();
    encoder.Reset();
  }

  HRESULT Collect() {
    CHECK(!stopped);
    MFT_OUTPUT_DATA_BUFFER out = {};
    DWORD status = 0;
    int64_t made_us = 0;
    {
      std::lock_guard<std::mutex> hold(lock);
      const HRESULT hr = encoder->ProcessOutput(0, 1, &out, &status);
      if (FAILED(hr)) return hr;
      ComPtr<IMFSample> sample;
      sample.Attach(out.pSample);
      LONGLONG time = 0;
      sample->GetSampleTime(&time);
      const webrtc::WmfFrameTiming timing = feed.TimingOf(time);
      CHECK(timing.timestamp_us * 10 == time);  // the frame it was made from
      made_us = timing.timestamp_us;
    }
    if (slow_ms_) std::this_thread::sleep_for(std::chrono::milliseconds(slow_ms_));
    CHECK(!stopped);
    std::lock_guard<std::mutex> hold(lock);
    times.push_back(made_us);
    waits_us.push_back(NowUs() - made_us);
    return S_OK;
  }

  HRESULT Encode(bool key_frame = false) {
    return feed.Encode(VideoFrame(picture, NowUs()), 64, 64, 60, 1000000, key_frame);
  }

  std::mutex lock;
  ComPtr<FakeEncoder> encoder;
  webrtc::scoped_refptr<I420Buffer> picture = I420Buffer::Create(64, 64);
  std::vector<int64_t> times, waits_us;
  std::atomic<bool> stopped{false};
  int slow_ms_;
  WmfEncoderFeed feed{lock};
};

void Sleep16() { std::this_thread::sleep_for(std::chrono::milliseconds(16)); }

// Each frame comes out when it's done, not when the next one goes in.
void StraightAway() {
  Owner owner(2, 3);
  for (int i = 0; i < 60; ++i) {
    CHECK(owner.Encode(i == 0) == S_OK);
    Sleep16();
  }
  std::this_thread::sleep_for(std::chrono::milliseconds(50));
  std::lock_guard<std::mutex> hold(owner.lock);
  CHECK(owner.times.size() == 60);
  CHECK(std::is_sorted(owner.times.begin(), owner.times.end()));
  std::sort(owner.waits_us.begin(), owner.waits_us.end());
  std::printf("frame out after %.1f ms (median), it takes 3 ms to make\n", owner.waits_us[30] / 1000.0);
  CHECK(owner.waits_us[30] < 12000);
  CHECK(owner.encoder->key_frames() == 1);
  CHECK(owner.encoder->buffers().size() <= 4);  // the same few again and again
  CHECK(owner.feed.Note().empty());
}

// A hiccup of 40 ms in an encoder that takes one frame at a time: all frames still come out.
void Hiccup() {
  Owner owner(1, 3);
  for (int i = 0; i < 40; ++i) {
    owner.encoder->SetWork(i == 20 ? 40 : 3);
    CHECK(owner.Encode() == S_OK);
    Sleep16();
  }
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  std::lock_guard<std::mutex> hold(owner.lock);
  std::printf("after a hiccup: %d of 40 frames%s\n", static_cast<int>(owner.times.size()), owner.feed.Note().c_str());
  CHECK(owner.times.size() == 40);
  CHECK(std::is_sorted(owner.times.begin(), owner.times.end()));
}

// Too slow for good: frames are left out, and what goes out isn't ever more behind.
void TooSlow() {
  Owner owner(1, 40);
  for (int i = 0; i < 60; ++i) {
    CHECK(owner.Encode() == S_OK);
    Sleep16();
  }
  std::this_thread::sleep_for(std::chrono::milliseconds(200));
  std::lock_guard<std::mutex> hold(owner.lock);
  const int64_t longest = *std::max_element(owner.waits_us.begin(), owner.waits_us.end());
  std::printf("too slow: %d of 60 frames, at most %.0f ms behind%s\n", static_cast<int>(owner.times.size()),
              longest / 1000.0, owner.feed.Note().c_str());
  CHECK(owner.times.size() >= 15);
  CHECK(longest < 250000);
}

// What goes wrong on Windows' thread reaches the next frame, and it can be started again.
void Broken() {
  Owner owner(2, 3);
  CHECK(owner.Encode() == S_OK);
  std::this_thread::sleep_for(std::chrono::milliseconds(50));
  owner.encoder->Break();
  std::this_thread::sleep_for(std::chrono::milliseconds(50));
  CHECK(owner.Encode() == E_ABORT);
  owner.feed.Stop();
  owner.encoder->Close();
  owner.encoder.Attach(new FakeEncoder(2, 3));
  CHECK(SUCCEEDED(owner.feed.Start(owner.encoder.Get(), owner.encoder.Get(), 0, [&owner] { return owner.Collect(); })));
  CHECK(owner.Encode() == S_OK);
  std::this_thread::sleep_for(std::chrono::milliseconds(50));
  std::lock_guard<std::mutex> hold(owner.lock);
  CHECK(owner.times.size() == 2);
}

// Stopping waits for the frame on its way out, and nothing comes after it (Collect checks).
void StopAnytime() {
  for (int i = 0; i < 40; ++i) {
    Owner owner(2, 1, i % 4 * 3);
    for (int frame = 0; frame < 3; ++frame) owner.Encode();
    std::this_thread::sleep_for(std::chrono::milliseconds(i % 7));
    owner.Close();
  }
}

// One that works while it's called: nothing asks for frames, each comes out in the same call.
void NotOnAGraphicsCard() {
  std::mutex lock;
  WmfEncoderFeed feed(lock);
  ComPtr<FakeEncoder> encoder;
  encoder.Attach(new FakeEncoder(4, 0));
  int collected = 0;
  CHECK(SUCCEEDED(feed.Start(encoder.Get(), nullptr, 0, [&] {
    std::this_thread::sleep_for(std::chrono::milliseconds(20));
    MFT_OUTPUT_DATA_BUFFER out = {};
    DWORD status = 0;
    const HRESULT hr = encoder->ProcessOutput(0, 1, &out, &status);
    if (FAILED(hr)) return hr;
    out.pSample->Release();
    ++collected;
    return hr;
  })));
  for (int i = 0; i < 5; ++i) {
    CHECK(feed.Encode(VideoFrame(I420Buffer::Create(64, 64), NowUs()), 64, 64, 60, 0, false) == S_OK);
  }
  CHECK(collected == 5);
  feed.Stop();
  encoder->Close();
}

}  // namespace

int main() {
  CHECK(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)));
  CHECK(SUCCEEDED(MFStartup(MF_VERSION)));
  timeBeginPeriod(1);
  StraightAway();
  Hiccup();
  TooSlow();
  Broken();
  StopAnytime();
  NotOnAGraphicsCard();
  std::this_thread::sleep_for(std::chrono::milliseconds(100));
  CHECK(encoders_alive == 0);  // nothing keeps an encoder: it would keep its place on the graphics card
  MFShutdown();
  CoUninitialize();
  std::printf("wmf_encoder_feed: ok\n");
}
