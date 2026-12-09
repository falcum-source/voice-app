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

}  // namespace

void PickWebRtcLibrary() {
  Say(L"usual");
  const std::wstring folder = AppFolder();
  if (folder.empty()) return;
  const std::wstring trial = folder + L"\\webrtc-trial\\libwebrtc.dll";
  if (::GetFileAttributesW(trial.c_str()) == INVALID_FILE_ATTRIBUTES) return;

  const std::wstring file = folder + L"\\webrtc-library.txt";
  const std::string choice = ReadChoice(file);
  if (choice == "trial-starting") {
    // The last start with the trial library didn't get as far as the app: back to the usual one.
    WriteChoice(file, "usual");
    Say(L"usual-fallback");
    return;
  }
  if (choice != "trial") return;

  WriteChoice(file, "trial-starting");
  // Its own folder first for anything it needs, then the app's folder as usual.
  if (!::LoadLibraryExW(trial.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH)) {
    WriteChoice(file, "usual");
    Say(L"usual-fallback");
    return;
  }
  Say(L"trial");
}
