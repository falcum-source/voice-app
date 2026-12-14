// Run each loader in its own Linux process so peak RSS includes model setup:
// cc -O2 -c rnnoise2_all.c -o /tmp/rnnoise2.o
// c++ -O2 -std=c++17 test/bench_model.cpp dfn/target/release/libdestinova_dfn.a /tmp/rnnoise2.o -lpthread -ldl -lm -o /tmp/bench_model
// /tmp/bench_model path dfn/vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz
// /tmp/bench_model memory dfn/vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz
#include "../dfn/dfn.h"
#include <sys/resource.h>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  const auto start = std::chrono::steady_clock::now();
  Dfn *model = nullptr;
  if (std::string(argv[1]) == "memory") {
    std::ifstream in(argv[2], std::ios::binary);
    if (!in) return 1;
    std::vector<unsigned char> bytes;
    bytes.assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
    model = dfn_create_from_model(bytes.data(), bytes.size(), 100);
  } else if (std::string(argv[1]) == "path") {
    model = dfn_create_from_path(argv[2], 100);
  }
  if (!model || dfn_frame_length(model) != 480 || dfn_sample_rate(model) != 48000) return 1;
  const auto elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - start);
  struct rusage usage = {};
  getrusage(RUSAGE_SELF, &usage);
  std::printf("%s %.1f ms, %.1f MiB peak RSS\n", argv[1], elapsed.count() * 1000, usage.ru_maxrss / 1024.0);
  dfn_free(model);
}
