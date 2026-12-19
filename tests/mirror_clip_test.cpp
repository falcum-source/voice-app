// g++ -std=c++17 tests/mirror_clip_test.cpp -o /tmp/mirror-test && /tmp/mirror-test
#include "../app/windows/runner/mirror_recorder.h"
#include <cassert>
#ifndef _WIN32
namespace mirror {
const auto root = std::filesystem::temp_directory_path() /
                  ("mirror-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
std::filesystem::path ClipPath(bool replay) { return root / (replay ? "replay.mkv" : "recording.mkv"); }
}  // namespace mirror
#endif

int main() {
  using namespace mirror;
  assert(KeyFrame({0, 0, 0, 1, 0x67, 1, 0, 0, 1, 0x65}, "H264"));
  assert(!KeyFrame({0, 0, 0, 1, 0x41}, "H264"));
  assert(KeyFrame({0, 0, 1, 0x26, 1}, "hev1"));
  assert(!KeyFrame({0, 0, 1, 0x02, 1}, "hev1"));
  assert(KeyFrame({0xff, 0xd8}, "MJPG"));

  Replay ring;
  auto bytes = std::make_shared<Bytes>(1024);
  ring.Add({0, false, false, bytes});
  ring.Add({1, true, false, bytes});
  assert(ring.packets.empty());
  ring.Add({100, true, true, bytes});
  ring.Add({150, false, false, bytes});
  ring.Add({200, true, false, bytes});
  ring.Add({2100, true, true, bytes});
  ring.Add({30100, true, false, bytes});
  auto snapshot = ring;
  ring.Add({30101, false, false, bytes});
  assert(snapshot.packets.front().ms == 100);
  assert(ring.packets.front().ms == 2100);
  assert(ring.bytes == 3 * bytes->size());
  auto large = std::make_shared<Bytes>(1024 * 1024);
  for (int i = 0; i < 145; ++i) ring.Add({30200 + i, true, i % 10 == 0, large});
  assert(ring.bytes <= 128 * 1024 * 1024 && ring.packets.front().key);

  // EBML sizes reserve all-ones for unknown length.
  Bytes out;
  Header(out, 0xa3, 127);
  assert(out == Bytes({0xa3, 0x40, 0x7f}));

#ifndef _WIN32
  // Save concurrently with the continuous recording. A disconnect must
  // finish both files without leaking any frames into the next connection.
  assert(std::filesystem::create_directory(root));
  Recorder recorder;
  assert(recorder.Command('r')[0] == '0');
  recorder.Feed(bytes, "MJPG", 320, 240);
  recorder.Feed(bytes, "", 0, 0, 48000, 2);
  assert(recorder.Command('r')[0] == '1');
  assert(recorder.Command('s')[0] == '1');
  recorder.Feed(bytes, "MJPG", 320, 240);
  recorder.Reset(true);
  assert(recorder.Command('s').find("Waiting") != std::string::npos);
  assert(std::filesystem::file_size(ClipPath(true)) > 2 * bytes->size());
  assert(std::filesystem::file_size(ClipPath(false)) > std::filesystem::file_size(ClipPath(true)));
  std::filesystem::remove_all(root);
#endif
}
