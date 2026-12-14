// Build with the embedded models: cargo build --release --locked in dfn/, then from native/:
// cc -O2 -c rnnoise2_all.c -o /tmp/rnnoise2.o
// cc -O2 test/run_dfn_mic.c dfn/target/release/libdestinova_dfn.a /tmp/rnnoise2.o -lpthread -ldl -lm -o /tmp/run_dfn_mic
#include "../dfn/dfn.h"
#include "signal.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

int main(void) {
  float raw[480], input[480], expected[480], actual[480];
  assert(!dfn_process_mic(NULL, actual, 0));
  assert(!dfn_create_from_path(NULL, 100));
  assert(!dfn_create_from_path("missing-model.tar.gz", 100));
  for (int model = 0; model < 2; model++) {
    const char *path = model ? "dfn/vendor/DeepFilterNet/models/DeepFilterNet3_ll_onnx.tar.gz"
                             : "dfn/vendor/DeepFilterNet/models/DeepFilterNet3_onnx.tar.gz";
    Dfn *ref = dfn_create(model, 100), *mic = dfn_create_from_path(path, 100);
    assert(ref && mic && dfn_frame_length(ref) == 480);
    assert(!dfn_process_mic(mic, NULL, 0));
    clock_t old = 0, current = 0;
    test_seed = 1;
    for (int b = 0; b < 400; b++) {
      int quiet = b % 100 >= 65;
      dfn_set_quiet(ref, quiet);
      dfn_set_quiet(mic, quiet);
      for (int i = 0; i < 480; i++) raw[i] = test_signal(b * 480 + i, 48000) * 32768;
      memcpy(actual, raw, sizeof raw);
      clock_t start = clock();
      for (int i = 0; i < 480; i++) input[i] = raw[i] / 32768;
      // Alternate separate and in-place normalized buffers.
      float *out = b % 2 ? input : expected;
      float snr = dfn_process(ref, input, out);
      assert(snr == snr);
      if (!quiet) for (int i = 0; i < 480; i++) out[i] *= 32768;
      old += clock() - start;
      start = clock();
      int ok = dfn_process_mic(mic, actual, quiet);
      current += clock() - start;
      assert(ok == !quiet);
      assert(!memcmp(actual, quiet ? raw : out, sizeof raw));
    }
    printf("Model %d: 192000 exact samples, reference %.1f ms, mic %.1f ms\n", model,
           1000.0 * old / CLOCKS_PER_SEC, 1000.0 * current / CLOCKS_PER_SEC);
    dfn_free(ref);
    dfn_free(mic);
  }
}
