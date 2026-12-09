// How much the app uses (processor, graphics card, memory), for the performance report: see desktop.h, ReadUsage.
#include <windows.h>

#include <dxgi.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <psapi.h>

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cwchar>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "desktop.h"
#include "utils.h"

namespace desktop {
namespace {

uint64_t Ticks(const FILETIME& time) {
  return (static_cast<uint64_t>(time.dwHighDateTime) << 32) | time.dwLowDateTime;
}

// A graphics card as Windows' GPU counters name it (by its LUID) and by its name.
struct Adapter {
  uint32_t high;
  uint32_t low;
  std::wstring name;
};

std::vector<Adapter> Adapters() {
  std::vector<Adapter> out;
  IDXGIFactory1* factory = nullptr;
  if (FAILED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(&factory))) || !factory) {
    return out;
  }
  IDXGIAdapter1* adapter = nullptr;
  for (UINT i = 0; factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND; i++) {
    DXGI_ADAPTER_DESC1 desc = {};
    if (adapter && SUCCEEDED(adapter->GetDesc1(&desc)) && !(desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) {
      out.push_back({static_cast<uint32_t>(desc.AdapterLuid.HighPart), desc.AdapterLuid.LowPart, desc.Description});
    }
    if (adapter) adapter->Release();
    adapter = nullptr;
  }
  factory->Release();
  return out;
}

// Every instance of a counter that has a value now, by instance name. A counter with "(*)" in its path covers every
// instance there is at each reading (new ones too).
std::vector<std::pair<std::wstring, double>> Instances(PDH_HCOUNTER counter, DWORD format) {
  std::vector<std::pair<std::wstring, double>> out;
  if (!counter) return out;
  for (int attempt = 0; attempt < 3; attempt++) {
    DWORD size = 0;
    DWORD count = 0;
    PDH_STATUS status = PdhGetFormattedCounterArrayW(counter, format, &size, &count, nullptr);
    if (status != static_cast<PDH_STATUS>(PDH_MORE_DATA) || size == 0) return out;
    std::vector<BYTE> buffer(size);
    auto* items = reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W*>(buffer.data());
    status = PdhGetFormattedCounterArrayW(counter, format, &size, &count, items);
    if (status == static_cast<PDH_STATUS>(PDH_MORE_DATA)) continue;  // instances came meanwhile
    if (status != ERROR_SUCCESS) return out;
    for (DWORD i = 0; i < count; i++) {
      const PDH_FMT_COUNTERVALUE& value = items[i].FmtValue;
      if ((value.CStatus == PDH_CSTATUS_VALID_DATA || value.CStatus == PDH_CSTATUS_NEW_DATA) && items[i].szName) {
        out.emplace_back(items[i].szName, value.doubleValue);
      }
    }
    return out;
  }
  return out;
}

// Reads the app's and the computer's processor use, and the app's memory: each reading gives the use since the one
// before. Quick: nothing here waits on Windows' performance counters.
class CpuReader {
 public:
  CpuReader() {
    cores_ = static_cast<int>(GetActiveProcessorCount(ALL_PROCESSOR_GROUPS));
    if (cores_ <= 0) {
      SYSTEM_INFO info = {};
      GetSystemInfo(&info);
      cores_ = static_cast<int>(info.dwNumberOfProcessors);
    }
    if (cores_ <= 0) cores_ = 1;
  }

  Usage Read() {
    Usage usage;
    usage.cores = cores_;
    const auto now = std::chrono::steady_clock::now();
    FILETIME created, exited, kernel, user;
    const bool have_process = GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user) != 0;
    const uint64_t process = have_process ? Ticks(kernel) + Ticks(user) : 0;
    FILETIME idle, system_kernel, system_user;
    const bool have_system = GetSystemTimes(&idle, &system_kernel, &system_user) != 0;
    // The system's kernel time includes its idle time.
    const uint64_t system_total = have_system ? Ticks(system_kernel) + Ticks(system_user) : 0;
    const uint64_t system_busy = have_system ? system_total - Ticks(idle) : 0;
    if (have_last_) {
      const double wall = std::chrono::duration<double>(now - last_time_).count() * 1e7;  // in 100 ns, as FILETIME
      if (have_process && wall > 0) {
        usage.cpu_percent = 100.0 * static_cast<double>(process - last_process_) / (wall * cores_);
      }
      if (have_system && system_total > last_system_total_) {
        usage.system_cpu_percent = 100.0 * static_cast<double>(system_busy - last_system_busy_) /
                                   static_cast<double>(system_total - last_system_total_);
      }
      usage.ready = true;
    }
    have_last_ = have_process && have_system;
    last_time_ = now;
    last_process_ = process;
    last_system_total_ = system_total;
    last_system_busy_ = system_busy;

    PROCESS_MEMORY_COUNTERS_EX memory = {};
    memory.cb = sizeof(memory);
    if (GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory),
                             sizeof(memory))) {
      usage.memory_mb = static_cast<double>(memory.PrivateUsage) / (1024.0 * 1024.0);
    }
    return usage;
  }

 private:
  int cores_ = 1;
  bool have_last_ = false;
  std::chrono::steady_clock::time_point last_time_;
  uint64_t last_process_ = 0;
  uint64_t last_system_total_ = 0;
  uint64_t last_system_busy_ = 0;
};

// The app's graphics card use, from the same counters as Task Manager's GPU columns and Performance Monitor's "GPU
// Engine" (Windows 10 1709 and newer). These can be very slow (seconds per reading on a busy computer, with a game
// running), so they're read on a thread of their own and never hold up the processor numbers.
class GpuReader {
 public:
  GpuReader() : prefix_(L"pid_" + std::to_wstring(GetCurrentProcessId()) + L"_"), adapters_(Adapters()) {
    if (PdhOpenQueryW(nullptr, 0, &query_) != ERROR_SUCCESS) {
      query_ = nullptr;
      return;
    }
    if (PdhAddEnglishCounterW(query_, L"\\GPU Engine(*)\\Utilization Percentage", 0, &engines_) != ERROR_SUCCESS) {
      engines_ = nullptr;
    }
    if (PdhAddEnglishCounterW(query_, L"\\GPU Process Memory(*)\\Dedicated Usage", 0, &gpu_memory_) != ERROR_SUCCESS) {
      gpu_memory_ = nullptr;
    }
    PdhCollectQueryData(query_);
  }

  ~GpuReader() {
    if (query_) PdhCloseQuery(query_);
  }

  GpuReader(const GpuReader&) = delete;
  GpuReader& operator=(const GpuReader&) = delete;

  bool available() const { return query_ && (engines_ || gpu_memory_); }

  // Fills in usage.gpu and usage.gpu_memory_mb; false when nothing could be read.
  bool Read(Usage& usage) {
    if (!query_ || PdhCollectQueryData(query_) != ERROR_SUCCESS) return false;
    // Instances are named like pid_36916_luid_0x00000000_0x00015812_phys_0_eng_5_engtype_VideoEncode.
    std::map<std::pair<std::wstring, std::wstring>, double> busiest;
    for (const auto& [name, percent] : Instances(engines_, PDH_FMT_DOUBLE | PDH_FMT_NOCAP100)) {
      if (name.compare(0, prefix_.size(), prefix_) != 0) continue;
      const size_t type_at = name.find(L"engtype_");
      const std::wstring engine = type_at == std::wstring::npos ? L"Other" : name.substr(type_at + 8);
      double& top = busiest[{AdapterName(name), engine.empty() ? L"Other" : engine}];
      if (percent > top) top = percent;
    }
    for (const auto& [key, percent] : busiest) {
      usage.gpu.push_back({Utf8FromUtf16(key.first.c_str()), Utf8FromUtf16(key.second.c_str()), percent});
    }
    double dedicated = 0;
    bool any = false;
    for (const auto& [name, bytes] : Instances(gpu_memory_, PDH_FMT_DOUBLE)) {
      if (name.compare(0, prefix_.size(), prefix_) != 0) continue;
      dedicated += bytes;
      any = true;
    }
    if (any) usage.gpu_memory_mb = dedicated / (1024.0 * 1024.0);
    return true;
  }

 private:
  // The card a counter instance is on, from the LUID in its name ("luid_0x<high>_0x<low>").
  std::wstring AdapterName(const std::wstring& instance) const {
    const size_t at = instance.find(L"luid_0x");
    if (at == std::wstring::npos) return L"Graphics card";
    wchar_t* end = nullptr;
    const uint32_t high = static_cast<uint32_t>(wcstoul(instance.c_str() + at + 7, &end, 16));
    if (!end || wcsncmp(end, L"_0x", 3) != 0) return L"Graphics card";
    const uint32_t low = static_cast<uint32_t>(wcstoul(end + 3, nullptr, 16));
    for (const Adapter& adapter : adapters_) {
      if (adapter.high == high && adapter.low == low) return adapter.name;
    }
    return L"Graphics card";
  }

  const std::wstring prefix_;
  const std::vector<Adapter> adapters_;
  PDH_HQUERY query_ = nullptr;
  PDH_HCOUNTER engines_ = nullptr;
  PDH_HCOUNTER gpu_memory_ = nullptr;
};

// The reading threads' state. Never freed: the threads are detached, and may still be finishing a reading while the
// app closes.
struct UsageState {
  std::mutex lock;
  std::condition_variable wake;
  Usage cpu;  // the processor thread's newest reading (no graphics card numbers)
  std::vector<GpuEngineUse> gpu;  // the graphics card thread's newest reading
  double gpu_memory_mb = -1;
  bool cpu_running = false;
  bool gpu_running = false;
  bool no_gpu_counters = false;  // this Windows has none: not tried again
  bool stopped = false;
  std::chrono::steady_clock::time_point asked;
};

UsageState& State() {
  static UsageState* state = new UsageState();
  return *state;
}

// Waits 2 seconds (or until stopped); false when the thread should end: stopped, or nobody asked for 15 seconds.
bool KeepGoing(UsageState& state, std::unique_lock<std::mutex>& hold) {
  if (state.stopped || std::chrono::steady_clock::now() - state.asked > std::chrono::seconds(15)) return false;
  state.wake.wait_for(hold, std::chrono::seconds(2), [&state] { return state.stopped; });
  return !state.stopped;
}

void CpuLoop() {
  UsageState& state = State();
  CpuReader reader;
  while (true) {
    const Usage usage = reader.Read();
    std::unique_lock<std::mutex> hold(state.lock);
    state.cpu = usage;
    if (!KeepGoing(state, hold)) {
      state.cpu_running = false;
      return;
    }
  }
}

void GpuLoop() {
  UsageState& state = State();
  GpuReader reader;
  bool first = true;
  while (true) {
    Usage usage;
    // The first collection (in the constructor) only sets the counters' starting point.
    const bool read = !first && reader.Read(usage);
    first = false;
    std::unique_lock<std::mutex> hold(state.lock);
    if (read) {
      state.gpu = std::move(usage.gpu);
      state.gpu_memory_mb = usage.gpu_memory_mb;
    }
    if (!reader.available()) state.no_gpu_counters = true;
    if (!reader.available() || !KeepGoing(state, hold)) {
      state.gpu_running = false;
      return;
    }
  }
}

}  // namespace

Usage ReadUsage() {
  UsageState& state = State();
  std::lock_guard<std::mutex> hold(state.lock);
  state.asked = std::chrono::steady_clock::now();
  if (!state.stopped && !state.cpu_running) {
    state.cpu = Usage();
    state.cpu_running = true;
    std::thread(CpuLoop).detach();
  }
  if (!state.stopped && !state.gpu_running && !state.no_gpu_counters) {
    state.gpu.clear();
    state.gpu_memory_mb = -1;
    state.gpu_running = true;
    std::thread(GpuLoop).detach();
  }
  Usage usage = state.cpu;
  usage.gpu = state.gpu;
  usage.gpu_memory_mb = state.gpu_memory_mb;
  return usage;
}

void StopUsage() {
  UsageState& state = State();
  {
    std::lock_guard<std::mutex> hold(state.lock);
    state.stopped = true;
  }
  state.wake.notify_all();
}

std::string ProcessorName() {
  wchar_t name[256] = {};
  DWORD size = sizeof(name);
  if (RegGetValueW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", L"ProcessorNameString",
                   RRF_RT_REG_SZ, nullptr, name, &size) != ERROR_SUCCESS) {
    return "";
  }
  std::wstring text(name);
  while (!text.empty() && text.back() == L' ') text.pop_back();
  const size_t start = text.find_first_not_of(L' ');
  return start == std::wstring::npos ? "" : Utf8FromUtf16(text.c_str() + start);
}

std::vector<std::string> GraphicsCards() {
  std::vector<std::string> out;
  for (const Adapter& adapter : Adapters()) {
    const std::string name = Utf8FromUtf16(adapter.name.c_str());
    bool seen = false;
    for (const std::string& other : out) seen = seen || other == name;
    if (!seen) out.push_back(name);
  }
  return out;
}

}  // namespace desktop
