#include "quiet.h"

#include <windows.h>
#include <netlistmgr.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <mutex>
#include <thread>

namespace quiet {
namespace {

// What Windows says about the connection's cost, like Settings' "Metered connection" switch.
bool ReadMetered() {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  DWORD cost = NLM_CONNECTION_COST_UNKNOWN;
  {
    Microsoft::WRL::ComPtr<INetworkCostManager> networks;
    if (SUCCEEDED(CoCreateInstance(__uuidof(NetworkListManager), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&networks))) &&
        FAILED(networks->GetCost(&cost, nullptr))) {
      cost = NLM_CONNECTION_COST_UNKNOWN;
    }
  }
  if (SUCCEEDED(com)) CoUninitialize();
  return cost != NLM_CONNECTION_COST_UNKNOWN && !(cost & NLM_CONNECTION_COST_UNRESTRICTED);
}

// The last answer, if it's from the last half minute. A Windows service gives it, so it's asked on a thread of its own:
// each call asks again for the next one.
int Metered() {
  static std::mutex mutex;
  static bool asking = false;
  static int last = -1;
  static ULONGLONG answered = 0;
  std::lock_guard<std::mutex> lock(mutex);
  if (!asking) {
    asking = true;
    std::thread([] {
      const bool metered = ReadMetered();
      std::lock_guard<std::mutex> answering(mutex);
      last = metered ? 1 : 0;
      answered = GetTickCount64();
      asking = false;
    }).detach();
  }
  return GetTickCount64() - answered < 30000 ? last : -1;
}

}  // namespace

Moment Read() {
  Moment moment;
  LASTINPUTINFO input = {sizeof(input), 0};
  // Both are the 32-bit count that starts again after 49 days: the difference stays right.
  if (GetLastInputInfo(&input)) moment.idle_seconds = static_cast<int>((GetTickCount() - input.dwTime) / 1000);
  QUERY_USER_NOTIFICATION_STATE state = QUNS_BUSY;
  moment.full_screen = FAILED(SHQueryUserNotificationState(&state)) || state == QUNS_BUSY ||
                       state == QUNS_RUNNING_D3D_FULL_SCREEN || state == QUNS_PRESENTATION_MODE;
  // Last, and only when it matters.
  if (moment.idle_seconds >= 60 && !moment.full_screen) moment.metered = Metered();
  return moment;
}

}  // namespace quiet
