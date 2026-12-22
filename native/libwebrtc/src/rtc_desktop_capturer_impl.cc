/*
 * Copyright 2022 LiveKit
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// Destinova: the library's capturer for shared windows and screens (webrtc-sdk/libwebrtc 030d6cb), with our changes in it.
// apply.py puts it over the library's own; compare the two when the library's version changes.
//
// - A window is captured with Windows.Graphics.Capture where Windows has it (10 1903 and newer), not with
//   PrintWindow/BitBlt, which make a game draw its picture again for each captured frame. Windows 11 drops the capture
//   border where it allows that; Windows 10 shows its yellow border around the shared window.
// - No "what changed" pass over each captured frame: it compares the whole picture on the processor 60 times a second.
// - The cursor as the shared game shows it (game_cursor_composer.h), and only when the cursor is to be shown.
// - Each frame in a buffer of its own, from a pool: written into the same one, the encoder could still be reading the
//   frame before, which tore pictures.
// - Sharpening and enlarging to 1440p, when the app asks for them (screen_sharpen.h, screen_fit.h).
// - A picture goes out when it's drawn, with the time it was drawn at, instead of the screen being looked at on a clock of
//   our own (screen_pace.h says why). When nothing changed, the picture made last time goes out again as it is.

#include "rtc_desktop_capturer_impl.h"
#include <windows.h>
#include "src/win/game_cursor_composer.h"
#include "src/win/screen_fit.h"
#include "src/win/screen_loop.h"
#include "src/win/screen_sharpen.h"

#include <algorithm>
#include <memory>

#include "api/sequence_checker.h"
#include "rtc_base/checks.h"
#include "rtc_base/logging.h"
#include <mutex>
#include "common_video/include/video_frame_buffer_pool.h"
#include "rtc_base/time_utils.h"
#include "third_party/libyuv/include/libyuv.h"
#ifdef WEBRTC_WIN
#include "modules/desktop_capture/win/dxgi_duplicator_controller.h"
#include "modules/desktop_capture/win/window_capture_utils.h"
#if defined(RTC_ENABLE_WIN_WGC)
#include <windows.foundation.metadata.h>
#include <windows.graphics.capture.h>
#include <windows.security.authorization.appcapabilityaccess.h>
#include <wrl/client.h>
#include <wrl/event.h>

#include <cwchar>

#include "modules/desktop_capture/win/wgc_capturer_win.h"
#include "rtc_base/win/get_activation_factory.h"
#include "rtc_base/win/hstring.h"
#endif
#endif

namespace libwebrtc {

// What the app asks for now.
struct ScreenFilter {
  static ScreenFilter Now() {
    ScreenFilter filter;
    wchar_t value[2] = {};
    if (GetEnvironmentVariableW(L"DESTINOVA_SCREEN_SHARPEN", value, 2) == 1) filter.sharpen = value[0];
    if (GetEnvironmentVariableW(L"DESTINOVA_SCREEN_UPSCALE", value, 2) == 1) filter.upscale = value[0] == L'1';
    return filter;
  }
  bool operator==(const ScreenFilter&) const = default;

  wchar_t sharpen = L'0';
  bool upscale = false;
};

static void ApplyScreenFilter(const ScreenFilter& filter, webrtc::scoped_refptr<webrtc::I420Buffer>& frame) {
  if (filter.sharpen == L'2')
    SharpenScreen<true>(frame->MutableDataY(), frame->StrideY(), frame->width(), frame->height());
  else if (filter.sharpen == L'1')
    SharpenScreen(frame->MutableDataY(), frame->StrideY(), frame->width(), frame->height());
  if (!filter.upscale) return;
  const auto fit = FitScreen1440(frame->width(), frame->height());
  if (fit.width == frame->width() && fit.height == frame->height()) return;
  // Separate pool so alternating source and destination sizes do not evict each other.
  static std::mutex* lock = new std::mutex();
  static auto* pool = new webrtc::VideoFrameBufferPool(false, 6);
  webrtc::scoped_refptr<webrtc::I420Buffer> dst;
  {
    std::lock_guard<std::mutex> hold(*lock);
    dst = pool->CreateI420Buffer(fit.width, fit.height);
  }
  if (!dst) dst = webrtc::I420Buffer::Create(fit.width, fit.height);
  const int x = ((fit.width - fit.content_width) / 2) & ~1;
  const int y = ((fit.height - fit.content_height) / 2) & ~1;
  if (fit.width != fit.content_width || fit.height != fit.content_height)
    webrtc::I420Buffer::SetBlack(dst.get());
  if (libyuv::I420Scale(frame->DataY(), frame->StrideY(), frame->DataU(), frame->StrideU(),
                        frame->DataV(), frame->StrideV(), frame->width(), frame->height(),
                        dst->MutableDataY() + y * dst->StrideY() + x, dst->StrideY(),
                        dst->MutableDataU() + y / 2 * dst->StrideU() + x / 2, dst->StrideU(),
                        dst->MutableDataV() + y / 2 * dst->StrideV() + x / 2, dst->StrideV(),
                        fit.content_width, fit.content_height, libyuv::kFilterBilinear) == 0)
    frame = std::move(dst);
}

// The mouse pointer as viewers see it: the same picture with another pointer isn't the same frame.
struct ScreenPointer {
  static ScreenPointer Now(HWND window) {
    ScreenPointer pointer;
    CURSORINFO info = {};
    info.cbSize = sizeof(info);
    if (!GetCursorInfo(&info) || !(info.flags & CURSOR_SHOWING) || GameCursorComposer::Hidden(window)) return pointer;
    pointer.shape = info.hCursor;
    pointer.x = info.ptScreenPos.x;
    pointer.y = info.ptScreenPos.y;
    return pointer;
  }
  bool operator==(const ScreenPointer&) const = default;

  HCURSOR shape = nullptr;
  LONG x = 0;
  LONG y = 0;
};

struct RTCDesktopCapturerImpl::Loop : ScreenLoop {
  explicit Loop(int64_t interval_us) : ScreenLoop(interval_us, [] { return webrtc::TimeMicros(); }) {}

  ScreenPointer pointer;  // now
  // What the last frame that went out was made with.
  ScreenPointer sent_pointer;
  ScreenFilter filter;
  webrtc::DesktopSize size;
  webrtc::DesktopVector top_left;
};

enum { kCaptureDelay = 33, kCaptureMessageId = 1000 };

namespace {

RTCDesktopCapturerOptions OptionsWithCursor(bool show_cursor) {
  RTCDesktopCapturerOptions options;
  options.show_cursor = show_cursor;
  options.allow_wgc_window_capturer = true;
  options.wgc_border_required = false;
  return options;
}

#if defined(WEBRTC_WIN) && defined(RTC_ENABLE_WIN_WGC)
// Whether Windows lets this app capture without the WGC capture border: the
// system has GraphicsCaptureSession.IsBorderRequired (Windows 11) and
// GraphicsCaptureAccess grants borderless capture. Runs on a COM initialized
// thread.
bool CanCaptureWithoutBorder() {
  using Microsoft::WRL::ComPtr;
  namespace WGC = ABI::Windows::Graphics::Capture;
  namespace Access = ABI::Windows::Security::Authorization::AppCapabilityAccess;
  namespace WF = ABI::Windows::Foundation;

  if (!webrtc::ResolveCoreWinRTDelayload() ||
      !webrtc::ResolveCoreWinRTStringDelayload()) {
    return false;
  }

  ComPtr<WF::Metadata::IApiInformationStatics> api_info;
  HRESULT hr = webrtc::GetActivationFactory<
      WF::Metadata::IApiInformationStatics,
      RuntimeClass_Windows_Foundation_Metadata_ApiInformation>(&api_info);
  if (FAILED(hr)) {
    return false;
  }
  static const wchar_t kSessionType[] =
      L"Windows.Graphics.Capture.GraphicsCaptureSession";
  static const wchar_t kBorderProperty[] = L"IsBorderRequired";
  HSTRING session_type = nullptr;
  HSTRING border_property = nullptr;
  boolean has_border_property = false;
  if (SUCCEEDED(webrtc::CreateHstring(kSessionType, wcslen(kSessionType),
                                      &session_type)) &&
      SUCCEEDED(webrtc::CreateHstring(kBorderProperty, wcslen(kBorderProperty),
                                      &border_property))) {
    if (FAILED(api_info->IsPropertyPresent(session_type, border_property,
                                           &has_border_property))) {
      has_border_property = false;
    }
  }
  if (session_type) {
    webrtc::DeleteHstring(session_type);
  }
  if (border_property) {
    webrtc::DeleteHstring(border_property);
  }
  if (!has_border_property) {
    return false;
  }

  ComPtr<WGC::IGraphicsCaptureAccessStatics> access;
  hr = webrtc::GetActivationFactory<
      WGC::IGraphicsCaptureAccessStatics,
      RuntimeClass_Windows_Graphics_Capture_GraphicsCaptureAccess>(&access);
  if (FAILED(hr)) {
    return false;
  }
  ComPtr<WF::IAsyncOperation<Access::AppCapabilityAccessStatus>> request;
  if (FAILED(access->RequestAccessAsync(
          WGC::GraphicsCaptureAccessKind_Borderless, &request))) {
    return false;
  }
  // Desktop apps get an answer without a prompt. The event is shared with
  // the completion handler, which may run after a timeout here.
  auto done = std::make_shared<Microsoft::WRL::Wrappers::Event>(
      CreateEventEx(nullptr, nullptr, 0, EVENT_ALL_ACCESS));
  if (!done->IsValid()) {
    return false;
  }
  auto handler = Microsoft::WRL::Callback<
      WF::IAsyncOperationCompletedHandler<Access::AppCapabilityAccessStatus>>(
      [done](WF::IAsyncOperation<Access::AppCapabilityAccessStatus>*,
             WF::AsyncStatus) {
        SetEvent(done->Get());
        return S_OK;
      });
  if (!handler || FAILED(request->put_Completed(handler.Get())) ||
      WaitForSingleObject(done->Get(), 5000) != WAIT_OBJECT_0) {
    return false;
  }
  Access::AppCapabilityAccessStatus status;
  if (FAILED(request->GetResults(&status))) {
    return false;
  }
  return status == Access::AppCapabilityAccessStatus_Allowed;
}
#endif

}  // namespace

RTCDesktopCapturerImpl::RTCDesktopCapturerImpl(
    DesktopType type, webrtc::DesktopCapturer::SourceId source_id,
    webrtc::Thread* signaling_thread, scoped_refptr<MediaSource> source,
    bool showCursor)
    : RTCDesktopCapturerImpl(type, source_id, signaling_thread, source,
                             OptionsWithCursor(showCursor)) {}

RTCDesktopCapturerImpl::RTCDesktopCapturerImpl(
    DesktopType type, webrtc::DesktopCapturer::SourceId source_id,
    webrtc::Thread* signaling_thread, scoped_refptr<MediaSource> source,
    const RTCDesktopCapturerOptions& options)
    : thread_(webrtc::Thread::Create()),
      source_id_(source_id),
      signaling_thread_(signaling_thread),
      source_(source),
      focus_window_(options.focus_window) {
  show_cursor_ = options.show_cursor;
  RTC_DCHECK(thread_);
  type_ = type;
  thread_->Start();
  options_ = webrtc::DesktopCaptureOptions::CreateDefault();
  options_.set_detect_updated_region(false);
#ifdef WEBRTC_WIN
  options_.set_allow_directx_capturer(true);
#if defined(RTC_ENABLE_WIN_WGC)
  if (type == kWindow && options.allow_wgc_window_capturer) {
    options_.set_allow_wgc_window_capturer(true);
    options_.set_wgc_require_border(options.wgc_border_required);
  }
#endif
#endif
#ifdef WEBRTC_LINUX
  if (type == kScreen) {
    options_.set_allow_pipewire(true);
  }
#endif
  const bool showCursor = options.show_cursor;
  const bool wants_borderless = !options.wgc_border_required;
  thread_->BlockingCall([this, type, showCursor, wants_borderless] {
#if defined(WEBRTC_WIN) && defined(RTC_ENABLE_WIN_WGC)
    if (options_.allow_wgc_window_capturer()) {
      // WGC creates WinRT objects and a DispatcherQueue on the thread it
      // captures on, which must already be COM initialized.
      com_initializer_ = std::make_unique<webrtc::ScopedCOMInitializer>(
          webrtc::ScopedCOMInitializer::kMTA);
      use_wgc_ = com_initializer_->Succeeded() &&
                 webrtc::IsWgcSupported(webrtc::CaptureType::kWindow);
      if (!use_wgc_) {
        options_.set_allow_wgc_window_capturer(false);
      }
      // Ask WGC to drop its border only when Windows allows it, so the
      // border state is known rather than a request that may silently fail.
      border_hidden_ =
          use_wgc_ && wants_borderless && CanCaptureWithoutBorder();
      options_.set_wgc_require_border(!border_hidden_);
      RTC_LOG(LS_INFO) << "RTCDesktopCapturerImpl: window capture with "
                       << (use_wgc_ ? "Windows.Graphics.Capture"
                                    : "the default capturer")
                       << (border_hidden_ ? ", without the capture border"
                                          : "");
    }
#else
    (void)wants_borderless;
#endif
    if (type == kScreen) {
      if (showCursor) {
        options_.set_prefer_cursor_embedded(false);
        capturer_ = std::make_unique<GameCursorComposer>(
            webrtc::DesktopCapturer::CreateScreenCapturer(options_), options_, nullptr);
      } else {
        capturer_ = webrtc::DesktopAndCursorComposer::CreateWithoutMouseCursorMonitor(
                webrtc::DesktopCapturer::CreateScreenCapturer(options_));
      }
    } else {
      options_.set_prefer_cursor_embedded(false);
      auto window = webrtc::DesktopCapturer::CreateWindowCapturer(options_);
      if (showCursor) {
        capturer_ = std::make_unique<GameCursorComposer>(
            std::move(window), options_, reinterpret_cast<HWND>(source_id_));
      } else {
        capturer_ = webrtc::DesktopAndCursorComposer::CreateWithoutMouseCursorMonitor(std::move(window));
      }
    }
  });
}

RTCDesktopCapturerImpl::~RTCDesktopCapturerImpl() {
#ifdef WEBRTC_WIN
  if (com_initializer_) {
    // Release the capturer's WinRT objects, then COM, on the thread that
    // created them.
    thread_->BlockingCall([this] {
      capture_state_ = CS_STOPPED;
      capturer_.reset();
      com_initializer_.reset();
    });
  }
#endif
  thread_->Stop();
  capturer_.reset();
}

RTCDesktopCapturerImpl::CaptureState RTCDesktopCapturerImpl::Start(
    uint32_t fps, uint32_t x, uint32_t y, uint32_t w, uint32_t h) {
  x_ = x;
  y_ = y;
  w_ = w;
  h_ = h;
  if (!w_ || !h) {
    x_ = 0;
    y_ = 0;
  }
  return Start(fps);
}

RTCDesktopCapturerImpl::CaptureState RTCDesktopCapturerImpl::Start(
    uint32_t fps) {
  if (capture_state_ == CS_RUNNING) {
    return capture_state_;
  }

  if (fps == 0) {
    capture_state_ = CS_FAILED;
    return capture_state_;
  }

  if (fps >= 60) {
    capture_delay_ = uint32_t(1000.0 / 60.0);
  } else {
    capture_delay_ = uint32_t(1000.0 / fps);
  }

  if (source_id_ != -1) {
    // WGC creates its capture item when the source is selected: do it on
    // the thread it captures on.
    const bool selected = use_wgc_ ? thread_->BlockingCall([this] {
      return capturer_->SelectSource(source_id_);
    })
                                   : capturer_->SelectSource(source_id_);
    if (!selected) {
      capture_state_ = CS_FAILED;
      return capture_state_;
    }
    if (type_ == kWindow && focus_window_) {
      if (!capturer_->FocusOnSelectedSource()) {
        capture_state_ = CS_FAILED;
        return capture_state_;
      }
    }
  }

  thread_->BlockingCall([this] {
    const int64_t fps = capture_delay_ <= 16
                            ? 60
                            : std::max<int64_t>(1, static_cast<int64_t>(1000.0 / capture_delay_ + 0.5));
    loop_ = std::make_unique<Loop>(1000000 / fps);
    SetOwnFrameRate(static_cast<int>(fps));
    // A game that keeps every processor core busy would put off the few milliseconds each picture needs.
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    capturer_->Start(this);
  });
  capture_state_ = CS_RUNNING;
  thread_->PostTask([this] { CaptureFrame(); });
  if (observer_) {
    signaling_thread_->BlockingCall([&, this]() { observer_->OnStart(this); });
  }
  return capture_state_;
}

void RTCDesktopCapturerImpl::Stop() {
  if (observer_) {
    if (!signaling_thread_->IsCurrent()) {
      signaling_thread_->BlockingCall([&, this]() { observer_->OnStop(this); });
    } else {
      observer_->OnStop(this);
    }
  }
  capture_state_ = CS_STOPPED;
}

bool RTCDesktopCapturerImpl::IsRunning() {
  return capture_state_ == CS_RUNNING;
}

#ifdef WEBRTC_WIN
int filterException(int code, PEXCEPTION_POINTERS ex) {
  return EXCEPTION_EXECUTE_HANDLER;
}
#endif

// Destinova: a buffer of its own for each captured frame, from a pool shared by the capturers.
static webrtc::scoped_refptr<webrtc::I420Buffer> NewI420Buffer(int width,
                                                                int height) {
  static std::mutex* lock = new std::mutex();
  static webrtc::VideoFrameBufferPool* pool =
      new webrtc::VideoFrameBufferPool(false, 16);
  webrtc::scoped_refptr<webrtc::I420Buffer> buffer;
  {
    std::lock_guard<std::mutex> hold(*lock);
    buffer = pool->CreateI420Buffer(width, height);
  }
  return buffer ? buffer : webrtc::I420Buffer::Create(width, height);
}

void RTCDesktopCapturerImpl::OnCaptureResult(
    webrtc::DesktopCapturer::Result result,
    std::unique_ptr<webrtc::DesktopFrame> frame) {
  if (result != result_) {
    if (result == webrtc::DesktopCapturer::Result::ERROR_PERMANENT) {
      if (observer_) {
        signaling_thread_->BlockingCall(
            [&, this]() { observer_->OnError(this); });
      }
      capture_state_ = CS_FAILED;
      return;
    }

    if (result == webrtc::DesktopCapturer::Result::ERROR_TEMPORARY) {
      result_ = result;
      if (observer_) {
        signaling_thread_->BlockingCall(
            [&, this]() { observer_->OnPaused(this); });
      }
      return;
    }

    if (result == webrtc::DesktopCapturer::Result::SUCCESS) {
      result_ = result;
      if (observer_) {
        signaling_thread_->BlockingCall(
            [&, this]() { observer_->OnStart(this); });
      }
    }
  }

  if (result == webrtc::DesktopCapturer::Result::ERROR_TEMPORARY) {
    return;
  }

  // Destinova: when nothing new was drawn, the picture from before goes out again, without the work of making it, unless it
  // would look different now.
  if (!loop_->Wanted()) return;
  const ScreenFilter filter = ScreenFilter::Now();
  if (!CurrentScreenNews().is_new && i420_buffer_ && loop_->pointer == loop_->sent_pointer && filter == loop_->filter &&
      frame->size().equals(loop_->size) && frame->top_left().equals(loop_->top_left)) {
    Send();
    return;
  }
  loop_->filter = filter;
  loop_->size = frame->size();
  loop_->top_left = frame->top_left();

  if (use_wgc_) {
    OnWgcFrame(*frame);
    return;
  }

  int width = frame->size().width();
  int height = frame->size().height();
#ifdef WEBRTC_WIN
  webrtc::DesktopRect rect_ = webrtc::DesktopRect::MakeWH(width, height);

  if (type_ != kScreen) {
    webrtc::GetWindowRect(reinterpret_cast<HWND>(source_id_), &rect_);
  }

  __try
#endif
  {
    width = w_ > 0 ? w_ : width;
    height = h_ > 0 ? h_ : height;
    i420_buffer_ = NewI420Buffer(width, height);

    libyuv::ConvertToI420(frame->data(), 0, i420_buffer_->MutableDataY(),
                          i420_buffer_->StrideY(), i420_buffer_->MutableDataU(),
                          i420_buffer_->StrideU(), i420_buffer_->MutableDataV(),
                          i420_buffer_->StrideV(), x_, y_,
#ifdef WEBRTC_WIN
                          rect_.width(), rect_.height(),
#else
                          width, height,
#endif
                          width, height, libyuv::kRotate0, libyuv::FOURCC_ARGB);

    ApplyScreenFilter(loop_->filter, i420_buffer_);
    Send();
  }
#ifdef WEBRTC_WIN
  __except (filterException(GetExceptionCode(), GetExceptionInformation())) {
  }
#endif
}

void RTCDesktopCapturerImpl::OnWgcFrame(const webrtc::DesktopFrame& frame) {
  // A WGC frame has the window's current size, which can differ from its
  // window rectangle, and its rows may be padded (stride > width * 4), so it
  // is converted as it is.
  const int frame_width = frame.size().width();
  const int frame_height = frame.size().height();
  const int x = std::min<int>(x_, frame_width);
  const int y = std::min<int>(y_, frame_height);
  const int width =
      w_ > 0 ? std::min<int>(w_, frame_width - x) : frame_width - x;
  const int height =
      h_ > 0 ? std::min<int>(h_, frame_height - y) : frame_height - y;
  if (width <= 0 || height <= 0) {
    return;
  }
  i420_buffer_ = NewI420Buffer(width, height);
  const uint8_t* src = frame.data() + y * frame.stride() +
                       x * webrtc::DesktopFrame::kBytesPerPixel;
  libyuv::ARGBToI420(src, frame.stride(), i420_buffer_->MutableDataY(),
                     i420_buffer_->StrideY(), i420_buffer_->MutableDataU(),
                     i420_buffer_->StrideU(), i420_buffer_->MutableDataV(),
                     i420_buffer_->StrideV(), width, height);
  ApplyScreenFilter(loop_->filter, i420_buffer_);
  Send();
}

void RTCDesktopCapturerImpl::Send() {
  loop_->sent_pointer = loop_->pointer;
  const int64_t time_us = loop_->Sent();
  OnFrame(webrtc::VideoFrame::Builder()
              .set_video_frame_buffer(i420_buffer_)
              .set_timestamp_us(time_us)
              .set_rotation(webrtc::kVideoRotation_0)
              .build(),
          loop_->began_us());
}

// Waits until the next frame is due and there's a new picture (or it's time to send the last one again), and sends it.
void RTCDesktopCapturerImpl::CaptureFrame() {
  RTC_DCHECK_RUN_ON(thread_.get());
  if (capture_state_ != CS_RUNNING) {
    loop_.reset();
    return;
  }
  const HWND window = type_ == kWindow ? reinterpret_cast<HWND>(source_id_) : nullptr;
  loop_->Next(
      [this, window] {
        if (show_cursor_) loop_->pointer = ScreenPointer::Now(window);
        return !(loop_->pointer == loop_->sent_pointer);
      },
      [](int monitor, int timeout_ms) {
        return webrtc::DxgiDuplicatorController::Instance()->WaitForFrame(monitor, timeout_ms);
      },
      [this] { capturer_->CaptureFrame(); });
  thread_->PostTask([this] { CaptureFrame(); });
}

}  // namespace libwebrtc
