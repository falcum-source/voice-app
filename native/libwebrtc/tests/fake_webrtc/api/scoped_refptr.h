// Just enough of WebRTC for wmf_encoder_feed_test.cpp, which runs before WebRTC itself is there.
#pragma once
#include <memory>
#include <utility>
namespace webrtc {
template <typename T>
class scoped_refptr {
 public:
  scoped_refptr() = default;
  scoped_refptr(std::nullptr_t) {}
  scoped_refptr(std::shared_ptr<T> held) : held_(std::move(held)) {}
  template <typename U>
  scoped_refptr(const scoped_refptr<U>& other) : held_(other.held()) {}
  T* operator->() const { return held_.get(); }
  T& operator*() const { return *held_; }
  T* get() const { return held_.get(); }
  explicit operator bool() const { return held_ != nullptr; }
  bool operator!() const { return held_ == nullptr; }
  const std::shared_ptr<T>& held() const { return held_; }

 private:
  std::shared_ptr<T> held_;
};
}  // namespace webrtc
