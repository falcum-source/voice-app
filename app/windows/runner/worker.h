#ifndef RUNNER_WORKER_H_
#define RUNNER_WORKER_H_

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>

// What the app asks for that can take long to find (a walk through all of its memory, the sound devices, a video's
// picture), found on threads of their own. The window and the app's Dart code share one thread: anything slow there
// holds up every frame, click and key.
namespace worker {

using Reply = std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

// Finds what was asked for: the app's answer.
using Find = std::function<flutter::EncodableValue()>;

// One thread, for things of one kind: it does them one after the other. It starts when first asked and stays for the
// app's life, so make it once and never free it.
class Thread {
 public:
  // [name] shows in the performance report ("Busiest threads"). [apartment]: the COM its work needs (COINIT_...).
  Thread(const wchar_t* name, DWORD apartment) : name_(name), apartment_(apartment) {}
  Thread(const Thread&) = delete;
  Thread& operator=(const Thread&) = delete;

  // Runs [find] there and gives [reply] what it found, on the window's thread (from where this is called). It must
  // keep copies of what it was asked with, and never wait for the window's thread. If Windows won't give a thread,
  // [find] runs here and now, from then on too: what it keeps for the next time stays on one thread.
  void Ask(Reply reply, Find find);

 private:
  struct Asked {
    uint64_t number;
    Find find;
  };

  bool Start();
  static unsigned __stdcall Run(void* self);

  const std::wstring name_;
  const DWORD apartment_;
  HANDLE wake_ = nullptr;  // set when something was asked
  enum { kNew, kRunning, kNone } thread_ = kNew;
  std::mutex lock_;
  std::deque<Asked> asked_;
};

// The window is closing: answers that aren't there yet are dropped. On the window's thread, while the app's engine is
// still there.
void Stop();

}  // namespace worker

#endif  // RUNNER_WORKER_H_
