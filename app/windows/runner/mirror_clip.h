// Both Windows mirrors already receive compressed video. Store those access
// units directly, without capturing the desktop or encoding a second time.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <deque>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace mirror {
using Bytes = std::vector<uint8_t>;
struct Packet {
  int64_t ms;
  bool video, key;
  std::shared_ptr<const Bytes> data;
};
struct Format {
  std::string codec;
  int width = 0, height = 0, rate = 0, channels = 0;
};

inline bool KeyFrame(const Bytes& data, const std::string& codec) {
  if (codec == "MJPG") return true;
  for (size_t i = 3; i < data.size(); ++i) {
    if (data[i - 1] != 1 || data[i - 2] || data[i - 3]) continue;
    if (codec == "hev1") {
      const int type = (data[i] >> 1) & 63;
      if (type <= 31) return type >= 16 && type <= 21;
    } else {
      const int type = data[i] & 31;
      if (type == 1 || type == 5) return type == 5;
    }
  }
  return false;
}

class Replay {
 public:
  std::deque<Packet> packets;
  size_t bytes = 0;
  void Add(const Packet& p) {
    if (packets.empty() && !p.key) return;
    packets.push_back(p);
    bytes += p.data->size();
    Trim(p.ms);
  }
  void Trim(int64_t now) {
    while (!packets.empty() &&
           (now - packets.front().ms > 30000 || bytes > 128 * 1024 * 1024 || !packets.front().key)) {
      bytes -= packets.front().data->size();
      packets.pop_front();
    }
  }
};

// Streaming Matroska. VFW stores Annex B (including parameter sets) and
// Motion JPEG unchanged. Each cluster has a known size, even on disconnect.
inline Bytes Number(uint64_t value, int width = 1) {
  while (width < 8 && value >> (width * 8)) ++width;
  Bytes result(width);
  while (width) {
    result[--width] = static_cast<uint8_t>(value);
    value >>= 8;
  }
  return result;
}
inline void Append(Bytes& out, const Bytes& data) { out.insert(out.end(), data.begin(), data.end()); }
inline void Header(Bytes& out, unsigned id, size_t size) {
  Append(out, Number(id));
  uint64_t marker = 128;
  while (size >= marker - 1) marker <<= 7;
  Append(out, Number(marker | size));
}
inline void Element(Bytes& out, unsigned id, const Bytes& data) {
  Header(out, id, data.size());
  Append(out, data);
}
inline void TextElement(Bytes& out, unsigned id, const std::string& text) {
  Element(out, id, Bytes(text.begin(), text.end()));
}

class Movie {
  std::ofstream file_;
  int64_t start_ = -1;
  int64_t audioEnd_ = 0, lastVideo_ = -1, duration_ = 0;
  std::streamoff durationOffset_ = 0;
  int rate_ = 0, channels_ = 0;
  void Write(const Bytes& bytes) {
    file_.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
  }

 public:
  bool Open(const std::filesystem::path& path, const Format& f) {
    file_.open(path, std::ios::binary);
    if (!file_) return false;
    rate_ = f.rate;
    channels_ = f.channels;
    Bytes ebml, info, video, track, tracks, out;
    TextElement(ebml, 0x4282, "matroska");
    Element(ebml, 0x4287, {4});
    Element(ebml, 0x4285, {2});
    Element(out, 0x1a45dfa3, ebml);
    Append(out, {0x18, 0x53, 0x80, 0x67, 0xff});  // Segment of unknown length
    Element(info, 0x2ad7b1, Number(1000000));
    TextElement(info, 0x4d80, "Destinova");
    TextElement(info, 0x5741, "Destinova");
    Element(info, 0x4489, Bytes(8));
    Element(out, 0x1549a966, info);
    durationOffset_ = static_cast<std::streamoff>(out.size()) - 8;
    Element(track, 0xd7, {1});
    Element(track, 0x73c5, {1});
    Element(track, 0x83, {1});
    TextElement(track, 0x86, "V_MS/VFW/FOURCC");
    Bytes bitmap(40);
    bitmap[0] = 40;
    std::memcpy(bitmap.data() + 4, &f.width, 4);
    std::memcpy(bitmap.data() + 8, &f.height, 4);
    bitmap[12] = 1;
    bitmap[14] = 24;
    std::memcpy(bitmap.data() + 16, f.codec.data(), 4);
    Element(track, 0x63a2, bitmap);
    Element(video, 0xb0, Number(f.width));
    Element(video, 0xba, Number(f.height));
    Element(track, 0xe0, video);
    Element(tracks, 0xae, track);
    if (rate_ && channels_) {
      track.clear();
      Bytes audio;
      Element(track, 0xd7, {2});
      Element(track, 0x73c5, {2});
      Element(track, 0x83, {2});
      TextElement(track, 0x86, "A_PCM/INT/LIT");
      const float rate = static_cast<float>(rate_);
      uint32_t bits;
      std::memcpy(&bits, &rate, 4);
      Element(audio, 0xb5, Number(bits, 4));
      Element(audio, 0x9f, Number(channels_));
      Element(audio, 0x6264, {16});
      Element(track, 0xe1, audio);
      Element(tracks, 0xae, track);
    }
    Element(out, 0x1654ae6b, tracks);
    Write(out);
    return file_.good();
  }
  bool Add(const Packet& p) {
    if (start_ < 0) start_ = p.ms;
    const auto cluster = p.ms - start_;
    auto time = cluster;
    if (p.video) {
      time = std::max(time, lastVideo_ + 1);
      lastVideo_ = time;
      duration_ = std::max(duration_, time + 1);
    } else {
      if (!rate_ || !channels_) return true;
      // Smooth small transport bursts, retaining real pauses in phone audio.
      if (std::abs(time * rate_ - audioEnd_) < 100LL * rate_)
        time = audioEnd_ / rate_;
      else
        audioEnd_ = time * rate_;
      audioEnd_ += static_cast<int64_t>(p.data->size() / (2 * channels_)) * 1000;
      duration_ = std::max(duration_, audioEnd_ / rate_);
    }
    Bytes block, out;
    Element(block, 0xe7, Number(cluster));
    Header(block, 0xa3, p.data->size() + 4);
    block.push_back(p.video ? 0x81 : 0x82);
    Append(block, Number(static_cast<uint16_t>(time - cluster), 2));
    block.push_back(p.key || !p.video ? 0x80 : 0);
    Header(out, 0x1f43b675, block.size() + p.data->size());
    Append(out, block);
    Write(out);
    Write(*p.data);
    return file_.good();
  }
  bool Close() {
    const double duration = static_cast<double>(duration_);
    uint64_t bits;
    std::memcpy(&bits, &duration, 8);
    file_.seekp(durationOffset_);
    Write(Number(bits, 8));
    file_.close();
    return !file_.fail();
  }
};
}  // namespace mirror
