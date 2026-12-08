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
 *
 * Destinova: changed from webrtc-sdk/libwebrtc to send shared screens and
 * windows through the graphics card (src/win/d3d11_video.h), captured with
 * Windows.Graphics.Capture where it can be. See rtc_desktop_capturer_impl.cc.
 */

#ifndef LIBWEBRTC_RTC_DESKTOP_CAPTURER_IMPL_HXX
#define LIBWEBRTC_RTC_DESKTOP_CAPTURER_IMPL_HXX

#include "api/video/i420_buffer.h"
#include "api/video/video_frame.h"
#include "include/rtc_desktop_capturer.h"
#include "include/rtc_desktop_device.h"
#include "include/rtc_types.h"
#include "modules/desktop_capture/desktop_and_cursor_composer.h"
#include "modules/desktop_capture/desktop_capture_options.h"
#include "modules/desktop_capture/desktop_capturer.h"
#include "modules/desktop_capture/desktop_frame.h"
#include "rtc_base/thread.h"
#ifdef WEBRTC_WIN
#include "rtc_base/win/scoped_com_initializer.h"
#endif
#include "src/internal/vcm_capturer.h"
#include "src/internal/video_capturer.h"

namespace libwebrtc {

class RTCDesktopCapturerImpl : public RTCDesktopCapturer,
                               public webrtc::DesktopCapturer::Callback,
                               public webrtc::internal::VideoCapturer {
 public:
  RTCDesktopCapturerImpl(DesktopType type,
                         webrtc::DesktopCapturer::SourceId source_id,
                         webrtc::Thread* signaling_thread,
                         scoped_refptr<MediaSource> source, bool showCursor = true);
  RTCDesktopCapturerImpl(DesktopType type,
                         webrtc::DesktopCapturer::SourceId source_id,
                         webrtc::Thread* signaling_thread,
                         scoped_refptr<MediaSource> source,
                         const RTCDesktopCapturerOptions& options);
  ~RTCDesktopCapturerImpl();

  void RegisterDesktopCapturerObserver(
      DesktopCapturerObserver* observer) override {
    observer_ = observer;
  }

  void DeRegisterDesktopCapturerObserver() override { observer_ = nullptr; }
  CaptureState Start(uint32_t fps) override;

  CaptureState Start(uint32_t fps, uint32_t x, uint32_t y, uint32_t w,
                     uint32_t h) override;

  void Stop() override;

  bool IsRunning() override;

  scoped_refptr<MediaSource> source() override { return source_; }

  bool IsCaptureBorderHidden() override { return border_hidden_; }

 protected:
  virtual void OnCaptureResult(
      webrtc::DesktopCapturer::Result result,
      std::unique_ptr<webrtc::DesktopFrame> frame) override;

 private:
  void CaptureFrame();
  // Converts a frame from the Windows.Graphics.Capture capturer.
  void OnWgcFrame(const webrtc::DesktopFrame& frame);
  // Makes capturer_ for wgc_mode_. On thread_.
  void CreateCapturer();
  // Makes capturer_ again (after a capture way failed) and starts it. On
  // thread_, between frames.
  void RebuildCapturer();
  // Sends `frame` through the graphics card. False when it can't (the caller
  // converts it on the processor).
  bool DeliverOnCard(const webrtc::DesktopFrame& frame);
  void Deliver(webrtc::scoped_refptr<webrtc::VideoFrameBuffer> buffer);
  webrtc::DesktopCaptureOptions options_;
  std::unique_ptr<webrtc::DesktopCapturer> capturer_;
  std::unique_ptr<webrtc::Thread> thread_;
  webrtc::scoped_refptr<webrtc::I420Buffer> i420_buffer_;
  CaptureState capture_state_ = CS_STOPPED;
  DesktopType type_;
  webrtc::DesktopCapturer::SourceId source_id_;
  DesktopCapturerObserver* observer_ = nullptr;
  uint32_t capture_delay_ = 1000;  // 1s
  webrtc::DesktopCapturer::Result result_ =
      webrtc::DesktopCapturer::Result::SUCCESS;
  webrtc::Thread* signaling_thread_ = nullptr;
  scoped_refptr<MediaSource> source_;
  uint32_t x_ = 0;
  uint32_t y_ = 0;
  uint32_t w_ = 0;
  uint32_t h_ = 0;
  bool focus_window_ = true;
  // Whether capturer_ captures with Windows.Graphics.Capture. Set on thread_
  // in the constructor.
  bool use_wgc_ = false;
  // Whether the WGC capture border is off. Set on thread_ in the constructor.
  bool border_hidden_ = false;
  // How capturer_ captures: Windows.Graphics.Capture handing over textures
  // (Windows 11 24H2 and newer) or frames in memory, or the older capturers
  // (desktop duplication for screens, GDI for windows). Each falls back to
  // the next when it fails.
  enum class WgcMode { kOff, kMemory, kTexture };
  WgcMode wgc_mode_ = WgcMode::kOff;
  bool show_cursor_ = true;
  // capturer_ is to be made again before the next frame (see wgc_mode_).
  bool rebuild_ = false;
  // Texture frames in a row that couldn't be used.
  int texture_failures_ = 0;
  // The last frame sent through the graphics card, sent again while the
  // picture doesn't change.
  webrtc::scoped_refptr<webrtc::VideoFrameBuffer> last_card_frame_;
#ifdef WEBRTC_WIN
  // WGC needs COM on the thread it runs on. Created and destroyed on thread_.
  std::unique_ptr<webrtc::ScopedCOMInitializer> com_initializer_;
#endif
};

}  // namespace libwebrtc

#endif  // LIBWEBRTC_RTC_DESKTOP_CAPTURER_IMPL_HXX
