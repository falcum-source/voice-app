#pragma once
#include <cstdint>
#include <memory>
#include <vector>
#include "api/scoped_refptr.h"
namespace webrtc {
class I420BufferInterface {
 public:
  I420BufferInterface(int width, int height) : width_(width), height_(height), data_(width * height * 3 / 2) {}
  int width() const { return width_; }
  int height() const { return height_; }
  int StrideY() const { return width_; }
  int StrideU() const { return width_ / 2; }
  int StrideV() const { return width_ / 2; }
  const uint8_t* DataY() const { return data_.data(); }
  const uint8_t* DataU() const { return DataY() + width_ * height_; }
  const uint8_t* DataV() const { return DataU() + width_ * height_ / 4; }

 private:
  int width_, height_;
  std::vector<uint8_t> data_;
};
class I420Buffer : public I420BufferInterface {
 public:
  using I420BufferInterface::I420BufferInterface;
  static scoped_refptr<I420Buffer> Create(int width, int height) {
    return scoped_refptr<I420Buffer>(std::make_shared<I420Buffer>(width, height));
  }
  void ScaleFrom(const I420BufferInterface&) {}
};
}  // namespace webrtc
