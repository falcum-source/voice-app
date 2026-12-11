#include "webrtc_library.h"

#include <windows.h>

#include <fstream>
#include <iterator>
#include <string>

namespace {

std::wstring AppFolder() {
  wchar_t path[MAX_PATH * 2];
  const DWORD n = ::GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
  if (n == 0 || n >= std::size(path)) return L"";
  std::wstring folder(path, n);
  const size_t slash = folder.find_last_of(L"\\/");
  return slash == std::wstring::npos ? L"" : folder.substr(0, slash);
}

std::string ReadChoice(const std::wstring& file) {
  std::ifstream in(file);
  std::string choice;
  std::getline(in, choice);
  while (!choice.empty() && (choice.back() == '\r' || choice.back() == ' ')) choice.pop_back();
  return choice;
}

void WriteChoice(const std::wstring& file, const char* choice) {
  std::ofstream out(file, std::ios::trunc);
  out << choice;
}

void Say(const wchar_t* what) { ::SetEnvironmentVariableW(L"DESTINOVA_WEBRTC", what); }

// The trial library this start took ("trial", "trial-2", ...; "" for the usual one) and the file its choice is in.
std::string started_with;
std::wstring choice_file;

}  // namespace

void SetWebRtcLibraryStarting(bool starting) {
  if (started_with.empty()) return;
  WriteChoice(choice_file, (starting ? started_with + "-starting" : started_with).c_str());
}

void PickWebRtcLibrary() {
  Say(L"usual");
  const std::wstring folder = AppFolder();
  if (folder.empty()) return;
  const std::wstring file = folder + L"\\webrtc-library.txt";
  const std::string choice = ReadChoice(file);
  const std::string starting = "-starting";
  if (choice.size() > starting.size() &&
      choice.compare(choice.size() - starting.size(), starting.size(), starting) == 0) {
    // The last start with a trial library didn't get as far as the app: back to the usual one.
    WriteChoice(file, "usual");
    Say(L"usual-fallback");
    return;
  }
  // "trial" is webrtc-trial\, "trial-2" webrtc-trial-2\, and so on.
  if (choice != "trial" && choice.rfind("trial-", 0) != 0) return;
  for (const char c : choice) {
    if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-')) return;
  }
  const std::wstring id(choice.begin(), choice.end());
  const std::wstring trial = folder + L"\\webrtc-" + id + L"\\libwebrtc.dll";
  if (::GetFileAttributesW(trial.c_str()) == INVALID_FILE_ATTRIBUTES) return;

  WriteChoice(file, (choice + starting).c_str());
  // Its own folder first for anything it needs, then the app's folder as usual.
  if (!::LoadLibraryExW(trial.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH)) {
    WriteChoice(file, "usual");
    Say(L"usual-fallback");
    return;
  }
  Say(id.c_str());
  started_with = choice;
  choice_file = file;
}
