// For Windows (Wine will do): build it with app/windows/runner/worker.cpp and the headers of Flutter's C++ wrapper
// (windows/flutter/ephemeral/cpp_client_wrapper/include, and ephemeral itself), link ole32 and user32, and run it.
#undef NDEBUG
#include "../app/windows/runner/worker.h"

#include <objbase.h>

#include <atomic>
#include <cassert>
#include <cstdio>
#include <string>
#include <vector>

using flutter::EncodableValue;

namespace {

const DWORD window_thread = GetCurrentThreadId();
std::vector<std::string> given;
const uint8_t* given_bytes = nullptr;
int dropped = 0;

struct Result : flutter::MethodResult<EncodableValue> {
  ~Result() override { dropped += answered ? 0 : 1; }
  void SuccessInternal(const EncodableValue* value) override {
    assert(!answered && GetCurrentThreadId() == window_thread);
    answered = true;
    const auto* bytes = value ? std::get_if<std::vector<uint8_t>>(value) : nullptr;
    if (bytes) given_bytes = bytes->data();
    given.push_back(!value || value->IsNull() ? "nothing" : bytes ? "bytes" : std::get<std::string>(*value));
  }
  void ErrorInternal(const std::string&, const std::string&, const EncodableValue*) override { assert(false); }
  void NotImplementedInternal() override { assert(false); }
  bool answered = false;
};

// The window's thread at work: its messages, for as long as [more] says.
template <typename More>
void Pump(More more) {
  const ULONGLONG until = GetTickCount64() + 20000;
  while (more()) {
    assert(GetTickCount64() < until);
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    Sleep(1);
  }
}

EncodableValue Say(const char* text) {
  assert(GetCurrentThreadId() != window_thread);
  return EncodableValue(text);
}

void Ask(worker::Thread& thread, worker::Find find) {
  thread.Ask(std::make_unique<Result>(), std::move(find));
}

}  // namespace

int main() {
  auto& first = *new worker::Thread(L"first", COINIT_MULTITHREADED);
  auto& second = *new worker::Thread(L"second", COINIT_APARTMENTTHREADED);

  // Slow work doesn't hold up the window's thread, nor the other thread's answers. Each thread does one thing after the
  // other, and always on that same thread.
  std::atomic<bool> go{false};
  std::atomic<DWORD> worked_on{0};
  Ask(first, [&] {
    worked_on = GetCurrentThreadId();
    while (!go) Sleep(1);
    return Say("slow");
  });
  Ask(first, [&] {
    assert(worked_on == GetCurrentThreadId() && worked_on != window_thread);
    return Say("after it");
  });
  Ask(second, [&] {
    assert(GetCurrentThreadId() != window_thread);
    // COM is there, the kind asked for.
    assert(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED) == S_FALSE);
    CoUninitialize();
    return Say("quick");
  });
  Pump([] { return given.empty(); });
  assert(given == std::vector<std::string>{"quick"});
  go = true;
  Pump([] { return given.size() < 3; });
  assert((given == std::vector<std::string>{"quick", "slow", "after it"}));

  // Asked again after it had nothing to do.
  Ask(first, [&] {
    assert(worked_on == GetCurrentThreadId());
    return EncodableValue();
  });
  Pump([] { return given.size() < 4; });
  assert(given.back() == "nothing" && dropped == 0);

  // Pictures come along without being copied.
  std::atomic<const uint8_t*> made{nullptr};
  Ask(second, [&] {
    std::vector<uint8_t> pixels(1 << 20, 7);
    made = pixels.data();
    EncodableValue value;
    value = std::move(pixels);
    return value;
  });
  Pump([] { return given.size() < 5; });
  assert(given.back() == "bytes" && given_bytes == made);

  // More of them than the window's queue takes messages: all are answered.
  for (int i = 0; i < 12000; i++) Ask(i % 2 ? first : second, [] { return Say("one of many"); });
  Sleep(300);
  Pump([] { return given.size() < 12005; });
  assert(dropped == 0);

  // The window closes while something is still being found: its answer is dropped, also when it comes later.
  go = false;
  std::atomic<bool> found{false};
  Ask(second, [&] {
    while (!go) Sleep(1);
    found = true;
    return Say("too late");
  });
  Ask(first, [] { return Say("found, but not given yet"); });
  Sleep(100);
  worker::Stop();
  assert(dropped == 2);
  go = true;
  Pump([&] { return !found; });
  Sleep(100);
  Pump([] { return false; });
  worker::Stop();
  assert(given.size() == 12005);
  std::puts("ok");
}
