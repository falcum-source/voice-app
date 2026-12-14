// run_rs.sh compares every output sample between C and Rust. A delayed copy
// of deterministic playback spans both ring boundaries and partial batches.
#include "../screen_echo.h"
#include "signal.h"
#include <assert.h>
#include <stdio.h>
#include <time.h>

int main(void) {
  enum { block = SCREEN_ECHO_BLOCK, rate = SCREEN_ECHO_RATE, delay = 9600 };
  static float played[rate * 24], captured[rate * 24];
  ScreenEcho *e = screen_echo_new();
  assert(e);
  for (size_t i = 0; i < sizeof played / sizeof *played; i++) {
    played[i] = i / rate == 7 ? 0 : test_noise() * 8000;
    captured[i] = (i >= delay ? played[i - delay] * 0.7f : 0) + test_noise() * 1200;
  }
  clock_t start = clock();
  int locked = 0;
  for (int b = 0; b < 2400; b++) {
    float *x = captured + b * block;
    screen_echo_played(e, played + b * block, block, rate);
    if (b == 1300) screen_echo_restart(e);
    int split = b % 3 == 0 ? b % block : block;
    screen_echo_clean(e, x, split);
    screen_echo_clean(e, x + split, block - split);
    locked += e->locked;
  }
  assert(locked > 1500 && e->locks >= 2);
  fprintf(stderr, "Echo: %d locked blocks, %.2f ms CPU for 24 seconds\n",
          locked, 1000.0 * (clock() - start) / CLOCKS_PER_SEC);
  assert(fwrite(captured, sizeof captured, 1, stdout) == 1);
  screen_echo_free(e);
}
