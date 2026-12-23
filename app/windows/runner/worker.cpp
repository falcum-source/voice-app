#include "worker.h"

#include <objbase.h>
#include <process.h>

#include <atomic>
#include <map>
#include <utility>
#include <vector>

namespace worker {
namespace {

constexpr UINT kFoundMessage = WM_APP + 0x54;

struct Found {
  uint64_t number;
  flutter::EncodableValue value;
};

// Never freed: a thread may still be at work while the app closes.
struct State {
  // Only on the window's thread: Flutter's answers don't leave it. By the number each was asked under.
  std::map<uint64_t, Reply> waiting;
  uint64_t last_number = 0;
  // Gets the threads' "found" on the window's thread, which also makes and closes it.
  std::atomic<HWND> window{nullptr};
  std::mutex lock;
  std::vector<Found> found;  // with [lock]
};

State& Shared() {
  static State* state = new State();
  return *state;
}

LRESULT CALLBACK FoundProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message != kFoundMessage) return DefWindowProcW(window, message, wparam, lparam);
  State& state = Shared();
  std::vector<Found> found;
  {
    std::lock_guard<std::mutex> hold(state.lock);
    found.swap(state.found);
  }
  for (const Found& one : found) {
    const auto asked = state.waiting.find(one.number);
    if (asked == state.waiting.end()) continue;
    const Reply reply = std::move(asked->second);
    state.waiting.erase(asked);
    reply->Success(one.value);
  }
  return 0;
}

bool OpenWindow(State& state) {
  if (state.window.load()) return true;
  WNDCLASSW type = {};
  type.lpfnWndProc = FoundProc;
  type.hInstance = GetModuleHandleW(nullptr);
  type.lpszClassName = L"DestinovaFound";
  RegisterClassW(&type);
  state.window = CreateWindowExW(0, type.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, type.hInstance,
                                 nullptr);
  return state.window.load() != nullptr;
}

void Tell(uint64_t number, flutter::EncodableValue value) {
  State& state = Shared();
  {
    std::lock_guard<std::mutex> hold(state.lock);
    state.found.push_back({number, std::move(value)});
  }
  while (const HWND window = state.window.load()) {
    // Windows only refuses while the window's thread has thousands of messages waiting. The app does wait for its
    // answer, so then it's tried again.
    if (PostMessageW(window, kFoundMessage, 0, 0) || GetLastError() != ERROR_NOT_ENOUGH_QUOTA) return;
    Sleep(50);
  }
}

}  // namespace

void Thread::Ask(Reply reply, Find find) {
  State& state = Shared();
  if (thread_ == kNew) thread_ = OpenWindow(state) && Start() ? kRunning : kNone;
  if (thread_ == kNone) {
    reply->Success(find());
    return;
  }
  const uint64_t number = ++state.last_number;
  state.waiting[number] = std::move(reply);
  {
    std::lock_guard<std::mutex> hold(lock_);
    asked_.push_back({number, std::move(find)});
  }
  SetEvent(wake_);
}

bool Thread::Start() {
  wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!wake_) return false;
  // Not std::thread, which ends the app when Windows won't give one.
  const uintptr_t thread = _beginthreadex(nullptr, 0, Run, this, 0, nullptr);
  if (!thread) return false;
  CloseHandle(reinterpret_cast<HANDLE>(thread));
  return true;
}

unsigned __stdcall Thread::Run(void* self) {
  Thread& me = *static_cast<Thread*>(self);
  using SetName = HRESULT(WINAPI*)(HANDLE, PCWSTR);
  const auto set_name = reinterpret_cast<SetName>(
      reinterpret_cast<void*>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "SetThreadDescription")));
  if (set_name) set_name(GetCurrentThread(), me.name_.c_str());
  CoInitializeEx(nullptr, me.apartment_);
  for (;;) {
    std::deque<Asked> asked;
    {
      std::lock_guard<std::mutex> hold(me.lock_);
      asked.swap(me.asked_);
    }
    for (Asked& one : asked) Tell(one.number, one.find());
    if (!asked.empty()) continue;
    // Messages are answered while it waits: Windows' own parts may make windows on a thread in a single-threaded
    // apartment, and other programs would wait for those.
    if (MsgWaitForMultipleObjectsEx(1, &me.wake_, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE) == WAIT_OBJECT_0 + 1) {
      MSG message;
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
      }
    }
  }
}

void Stop() {
  State& state = Shared();
  const HWND window = state.window.exchange(nullptr);
  if (window) DestroyWindow(window);
  state.waiting.clear();
}

}  // namespace worker
