#pragma once
#include "mirror_clip.h"
#ifdef _WIN32
#include <shlobj.h>
#endif
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>

namespace mirror {
#ifdef _WIN32
inline std::filesystem::path ClipPath(bool replay) {
  PWSTR videos = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Videos, KF_FLAG_CREATE, nullptr, &videos))) return {};
  auto folder = std::filesystem::path(videos) / L"Destinova";
  CoTaskMemFree(videos);
  std::error_code error;
  std::filesystem::create_directories(folder, error);
  if (error) return {};
  SYSTEMTIME now{};
  GetLocalTime(&now);
  wchar_t name[100]{};
  swprintf_s(name, L"%ls-%04u%02u%02u-%02u%02u%02u-%03u-%lu.mkv", replay ? L"Replay" : L"Recording", now.wYear,
             now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds, GetCurrentProcessId());
  return folder / name;
}
#else
std::filesystem::path ClipPath(bool replay);
#endif

// One writer per file. A replay shares the immutable packets with the live
// ring. Slow disks cannot stall the decoder or grow an unbounded write queue.
class Writer {
  std::mutex mutex_;
  std::condition_variable ready_;
  std::deque<Packet> pending_;
  size_t bytes_ = 0;
  bool closing_ = false;
  std::thread worker_;

  void Run(const Format& format, bool replay) {
    const auto path = ClipPath(replay);
    if (path.empty()) return;
    Movie movie;
    if (!movie.Open(path, format)) return;
    for (;;) {
      std::unique_lock<std::mutex> lock(mutex_);
      ready_.wait(lock, [&] { return closing_ || !pending_.empty(); });
      if (pending_.empty()) break;
      auto packet = std::move(pending_.front());
      pending_.pop_front();
      bytes_ -= packet.data->size();
      lock.unlock();
      if (!movie.Add(packet)) return;
    }
    saved = movie.Close() && !overflow_;
  }
  std::atomic<bool> overflow_{false};

 public:
  std::atomic<bool> done{false}, saved{false};
  Writer(const Format& f, const Replay& ring, bool replay)
      : pending_(ring.packets), bytes_(ring.bytes), closing_(replay) {
    worker_ = std::thread([this, f, replay] {
      Run(f, replay);
      done = true;
    });
  }
  void Add(const Packet& p) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (closing_ || done) return;
    if (bytes_ + p.data->size() > 160 * 1024 * 1024) {
      overflow_ = true;
      closing_ = true;
    } else {
      bytes_ += p.data->size();
      pending_.push_back(p);
    }
    ready_.notify_one();
  }
  void Finish() {
    std::lock_guard<std::mutex> lock(mutex_);
    closing_ = true;
    ready_.notify_one();
  }
  ~Writer() {
    Finish();
    worker_.join();
  }
};

class Recorder {
  std::mutex mutex_;
  Format format_;
  Replay ring_;
  std::unique_ptr<Writer> recording_, replay_;
  bool active_ = false;
  std::string message_;
  int64_t until_ = 0;
  static int64_t Now() {
    const auto now = std::chrono::steady_clock::now().time_since_epoch();
    return std::chrono::duration_cast<std::chrono::milliseconds>(now).count();
  }
  void Report(const std::string& text) {
    message_ = text;
    until_ = Now() + 3000;
  }
  void Poll() {
    for (auto job : {&recording_, &replay_}) {
      if (*job && (*job)->done) {
        Report((*job)->saved ? "Saved to Videos / Destinova" : "Could not save clip");
        if (job == &recording_) active_ = false;
        job->reset();
      }
    }
  }
  void End() {
    if (recording_) recording_->Finish();
    active_ = false;
    ring_ = {};
    format_ = {};
  }

 public:
  void Reset(bool wait = false) {
    std::lock_guard<std::mutex> lock(mutex_);
    End();
    if (wait) {
      recording_.reset();
      replay_.reset();
    }
  }
  void Feed(std::shared_ptr<Bytes> data, const std::string& codec, int width, int height, int rate = 0,
            int channels = 0) {
    if (data->empty()) return;
    const bool video = !codec.empty();
    const bool key = video && KeyFrame(*data, codec);
    std::lock_guard<std::mutex> lock(mutex_);
    if (video) {
      if (!format_.codec.empty() && codec != format_.codec) End();
      format_.codec = codec;
      if (rate && channels && !format_.rate) {
        format_.rate = rate;
        format_.channels = channels;
      }
      if (width > 0 && height > 0) {
        format_.width = width;
        format_.height = height;
      }
    } else {
      if (rate < 8000 || rate > 192000 || channels < 1 || channels > 8) return;
      if (format_.rate && (format_.rate != rate || format_.channels != channels)) End();
      format_.rate = rate;
      format_.channels = channels;
    }
    Packet p{Now(), video, key, std::move(data)};
    ring_.Add(p);
    if (active_) recording_->Add(p);
  }
  // Start at the most recent independent picture, even between keyframes.
  std::string Command(char command) {
    std::lock_guard<std::mutex> lock(mutex_);
    Poll();
    ring_.Trim(Now());
    if (command == 'r' && active_) {
      recording_->Finish();
      active_ = false;
      Report("Saving recording...");
    } else if (command == 'r' || command == 's') {
      if (ring_.packets.empty() || !format_.width) {
        Report("Waiting for video...");
      } else if (command == 's' && !replay_) {
        replay_ = std::make_unique<Writer>(format_, ring_, true);
        Report("Saving replay...");
      } else if (command == 'r' && !recording_) {
        Replay start;
        auto it = ring_.packets.end();
        do {
          --it;
        } while (!it->key);
        for (; it != ring_.packets.end(); ++it) start.Add(*it);
        recording_ = std::make_unique<Writer>(format_, start, false);
        active_ = true;
        until_ = 0;
      } else {
        Report("Still saving...");
      }
    }
    return std::string(active_ ? "1" : "0") + (Now() < until_ ? message_ : "");
  }
};
}  // namespace mirror
