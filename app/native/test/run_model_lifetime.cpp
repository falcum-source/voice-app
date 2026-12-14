// The model loader outlives a microphone that closes while the file is opening.
// A delayed stub makes this ordering deterministic without shipping a model.
#define DESTINOVA_DFN
#include "../mic_cleanup.h"
#include <cassert>
#include <chrono>
#include <future>
#include <string>

struct Dfn {};
extern "C" MicCleanupRs* mic_cleanup_new(int) { return nullptr; }
extern "C" void mic_cleanup_free(MicCleanupRs*) {}
static std::promise<void> started, resume_load, freed;
static Dfn model;

extern "C" Dfn* dfn_create_from_path(const char* path, float) {
  assert(std::string(path) == "models/DeepFilterNet3_onnx.tar.gz");
  started.set_value();
  resume_load.get_future().wait();
  return &model;
}

extern "C" size_t dfn_frame_length(const Dfn*) { return 480; }
extern "C" size_t dfn_sample_rate(const Dfn*) { return 48000; }
extern "C" void dfn_free(Dfn* d) {
  assert(d == &model);
  freed.set_value_at_thread_exit();
}

int main() {
  using namespace std::chrono_literals;
  {
    MicCleanup mic;
    mic.Set(2, 0, "models");
    assert(started.get_future().wait_for(5s) == std::future_status::ready);
  }
  resume_load.set_value();
  assert(freed.get_future().wait_for(5s) == std::future_status::ready);
}
