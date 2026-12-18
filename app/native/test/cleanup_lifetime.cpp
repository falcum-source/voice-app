// Exercise the real asynchronous loader without downloading a model.
// The fake filter lets us stop a load exactly between creation and publication.
#define DESTINOVA_DFN
#define DESTINOVA_TEST_MODEL_LOAD
#include "mic_cleanup.h"
#include <cassert>
#include <chrono>
#include <cstdio>

struct Dfn { int serial; };
struct MicCleanupRs {};
static std::atomic<int> made{0}, freed{0}, allowed{0};
static int used = 0;

template <typename Predicate>
void Until(Predicate ready) {
  auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
  while (!ready()) {
    assert(std::chrono::steady_clock::now() < deadline);
    std::this_thread::sleep_for(std::chrono::milliseconds(1));
  }
}

Dfn* dfn_create_from_path(const char*, float) {
  const int serial = ++made;
  Until([&] { return allowed.load() >= serial; });
  return new Dfn{serial};
}
size_t dfn_frame_length(const Dfn*) { return 480; }
size_t dfn_sample_rate(const Dfn*) { return 48000; }
void dfn_set_atten_lim(Dfn*, float) {}
void dfn_free(Dfn* model) {
  if (!model) return;
  delete model;
  ++freed;
}
MicCleanupRs* mic_cleanup_new(int) { return new MicCleanupRs; }
void mic_cleanup_free(MicCleanupRs* cleanup) { delete cleanup; }
int mic_cleanup_in_word(const MicCleanupRs*) { return 0; }
int mic_cleanup_limited(const MicCleanupRs*) { return 0; }
float mic_cleanup_process(MicCleanupRs*, float*, int, int, int, int, Dfn* model, int, int, int, int) {
  used = model ? model->serial : 0;
  return 0;
}

int main() {
  float audio[480] = {};
  {
    MicCleanup mic;
    mic.Set(2, 2, "models");
    Until([] { return made == 1; });
    mic.ReleaseModel();  // Cancel while loading. Rejoin using the same settings.
    mic.Set(2, 2, "models");
    allowed = 1;
    Until([] { return made == 2; });
    assert(!mic.ModelReady() && freed == 1);
    allowed = 2;
    Until([&] { return mic.ModelReady(); });
    mic.ReleaseModel();  // Left before the first block took the model.
    Until([] { return freed == 2; });
    assert(!mic.ModelReady());

    allowed = 3;
    mic.Set(2, 2, "models");
    Until([&] { return mic.ModelReady(); });
    mic.Process(audio, 480);
    assert(used == 3 && mic.Running() == 3);
    mic.ReleaseModel();  // Already in use. No subsequent audio callback.
    mic.ReleaseModel();
    Until([] { return freed == 3; });
    assert(mic.Running() == 0);

    allowed = 4;
    mic.Set(2, 0, "models");
    Until([&] { return mic.ModelReady(); });
    mic.Process(audio, 480);
    assert(used == 4 && mic.Running() == 2);
    mic.Set(2, 2, "models");
    Until([] { return made == 5; });
    mic.ReleaseModel();
    allowed = 5;
    Until([] { return freed == 5; });
    assert(!mic.ModelReady());
  }
  assert(made == freed);
  std::puts("Model unload, cancelled load and rejoin passed");
}
