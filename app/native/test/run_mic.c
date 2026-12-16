// From app/native: cc -std=c99 -O2 test/run_mic.c -lm -o /tmp/run_mic && /tmp/run_mic
// The same gate and sample rate conversion run on Android, Windows and iOS.
#include <assert.h>
#include <math.h>
#include <stdio.h>

#include "../mic_chain.h"
#include "../mic_gate.h"
#include "../mic_auto_level.h"
#include "../mic_resample.h"

static void volume(int n) {
  MicAutoLevelSettings settings = {1, -20, 12, -55, 1};
  MicAutoLevel level;
  mic_auto_level_reset(&level);
  float x[960];
  // Loud background noise, isolated false speech detections, then a soft
  // voice. Only consecutive speech blocks should bring the volume up.
  for (int block = 0; block < 250; block++) {
    for (int i = 0; i < n; i++) x[i] = i % 2 ? 600 : -600;
    mic_auto_level_process(&level, &settings, block >= 200 || block % 15 == 0 ? 0.999f : 0.2f, x, n);
    const float amplitude = fabsf(x[n - 1]);
    if (block < 201) assert(amplitude == 600);
    if (block >= 230) assert(fabsf(amplitude - 600 * mic_db_to_lin(12)) < 0.1f);
    assert(amplitude <= 600 * 4);
  }
  // A pause should never increase the gain. The previous talker's boost
  // must be gone when the room is quiet.
  for (int block = 0; block < 30; block++) {
    const float db = level.gainDb;
    for (int i = 0; i < n; i++) x[i] = 10;
    mic_auto_level_process(&level, &settings, 0.99f, x, n);
    assert(level.gainDb <= db);
  }
  assert(x[n - 1] == 10);
  // The target includes manual boost. Don't double it, turn up an already
  // normal microphone, or apply any correction while the switch is off.
  mic_auto_level_reset(&level);
  settings.boost = 2;
  for (int block = 0; block < 60; block++) {
    for (int i = 0; i < n; i++) x[i] = 32768 * 0.05f;
    mic_auto_level_process(&level, &settings, 1, x, n);
    assert(fabsf(x[n - 1] - 32768 * 0.05f) < 0.01f);
  }
  settings.on = 0;
  for (int i = 0; i < n; i++) x[i] = 300;
  for (int block = 0; block < 60; block++) mic_auto_level_process(&level, &settings, 1, x, n);
  for (int i = 0; i < n; i++) assert(x[i] == 300);
}

static void handoff(void) {
  MicGate g;
  mic_gate_init(&g, 48000);
  g.gain = 1;
  g.hold = 1;
  float x[480], pending[480] = {0};
  // Tag each incoming sample with its position. The temporary RNNoise path
  // is two blocks behind capture, the reused DeepFilterNet model three.
  for (int block = 0; block < 60; block++) {
    const int learning = block < 40;
    const int source = block - (learning ? 2 : 3);
    for (int i = 0; i < 480; i++) x[i] = source < 0 ? 0 : 1 + 480 * source + i;
    if (learning) mic_gate_align(x, pending, 480);
    mic_gate_apply(&g, x, 480);
    for (int i = 0; i < 480; i++) {
      assert(x[i] == (block < 3 ? 0 : 1 + 480 * (block - 3) + i));
    }
  }
}

// Ten percent of the energy is above 1 kHz on each side of the denoiser.
static void update(MicGate *g, double input, double all, double voice, int n, int delay, float chance,
                   int strength, float open, float close, int blocked) {
  mic_gate_update(g, (MicBands){input, input * 0.1, 0}, (MicBands){all, all * 0.1, voice},
                  n, delay, chance, strength, open, close, blocked);
}

static void gate(void) {
  MicGate g;
  mic_gate_init(&g, 48000);
  float x[480];
  for (int block = 0; block < 350; block++) {
    // Two seconds of loud background noise, one isolated sound, a word
    // lasting 100 ms, then noise again. The model thinks the residual
    // noise is speech at first, but removed 99% of its energy.
    const int talking = block == 200 || (block >= 210 && block < 220);
    for (int i = 0; i < 480; i++) x[i] = talking ? 1000 : 100;
    const double cleaned = mic_gate_energy(x, 480);
    const float chance = talking || block < 190 ? 0.99f : 0.01f;
    update(&g, 480e6, cleaned, 0.8 * cleaned, 480, 3, chance, 2, 65, 26, 0);
    mic_gate_apply(&g, x, 480);
    if (block <= 210 || block >= 325) assert(x[479] == 0);
    if (block == 211) assert(x[479] > 950); // second consecutive block confirms speech
    if (block == 219) assert(x[479] > 999); // the last block of the word
    if (block == 228) assert(mic_gate_in_word(&g));
    if (block == 229) assert(!mic_gate_in_word(&g)); // handoff is safe after a 100 ms pause
    if (block == 248) assert(g.hold > 0);
    if (block == 249) assert(g.hold == 0);
  }
}

static void background(void) {
  MicGate g;
  mic_gate_init(&g, 48000);
  const MicBands raw = {480e6, 48e6, 0};
  // A steady low fan, even if the detector keeps calling it speech. Almost
  // none of the upper harmonics survive, and there is no change in level.
  for (int i = 0; i < 250; i++) {
    mic_gate_update(&g, raw, (MicBands){210e6, 100000, 120e6}, 480, 2, 0.997f, 2, 65, 26, 0);
    assert(!g.hold && !g.speech);
  }
  // With the high confidence from the preceding block and clear speech
  // arriving now, open in this very block. No queued audio.
  mic_gate_update(&g, raw, (MicBands){400e6, 36e6, 320e6}, 480, 2, 0.997f, 2, 65, 26, 0);
  assert(g.speech && g.hold == MIC_GATE_HOLD_BLOCKS);
  // The fan kicks in just as the speaker stops. A high score alone should
  // neither keep the mic open nor tell automatic volume to raise the noise.
  for (int i = 1; i <= MIC_GATE_HOLD_BLOCKS; i++) {
    mic_gate_update(&g, raw, (MicBands){48e6, 240000, 32e6}, 480, 2, 0.95f, 2, 65, 26, 0);
    assert(!g.speech && g.hold == MIC_GATE_HOLD_BLOCKS - i);
  }

  // After a speaker cue, reject a brief low-frequency transient that
  // registers as speech. Quiet, sustained speech can still open the gate.
  mic_gate_update(&g, raw, raw, 480, 2, 1, 2, 65, 26, 1);
  for (int i = 1; i <= 4; i++) {
    mic_gate_update(&g, raw, (MicBands){220e6, 6e6, 170e6}, 480, 2, 0.96f, 2, 65, 26, 0);
    assert(g.speech == (i == 4));
  }
}

static void bands(void) {
  const int rates[] = {8000, 16000, 44100, 48000};
  for (size_t r = 0; r < sizeof(rates) / sizeof(*rates); r++) {
    const int rate = rates[r];
    const int n = rate / 100;
    for (int hz = 100; hz <= 2000; hz *= 20) {
      MicGate g;
      mic_gate_init(&g, (float)rate);
      float x[480];
      for (int i = 0; i < n; i++) x[i] = sinf(6.28318530718f * hz * i / rate);
      for (int block = 0; block < 10; block++) {
        const MicBands raw = mic_gate_bands(&g, x, n, 0);
        const MicBands cleaned = mic_gate_bands(&g, x, n, 1);
        assert(raw.all == cleaned.all && raw.upper == cleaned.upper);
        if (block < 5) continue;
        if (hz == 100) {
          assert(raw.upper < raw.all * 0.001 && cleaned.voice < raw.all * 0.07);
        } else {
          assert(raw.upper > raw.all * 0.9 && cleaned.voice > raw.all * 0.9);
        }
      }
    }
  }
}

static void joining(void) {
  for (int delay = 1; delay <= 3; delay++) {
    MicGate g;
    mic_gate_init(&g, 16000);
    float x[160];
    for (int block = 0; block < 220; block++) {
      // Even if the detector is certain the chime is speech, it mustn't
      // open the gate. First two speech blocks after the echo tail confirm it.
      for (int i = 0; i < 160; i++) x[i] = 1000 + block;
      const double energy = mic_gate_energy(x, 160);
      update(&g, energy, energy, 0.9 * energy, 160, delay, 1, 2, 65, 26, block < 72);
      if (delay == 1) {
        int active = mic_gate_call(&g, x, 160, 0);
        assert(active == (block < 200));
      } else {
        mic_gate_apply(&g, x, 160);
      }
      if (block < 73) assert(x[159] == 0);
      if (block == 73) assert(x[159] > 1000);
      if (block > 75) assert(fabsf(x[159] - (1000 + block)) < 0.1f);
    }
  }
  // With no speech the call gate stays silent for the full settling
  // period, then returns smoothly to Apple's processing without a delay.
  MicGate g;
  mic_gate_init(&g, 48000);
  float x[480], last = 0;
  for (int block = 0; block < 204; block++) {
    for (int i = 0; i < 480; i++) x[i] = 1;
    update(&g, 480, 480, 1, 480, 1, 0.01f, 2, 65, 26, 0);
    assert(mic_gate_call(&g, x, 480, 0) == (block != 203));
    for (int i = 0; i < 480; i++) {
      if (block < 200) assert(x[i] == 0);
      assert(x[i] >= last && x[i] - last < 0.001f);
      last = x[i];
    }
  }
  assert(last > 0.9999f);

  // Don't fade up loud noise just because the clock ran out. Once speech starts,
  // a fluctuating noise score mustn't interrupt the handoff to Apple's processing.
  mic_gate_init(&g, 48000);
  for (int block = 0; block < 264; block++) {
    for (int i = 0; i < 480; i++) x[i] = 1000;
    update(&g, 480e6, 480e6, 1, 480, 1, 0, 2, 65, 26, 0);
    const int isolated = block == 210 || block == 215;
    const int clear = block >= 256 && block <= 260;
    assert(mic_gate_call(&g, x, 480, !isolated && !clear) == (block != 263));
    if (block < 260) assert(x[479] == 0);
  }
  assert(x[479] > 999.9f);
}

static void narrowband(void) {
  MicGate g;
  // The declicker's output can trigger the same false positive at full bandwidth.
  mic_gate_init(&g, 48000);
  for (int block = 0; block < 10; block++) {
    update(&g, 48000000, 21000000, 12000000, 480, 2, 0.997f, 3, 100, 40, 0);
    assert(!g.hold);
  }
  mic_gate_init(&g, 8000);
  // A fan can get a very high speech score when an 8 kHz mic first starts.
  // Its level stays steady and most of its energy is near the bottom of the voice band.
  for (int block = 0; block < 7; block++) {
    update(&g, 800000, 400000, 260000, 80, 2, 0.997f, 2, 30, 12, 0);
    assert(!g.hold);
  }
  // An onset with the same score and spectral balance but a clear rise in volume.
  update(&g, 4000000, 400000, 260000, 80, 2, 0.997f, 2, 30, 12, 0);
  assert(g.hold == MIC_GATE_HOLD_BLOCKS);

  // Hiss that starts just as playback finishes mustn't open the gate, even on Light.
  mic_gate_init(&g, 8000);
  for (int block = 0; block < 90; block++) {
    update(&g, 800000, 400000, 360000, 80, 2, 0.45f, 1, 30, 12, block < 76);
    assert(!g.hold);
  }
  for (int block = 0; block < 2; block++) {
    update(&g, 800000, 400000, 360000, 80, 2, 0.95f, 1, 30, 12, 0);
  }
  assert(g.hold == MIC_GATE_HOLD_BLOCKS);

  // A word already in progress when the mic opens needs no rise in volume.
  mic_gate_init(&g, 8000);
  for (int block = 0; block < 5; block++) {
    update(&g, 800000, 400000, 360000, 80, 2, 0.997f, 2, 30, 12, 0);
  }
  assert(g.hold == MIC_GATE_HOLD_BLOCKS);
}

// Check the level and the unwanted frequencies after a round trip through
// 48 kHz. A one-second tone gives an integral number of cycles.
static void tone(int rate, int hz) {
  const int block = rate / 100;
  const double angle = 2 * 3.14159265358979323846 * hz / rate;
  MicResampler to48, from48;
  mic_resample_init(&to48, block, 480);
  mic_resample_init(&from48, 480, block);
  double a = 0, b = 0, sum = 0;
  float x[960], frame[480];
  for (int start = -block; start < rate; start += block) {
    for (int i = 0; i < block; i++) x[i] = (float)cos(angle * (start + i));
    mic_resample(&to48, x, block, frame, 480);
    mic_resample(&from48, frame, 480, x, block);
    if (start < 0) continue; // prime the history
    for (int i = 0; i < block; i++) {
      a += x[i] * cos(angle * (start + i));
      b += x[i] * sin(angle * (start + i));
      sum += (double)x[i] * x[i];
    }
  }
  const double power = 2 * sum / rate;
  const double wanted = 4 * (a * a + b * b) / rate / rate;
  if (hz > 24000) {
    assert(power < 1e-5); // reject instead of folding into the audible range
  } else {
    assert(wanted > 0.95 && wanted < 1.05);
    assert(power - wanted < 1e-6);
  }
}

int main(void) {
  volume(80);
  volume(160);
  volume(441);
  volume(480);
  volume(960);
  handoff();
  gate();
  bands();
  background();
  joining();
  narrowband();
  tone(8000, 1000);
  tone(12000, 2000);
  tone(16000, 3500);
  tone(24000, 4300);
  tone(32000, 7700);
  tone(44100, 3500);
  tone(96000, 5800);
  tone(96000, 35000);
  puts("Microphone gate and sample rates OK");
  return 0;
}
