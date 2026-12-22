// Destinova: a graphics card encoder's events, acted on the moment they come.
//
// Windows' hardware encoders are asynchronous: they send an event when a frame is ready and when they can take another.
// The encoders here used to look for those only when the next frame came in. So every encoded frame lay waiting for one
// frame time (17 ms at 60 fps) before it went out, longer when capturing hiccuped, and WebRTC took that waiting for a
// computer that can't keep up and cut the frame rate. Now Windows calls back for each event, on a thread of its own.

#ifndef LIB_WEBRTC_WIN_WMF_EVENT_PUMP_H_
#define LIB_WEBRTC_WIN_WMF_EVENT_PUMP_H_

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <wrl/client.h>

#include <atomic>
#include <functional>
#include <mutex>
#include <utility>

namespace webrtc {

class WmfEventPump {
 public:
  // Called for each event, one at a time and in order, never on the thread that calls Start or Stop. When the encoder's
  // events stop coming, once more with MEError and why. A failure ends the pump.
  using Handler = std::function<HRESULT(MediaEventType type, HRESULT status)>;

  WmfEventPump() = default;
  ~WmfEventPump() { Stop(); }
  WmfEventPump(const WmfEventPump&) = delete;
  WmfEventPump& operator=(const WmfEventPump&) = delete;

  HRESULT Start(IMFMediaEventGenerator* events, Handler handler) {
    Stop();
    listener_.Attach(new Listener(events, std::move(handler)));
    const HRESULT hr = events->BeginGetEvent(listener_.Get(), nullptr);
    if (FAILED(hr)) Stop();
    return hr;
  }

  // After this the handler isn't called any more: one that is running is waited for. Don't hold a lock it needs.
  void Stop() {
    if (!listener_) return;
    listener_->Close();
    listener_.Reset();
  }

 private:
  // Windows keeps a reference while it waits for an event, so this can outlive the pump. It then does nothing.
  class Listener final : public IMFAsyncCallback {
   public:
    Listener(IMFMediaEventGenerator* events, Handler handler)
        : events_(events), handler_(std::move(handler)) {}

    void Close() {
      closed_ = true;
      if (thread_ == GetCurrentThreadId()) return;  // called from the handler: Invoke lets go when it returns
      std::lock_guard<std::mutex> idle(running_);
      LetGo();
    }

    STDMETHODIMP QueryInterface(REFIID iid, void** object) override {
      if (!object) return E_POINTER;
      if (iid == __uuidof(IUnknown) || iid == __uuidof(IMFAsyncCallback)) {
        *object = static_cast<IMFAsyncCallback*>(this);
        AddRef();
        return S_OK;
      }
      *object = nullptr;
      return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return ++references_; }
    STDMETHODIMP_(ULONG) Release() override {
      const ULONG left = --references_;
      if (left == 0) delete this;
      return left;
    }

    STDMETHODIMP GetParameters(DWORD* flags, DWORD* queue) override {
      // Never the standard queue: the encoder may use that one itself while the handler waits for the encoder.
      *flags = 0;
      *queue = MFASYNC_CALLBACK_QUEUE_MULTITHREADED;
      return S_OK;
    }

    STDMETHODIMP Invoke(IMFAsyncResult* result) override {
      std::lock_guard<std::mutex> busy(running_);
      if (closed_) return S_OK;
      thread_ = GetCurrentThreadId();
      // Handing on a finished frame is short work that everyone watching waits for: ahead of a busy game's threads.
      const int priority = GetThreadPriority(GetCurrentThread());
      SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
      Handle(result);
      SetThreadPriority(GetCurrentThread(),
                        priority == THREAD_PRIORITY_ERROR_RETURN ? THREAD_PRIORITY_NORMAL : priority);
      thread_ = 0;
      if (closed_) LetGo();
      return S_OK;
    }

   private:
    ~Listener() = default;

    void Handle(IMFAsyncResult* result) {
      Microsoft::WRL::ComPtr<IMFMediaEvent> event;
      HRESULT hr = events_->EndGetEvent(result, &event);
      MediaEventType type = MEUnknown;
      HRESULT status = S_OK;
      if (SUCCEEDED(hr)) hr = event->GetType(&type);
      if (SUCCEEDED(hr) && type == MEError) event->GetStatus(&status);
      if (SUCCEEDED(hr)) {
        if (FAILED(handler_(type, status)) || closed_) return;
        hr = events_->BeginGetEvent(this, nullptr);
      }
      if (FAILED(hr) && !closed_) handler_(MEError, hr);
    }

    // The encoder's events hold on to this and this to the encoder: one of the two has to let go.
    void LetGo() {
      events_.Reset();
      handler_ = nullptr;
    }

    std::atomic<ULONG> references_{1};
    std::atomic<bool> closed_{false};
    std::atomic<DWORD> thread_{0};
    std::mutex running_;
    Microsoft::WRL::ComPtr<IMFMediaEventGenerator> events_;
    Handler handler_;
  };

  Microsoft::WRL::ComPtr<Listener> listener_;
};

}  // namespace webrtc

#endif  // LIB_WEBRTC_WIN_WMF_EVENT_PUMP_H_
