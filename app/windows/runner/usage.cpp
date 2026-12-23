// How much the app uses (processor, graphics card, memory), for the performance report: see desktop.h, ReadUsage.
#include <windows.h>

#include <dxgi.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <psapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <cmath>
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
// before (the first only sets the starting point). Quick: nothing here waits on Windows' performance counters.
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

  Usage Read(HANDLE target = GetCurrentProcess()) {
    Usage usage;
    usage.cores = cores_;
    const auto now = std::chrono::steady_clock::now();
    FILETIME created, exited, kernel, user;
    const bool have_process = GetProcessTimes(target, &created, &exited, &kernel, &user) != 0;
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

    // PROCESS_MEMORY_COUNTERS_EX2 layout, also when the build targets an older Windows SDK.
    // Ask for both counters in one call. Older Windows may only fill the EX prefix.
    struct MemoryCounters {
      PROCESS_MEMORY_COUNTERS_EX base;
      SIZE_T private_working_set;
      ULONG64 shared_commit;
    } memory = {};
    constexpr double mb = 1024.0 * 1024.0;
    memory.base.cb = sizeof(memory);
    auto* counters = reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory);
    if (GetProcessMemoryInfo(target, counters, sizeof(memory))) {
      usage.memory_mb = static_cast<double>(memory.base.PrivateUsage) / mb;
      if (memory.private_working_set > 0) {
        usage.private_ram_mb = static_cast<double>(memory.private_working_set) / mb;
      }
    } else {
      memory.base.cb = sizeof(memory.base);
      if (GetProcessMemoryInfo(target, counters, sizeof(memory.base))) {
        usage.memory_mb = static_cast<double>(memory.base.PrivateUsage) / mb;
      }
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
  bool Read(Usage& usage, DWORD pid, ReceiverUsage& receiver) {
    if (!query_ || PdhCollectQueryData(query_) != ERROR_SUCCESS) return false;
    // Instances are named like pid_36916_luid_0x00000000_0x00015812_phys_0_eng_5_engtype_VideoEncode.
    std::map<std::pair<std::wstring, std::wstring>, double> busiest;
    const std::wstring receiver_prefix = pid ? L"pid_" + std::to_wstring(pid) + L"_" : L"";
    for (const auto& [name, percent] : Instances(engines_, PDH_FMT_DOUBLE | PDH_FMT_NOCAP100)) {
      if (pid && name.compare(0, receiver_prefix.size(), receiver_prefix) == 0) {
        if (name.find(L"engtype_VideoDecode") != std::wstring::npos && percent > receiver.decode) receiver.decode = percent;
        if (name.find(L"engtype_3D") != std::wstring::npos && percent > receiver.render) receiver.render = percent;
        continue;
      }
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

// The readers' state. Never freed: the graphics card thread is detached, and may still be finishing a reading while
// the app closes.
struct UsageState {
  std::mutex lock;
  std::condition_variable wake;
  CpuReader cpu;  // read right when asked (quick), the change since the ask before
  std::vector<GpuEngineUse> gpu;  // the graphics card thread's newest reading
  double gpu_memory_mb = -1;
  CpuReader receiver_cpu;
  DWORD receiver_pid = 0;
  ReceiverUsage receiver_gpu;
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

void GpuLoop() {
  UsageState& state = State();
  GpuReader reader;
  DWORD pid = 0;
  bool first = true;
  while (true) {
    Usage usage;
    // The first collection (in the constructor) only sets the counters' starting point.
    ReceiverUsage receiver;
    const bool read = !first && reader.Read(usage, pid, receiver);
    first = false;
    std::unique_lock<std::mutex> hold(state.lock);
    if (read) {
      state.gpu = std::move(usage.gpu);
      state.gpu_memory_mb = usage.gpu_memory_mb;
    }
    if (pid == state.receiver_pid) state.receiver_gpu = receiver;
    pid = state.receiver_pid;
    if (!reader.available()) state.no_gpu_counters = true;
    if (!reader.available() || !KeepGoing(state, hold)) {
      state.gpu_running = false;
      return;
    }
  }
}

}  // namespace

Usage ReadUsage(DWORD receiver_pid, ReceiverUsage& receiver) {
  UsageState& state = State();
  std::lock_guard<std::mutex> hold(state.lock);
  state.asked = std::chrono::steady_clock::now();
  // The processor and memory: a few quick calls, so read here and now (never waiting on a thread).
  Usage usage = state.cpu.Read();
  // Reuse the app's wildcard GPU collection. Never mix two receiver processes.
  if (state.receiver_pid != receiver_pid) {
    state.receiver_pid = receiver_pid;
    state.receiver_cpu = CpuReader();
    state.receiver_gpu = ReceiverUsage();
  }
  if (receiver_pid) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, FALSE, receiver_pid);
    if (process) {
      const Usage sample = state.receiver_cpu.Read(process);
      CloseHandle(process);
      receiver = state.receiver_gpu;
      receiver.cpu = sample.cpu_percent;
      receiver.ram = sample.private_ram_mb;
      receiver.commit = sample.memory_mb;
    }
  }
  if (!state.stopped && !state.gpu_running && !state.no_gpu_counters) {
    state.gpu.clear();
    state.gpu_memory_mb = -1;
    state.gpu_running = true;
    std::thread(GpuLoop).detach();
  }
  usage.gpu = state.gpu;
  usage.gpu_memory_mb = state.gpu_memory_mb;
  return usage;
}

namespace {

// A thread's own name (Windows 10 1607 and newer; WebRTC names its threads), or "".
std::wstring ThreadName(HANDLE thread) {
  using Get = HRESULT(WINAPI*)(HANDLE, PWSTR*);
  static const Get get = reinterpret_cast<Get>(
      reinterpret_cast<void*>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "GetThreadDescription")));
  if (!get) return L"";
  PWSTR text = nullptr;
  std::wstring name;
  if (SUCCEEDED(get(thread, &text)) && text) {
    name = text;
    LocalFree(text);
  }
  return name;
}

// The program file a thread was started from ("libwebrtc.dll", "flutter_windows.dll", a driver's), or "".
std::wstring ThreadModule(HANDLE thread) {
  using Query = LONG(WINAPI*)(HANDLE, int, PVOID, ULONG, PULONG);
  static const Query query = reinterpret_cast<Query>(
      reinterpret_cast<void*>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationThread")));
  if (!query) return L"";
  void* start = nullptr;
  const int kWin32StartAddress = 9;  // ThreadQuerySetWin32StartAddress
  if (query(thread, kWin32StartAddress, &start, static_cast<ULONG>(sizeof(start)), nullptr) != 0 || !start) return L"";
  HMODULE module = nullptr;
  if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                          static_cast<LPCWSTR>(start), &module) ||
      !module) {
    return L"";
  }
  wchar_t path[MAX_PATH] = {};
  const DWORD length = GetModuleFileNameW(module, path, MAX_PATH);
  const std::wstring name(path, length);
  const size_t slash = name.find_last_of(L"\\/");
  return slash == std::wstring::npos ? name : name.substr(slash + 1);
}

std::string ThreadLabel(HANDLE thread) {
  const std::wstring name = ThreadName(thread);
  const std::wstring module = ThreadModule(thread);
  if (name.empty() && module.empty()) return "unnamed";
  if (name.empty()) return Utf8FromUtf16(module.c_str());
  if (module.empty()) return Utf8FromUtf16(name.c_str());
  return Utf8FromUtf16((name + L" (" + module + L")").c_str());
}

const double kMb = 1024.0 * 1024.0;

// Only used from the thread that answers "usageDetail" (flutter_window.cpp).
class DetailReader {
 public:
  UsageDetail Read() {
    UsageDetail detail;
    ReadThreads(detail);
    ReadMemory(detail);
    return detail;
  }

 private:
  void ReadThreads(UsageDetail& detail) {
    const auto now = std::chrono::steady_clock::now();
    const double wall = have_last_ ? std::chrono::duration<double>(now - last_time_).count() * 1e7 : 0;  // 100 ns
    const DWORD process = GetCurrentProcessId();
    std::map<std::string, uint64_t> spent_by_label;
    std::map<DWORD, uint64_t> ticks_now;
    const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snapshot != INVALID_HANDLE_VALUE) {
      THREADENTRY32 entry = {};
      entry.dwSize = sizeof(entry);
      if (Thread32First(snapshot, &entry)) {
        do {
          if (entry.th32OwnerProcessID != process) continue;
          const HANDLE thread = OpenThread(THREAD_QUERY_INFORMATION, FALSE, entry.th32ThreadID);
          if (!thread) continue;
          FILETIME created, exited, kernel, user;
          if (GetThreadTimes(thread, &created, &exited, &kernel, &user)) {
            const uint64_t ticks = Ticks(kernel) + Ticks(user);
            ticks_now[entry.th32ThreadID] = ticks;
            const auto before = ticks_.find(entry.th32ThreadID);
            // A thread not seen before, or its number used again by a new one: counted from the next reading.
            if (before != ticks_.end() && ticks > before->second) {
              spent_by_label[ThreadLabel(thread)] += ticks - before->second;
            }
          }
          CloseHandle(thread);
        } while (Thread32Next(snapshot, &entry));
      }
      CloseHandle(snapshot);
    }
    detail.thread_count = static_cast<int>(ticks_now.size());
    if (wall > 0) {
      for (const auto& [label, spent] : spent_by_label) {
        const double percent = 100.0 * static_cast<double>(spent) / wall;
        if (percent >= 0.5) detail.threads.push_back({label, percent});
      }
      std::sort(detail.threads.begin(), detail.threads.end(),
                [](const ThreadUse& a, const ThreadUse& b) { return a.percent > b.percent; });
      if (detail.threads.size() > 12) detail.threads.resize(12);
    }
    ticks_ = std::move(ticks_now);
    have_last_ = true;
    last_time_ = now;
  }

  void ReadMemory(UsageDetail& detail) {
    PROCESS_MEMORY_COUNTERS counters = {};
    counters.cb = sizeof(counters);
    if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters))) {
      detail.working_set_mb = static_cast<double>(counters.WorkingSetSize) / kMb;
    }
    // Everything the app has in use, block by block: its own (private), program files, and mapped files.
    uint64_t own = 0, image = 0, mapped = 0;
    std::map<const void*, uint64_t> own_by_block;  // by the allocation each part belongs to
    // Each private allocation's whole size (reserved, used or not), and whether any of it is write-combined or
    // uncached (memory set up for the graphics card: its driver's and the drawing's) or runnable code.
    std::map<const void*, uint64_t> reserved_by_block;
    std::map<const void*, int> kind_by_block;  // 1 graphics, 2 code
    MEMORY_BASIC_INFORMATION info = {};
    const unsigned char* at = nullptr;
    while (VirtualQuery(at, &info, sizeof(info)) == sizeof(info)) {
      if (info.State != MEM_FREE && info.Type == MEM_PRIVATE) {
        reserved_by_block[info.AllocationBase] += static_cast<uint64_t>(info.RegionSize);
      }
      if (info.State == MEM_COMMIT) {
        const uint64_t size = static_cast<uint64_t>(info.RegionSize);
        if (info.Type == MEM_PRIVATE) {
          own += size;
          own_by_block[info.AllocationBase] += size;
          if (info.Protect & (PAGE_WRITECOMBINE | PAGE_NOCACHE)) {
            kind_by_block[info.AllocationBase] = 1;
          } else if ((info.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE)) &&
                     kind_by_block[info.AllocationBase] == 0) {
            kind_by_block[info.AllocationBase] = 2;
          }
        } else if (info.Type == MEM_IMAGE) {
          image += size;
        } else {
          mapped += size;
        }
      }
      const unsigned char* next = static_cast<const unsigned char*>(info.BaseAddress) + info.RegionSize;
      if (next <= at) break;
      at = next;
    }
    uint64_t big = 0;
    int big_count = 0;
    std::vector<std::pair<uint64_t, const void*>> bigs;
    for (const auto& block : own_by_block) {
      if (block.second >= 16ull * 1024 * 1024) {
        big += block.second;
        big_count++;
        bigs.push_back({block.second, block.first});
      }
    }
    // The big blocks one by one, biggest first: "17 MB of 64 reserved (graphics)", to tell what holds them.
    std::sort(bigs.begin(), bigs.end(), [](const auto& a, const auto& b) { return a.first > b.first; });
    std::string described;
    const auto mb = [](uint64_t bytes) { return std::to_string(std::llround(static_cast<double>(bytes) / kMb)); };
    for (size_t i = 0; i < bigs.size() && i < 16; i++) {
      const uint64_t reserved = reserved_by_block[bigs[i].second];
      const int kind = kind_by_block[bigs[i].second];
      if (!described.empty()) described += ", ";
      described += mb(bigs[i].first) + " MB";
      if (reserved > bigs[i].first + kMb) described += " of " + mb(reserved) + " reserved";
      if (kind == 1) described += " (graphics)";
      if (kind == 2) described += " (code)";
    }
    detail.big_blocks_detail = described;
    detail.private_mb = static_cast<double>(own) / kMb;
    detail.image_mb = static_cast<double>(image) / kMb;
    detail.mapped_mb = static_cast<double>(mapped) / kMb;
    detail.big_blocks_mb = static_cast<double>(big) / kMb;
    detail.big_blocks = big_count;

    // Adding up Windows' heaps goes through every block in them, and meanwhile no other thread gets memory from the heap
    // it's at: every 2 seconds, that held up the window. So only when the app's own memory has changed by 50 MB since
    // (the report explains jumps of 150 MB), or after a minute; the last numbers in between.
    const auto now = std::chrono::steady_clock::now();
    const uint64_t changed = own > heaps_at_own_ ? own - heaps_at_own_ : heaps_at_own_ - own;
    if (!have_heaps_ || changed >= 50ull * 1024 * 1024 || now - heaps_time_ >= std::chrono::minutes(1)) {
      ReadHeaps();
      have_heaps_ = true;
      heaps_at_own_ = own;
      heaps_time_ = now;
    }
    detail.heaps_mb = heaps_mb_;
    detail.heaps_used_mb = heaps_used_mb_;
  }

  // Windows' heaps (what native code's new and malloc use).
  void ReadHeaps() {
    struct Summary {
      DWORD cb;
      SIZE_T allocated;
      SIZE_T committed;
      SIZE_T reserved;
      SIZE_T max_reserve;
    };
    using GetSummary = BOOL(WINAPI*)(HANDLE, DWORD, Summary*);
    static const GetSummary get_summary = reinterpret_cast<GetSummary>(
        reinterpret_cast<void*>(GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "HeapSummary")));
    HANDLE heaps[256] = {};
    const DWORD count = GetProcessHeaps(256, heaps);
    if (get_summary && count > 0 && count <= 256) {
      uint64_t committed = 0, allocated = 0;
      for (DWORD i = 0; i < count; i++) {
        Summary summary = {};
        summary.cb = sizeof(summary);
        if (get_summary(heaps[i], 0, &summary)) {
          committed += static_cast<uint64_t>(summary.committed);
          allocated += static_cast<uint64_t>(summary.allocated);
        }
      }
      heaps_mb_ = static_cast<double>(committed) / kMb;
      heaps_used_mb_ = static_cast<double>(allocated) / kMb;
    }
  }

  bool have_last_ = false;
  std::chrono::steady_clock::time_point last_time_;
  std::map<DWORD, uint64_t> ticks_;
  // The heaps' numbers, with when and at how much memory of the app's own they were read.
  bool have_heaps_ = false;
  double heaps_mb_ = -1;
  double heaps_used_mb_ = -1;
  uint64_t heaps_at_own_ = 0;
  std::chrono::steady_clock::time_point heaps_time_;
};

}  // namespace

UsageDetail ReadUsageDetail() {
  static DetailReader* reader = new DetailReader();
  return reader->Read();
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
