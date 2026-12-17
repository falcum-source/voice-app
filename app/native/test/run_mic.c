// From app/native: cc -std=c99 -O2 test/run_mic.c -lm -o /tmp/run_mic && /tmp/run_mic
// The same gate and sample rate conversion run on Android, Windows and iOS.
#include <assert.h>
#include <math.h>
#include <stdio.h>

#include "../mic_chain.h"
#include "../mic_gate.h"
#include "../mic_auto_level.h"
#include "../mic_resample.h"

static void playback(int n) {
  // HFP playback boosts quiet calls by 6 dB. A peak in either ear must
  // stay below the ceiling without a gain step on the other channel.
  const float from = 2, ceiling = 29000, to = ceiling / 32000;
  float left[960], right[960];
  for (int i = 0; i < n; i++) left[i] = right[i] = 2200;
  left[n - 2] = 32000;
  right[n / 4] = -24000;
  float step = audio_peak_step(left, n, from, to, (to - from) / n, ceiling, 0);
  step = audio_peak_step(right, n, from, to, step, ceiling, 0);
  assert(from + step > 1.95f);
  for (int i = 0; i < n; i++) {
    const float gain = fmaxf(to, from + step * (i + 1));
    assert(fabsf(gain * left[i]) <= ceiling + 0.01f);
    assert(fabsf(gain * right[i]) <= ceiling + 0.01f);
  }
  right[0] = -32000;
  step = audio_peak_step(right, n, from, to, step, ceiling, 0);
  assert(fabsf(from + step - to) < 1e-6f);
}

static void volume(int n) {
  playback(n);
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
  // A quiet voice suddenly gets louder. Even a peak before the middle
  // of the block must not carry the full boost into the final limiter.
  for (int manual = 1; manual <= 2; manual++) {
    settings.boost = (float)manual;
    settings.maxDb = 15;
    for (int pos = 0; pos < 8; pos++) {
      const int at = pos * n / 8;
      mic_auto_level_reset(&level);
      for (int block = 0; block < 20; block++) {
        for (int i = 0; i < n; i++) x[i] = 200;
        mic_auto_level_process(&level, &settings, 1, x, n);
      }
      assert(level.gainDb >= 14);
      for (int i = 0; i < n; i++) x[i] = 200;
      x[at] = -11000.0f / manual;
      x[n - 1] = 24000.0f / manual;
      mic_auto_level_process(&level, &settings, 1, x, n);
      for (int i = 0; i < n; i++) assert(fabsf(x[i]) * manual < 0.851f * 32768);
      assert(x[at] * manual < -11000 && x[n - 1] * manual >= 24000);
      assert(level.gainDb > 0 && level.gainDb < 1.4f);
    }
  }
  // The target includes manual boost. Don't double it, turn up an already
  // normal microphone, or apply any correction while the switch is off.
  mic_auto_level_reset(&level);
  settings.boost = 2;
  settings.maxDb = 12;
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

  // A fan with air noise can leave more treble and a high speech score
  // even when most of the high frequencies have been filtered away.
  mic_gate_init(&g, 48000);
  for (int i = 0; i < 60; i++) {
    const MicBands fan = {480e6, 84e6, 0};
    mic_gate_update(&g, fan, (MicBands){370e6, 12e6, 227e6}, 480, 2, 0.995f, 2, 65, 26, 0);
    assert(!g.hold && !g.speech);
  }
}

static void quietWordAfterFan(void) {
  const int blocks[] = {80, 160, 480};
  for (int j = 0; j < 3; j++) {
    const int n = blocks[j];
    MicGate g;
    mic_gate_init(&g, n * 100);
    const double level = n * 1e6;
    const MicBands fan = {level, level * 0.2, 0};
    const MicBands hiss = {level, level * 0.8, 0};
    const MicBands word = {level * 0.1, level * 0.012, level * 0.066};
    const MicBands hum = {level * 0.1, level * 0.001, level * 0.066};
    for (int k = 0; k < 40; k++) {
      mic_gate_update(&g, hiss, word, n, 2, 0.82f, 2, 65, 26, 0);
      assert(!g.hold);
    }
    for (int k = 0; k < 40; k++) {
      mic_gate_update(&g, fan, hum, n, 2, 0.82f, 2, 65, 26, 0);
      assert(!g.hold);
    }
    // One residual frame is insufficient. A sustained quiet syllable
    // with the same overall power as the hum should get through.
    mic_gate_update(&g, fan, word, n, 2, 0.82f, 2, 65, 26, 0);
    assert(!g.hold);
    mic_gate_update(&g, fan, hum, n, 2, 0.1f, 2, 65, 26, 0);
    for (int k = 1; k <= 3; k++) {
      mic_gate_update(&g, fan, word, n, 2, 0.82f, 2, 65, 26, 0);
      assert(g.speech == (k == 3));
    }

    // On a warm headset the detector can still give a 125 Hz motor a
    // speech score near 1 when the filter abruptly removes the tone.
    // A single frame of harmonics in the residue isn't a new word.
    mic_gate_init(&g, n * 100);
    const MicBands motor = {level, level * 0.022, 0};
    const MicBands tone = {level * 0.68, level * 0.006, level * 0.49};
    const MicBands tail = {level * 0.022, level * 0.003, level * 0.028};
    for (int k = 0; k < 40; k++) {
      mic_gate_update(&g, motor, tone, n, 2, 0.99f, 2, 65, 26, 0);
      assert(!g.hold);
    }
    mic_gate_update(&g, motor, tail, n, 2, 0.97f, 2, 65, 26, 0);
    assert(!g.hold);
    for (int k = 1; k <= 2; k++) {
      mic_gate_update(&g, fan, word, n, 2, 0.82f, 2, 65, 26, 0);
      assert(g.speech == (k == 2));
    }
  }
}

static void startupNoise(void) {
  MicGate g;
  // Headset hiss can look voiced while the denoiser is warming up. A
  // confident onset should still reach the listener in the first 100 ms.
  mic_gate_init(&g, 16000);
  const MicBands hiss = {160e6, 140e6, 0};
  for (int i = 0; i < 7; i++) {
    mic_gate_update(&g, hiss, (MicBands){96e6, 84e6, 56e6}, 160, 2, 0.97f, 2, 65, 26, 0);
    assert(!g.hold);
  }
  mic_gate_update(&g, hiss, (MicBands){96e6, 84e6, 56e6}, 160, 2, 0.999f, 2, 65, 26, 0);
  assert(g.speech);

  // A noisy burst can arrive after the initial guard. Keep a weakly
  // detected hiss closed, but accept speech with similar high frequencies.
  for (int kind = 0; kind < 3; kind++) {
    mic_gate_init(&g, 24000);
    const MicBands input = {160e6, 100e6, 0};
    const MicBands filtered = {24e6, 17e6, kind == 1 ? 23e6 : 22e6};
    for (int i = 0; i < 30; i++) {
      const float confidence = i < 27 ? 0 : kind == 2 ? 0.75f : 0.55f;
      mic_gate_update(&g, input, filtered, 240, 2, confidence, 2, 65, 26, 0);
    }
    assert(g.speech == (kind != 0));
  }

  // The upper harmonics of a quiet word survive at the input, even when
  // the headset filter leaves too little treble to qualify on its own.
  mic_gate_init(&g, 8000);
  for (int i = 0; i < 30; i++) {
    mic_gate_update(&g, (MicBands){2e6, 400000, 0}, (MicBands){1e6, 25000, 640000},
                    80, 2, i < 27 ? 0 : 0.995f, 2, 65, 26, 0);
    assert(g.speech == (i == 29));
  }

  // Quiet, rising syllables can also lose treble at full bandwidth.
  // With two confident readings, let the first cleaned block through.
  for (int n = 80; n <= 480; n += 80) {
    mic_gate_init(&g, n * 100);
    for (int i = 0; i < 14; i++) {
      const MicBands source = {i < 13 ? 10e6 : 16e6, 2e6, 0};
      const MicBands word = {5e6, 150000, 2.8e6};
      mic_gate_update(&g, source, word, n, 2, i >= 12 ? 0.995f : 0, 2, 65, 26, 0);
      assert(g.speech == (i == 13));
    }
  }

  // A fan with a strong second harmonic can fool the detector for several
  // seconds. A low vowel the filter largely preserved should still get through.
  mic_gate_init(&g, 16000);
  const MicBands fan = {160e6, 24e6, 0}, low = {40e6, 480000, 34e6};
  for (int i = 0; i < 240; i++) {
    const MicBands tone = i < 120 ? low : (MicBands){18e6, 900000, 14e6};
    mic_gate_update(&g, fan, tone, 160, 2, 0.99f, 2, 65, 26, 0);
    assert(!g.hold);
  }
  for (int i = 1; i <= 2; i++) {
    mic_gate_update(&g, (MicBands){600e6, 30e6, 0}, (MicBands){130e6, 2e6, 98e6},
                    160, 2, 0.99f, 2, 65, 26, 0);
    assert(g.speech == (i == 2));
  }

  // A filtered motor starts 110 ms in. Its second harmonic makes the
  // detector very confident. A low voice with the same narrow spectrum
  // but much more energy below 200 Hz still gets through on Normal.
  for (int strength = 2; strength <= 3; strength++) {
    mic_gate_init(&g, 16000);
    for (int i = 0; i < 32; i++) {
      const MicBands input = i < 11 ? (MicBands){1e5, 80000, 0} : (MicBands){160e6, 1.8e6, 0};
      const float confidence = i < 13 ? 0 : i < 15 ? 0.96f : 0.995f;
      mic_gate_update(&g, input, (MicBands){147e6, 1.5e6, 91e6}, 160, 2, confidence, strength, 65, 26, 0);
      assert(!g.hold);
    }
  }
  mic_gate_init(&g, 16000);
  for (int i = 0; i < 22; i++) {
    const double energy = i < 16 ? 1e5 : 160e6;
    mic_gate_update(&g, (MicBands){energy, 0.011 * energy, 0}, (MicBands){147e6, 1.5e6, 66e6},
                    160, 2, i < 20 ? 0 : 0.995f, 2, 65, 26, 0);
  }
  assert(g.speech);

  // When the loaded model takes over, the first block can have more
  // high-frequency energy. The signal at the microphone hasn't changed.
  mic_gate_init(&g, 8000);
  for (int i = 0; i <= MIC_GATE_RELEARN_BLOCKS; i++) {
    const int switching = i == MIC_GATE_RELEARN_BLOCKS;
    const MicBands filtered = switching ? (MicBands){85e6, 2.7e6, 37e6} : (MicBands){30e6, 240000, 24e6};
    mic_gate_update(&g, (MicBands){80e6, 320000, 0}, filtered, 80, switching ? 3 : 2, 0.985f, 2, 65, 26, 0);
    assert(!g.hold);
  }

  // A tap has already faded at the microphone by the time the detector
  // hears it. A word with the same score and a steady level opens normally.
  for (int tap = 0; tap < 2; tap++) {
    mic_gate_init(&g, 16000);
    for (int i = 0; i < 32; i++) {
      const double energy = tap && i == 31 ? 20e6 : 160e6;
      mic_gate_update(&g, (MicBands){energy, energy * 0.3, 0},
                      (MicBands){70e6, 10e6, 56e6}, 160, 2, i >= 30 ? 0.77f : 0, 2, 65, 26, 0);
    }
    assert(g.speech == !tap);
  }

  // A tap can survive the filter with all its upper harmonics. A similar
  // loud vowel or another normal syllable must still be able to open.
  for (int vowel = 0; vowel < 2; vowel++) {
    mic_gate_init(&g, 16000);
    for (int i = 0; i < 32; i++) {
      const double energy = i >= 28 && i < 31 ? 160e6 : 16e6;
      mic_gate_update(&g, (MicBands){energy, 0.2 * energy, 0},
                      (MicBands){140e6, 25e6, vowel ? 133e6 : 129e6},
                      160, 2, i >= 30 ? 0.75f : 0, 2, 65, 26, 0);
    }
    assert(g.speech == vowel);
    mic_gate_update(&g, (MicBands){160e6, 32e6, 0}, (MicBands){140e6, 25e6, 105e6},
                    160, 2, 0.95f, 2, 65, 26, 0);
    assert(g.speech);
  }

  // A falling knock can briefly have a high speech score. Require it to
  // last, but don't impose the same wait on a rising or sustained word.
  for (int falling = 0; falling < 2; falling++) {
    mic_gate_init(&g, 48000);
    for (int i = 0; i < 32; i++) {
      const double energy = falling && i == 31 ? 20e6 : 80e6;
      mic_gate_update(&g, (MicBands){energy, 0.1 * energy, 0}, (MicBands){40e6, 5e6, 33e6},
                      480, 2, i >= 30 ? 0.96f : 0, 2, 65, 26, 0);
    }
    assert(g.speech == !falling);
  }
}

static void fallback(void) {
  MicGate g;
  const MicBands voice = {160e6, 48e6, 140e6};
  const MicBands fan = {160e6, 1e6, 140e6};
  const MicBands hiss = {1e6, 900000, 0};
  mic_gate_init(&g, 16000);
  for (int i = 0; i < 40; i++) mic_gate_update(&g, hiss, hiss, 160, 3, 0, 2, 65, 26, 0);
  mic_gate_fallback(&g);
  // Two frames from the old pass, then a motor which RNNoise hasn't
  // heard before. Even a high speech score can't open on either.
  for (int i = 0; i < 12; i++) {
    const MicBands raw = i < 4 ? hiss : fan;
    mic_gate_update(&g, raw, i < 2 ? voice : raw, 160, 2, 0.999f, 2, 65, 26, 0);
    assert(!g.hold && !g.speech);
  }
  // The next clear word doesn't need to wait out the transition.
  for (int i = 0; i < 2; i++) mic_gate_update(&g, voice, voice, 160, 2, 0.999f, 2, 65, 26, 0);
  assert(g.hold && g.speech && !g.fallback);
  mic_gate_fallback(&g);
  assert(!g.fallback && g.speech);
  // Don't clip the trailing ramp of the word either.
  g.gain = 0.1f;
  g.hold = 0;
  mic_gate_fallback(&g);
  assert(!g.fallback);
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

static void idle(void) {
  MicGate g;
  mic_gate_init(&g, 48000);
  g.frames = 201;
  g.hold = 10;
  g.gain = 1;
  // Never mistake a quiet microphone for a device sending exact zeros.
  for (int i = 0; i < 300; i++) assert(!mic_gate_idle(&g, i % 45 ? 0 : 1e-12));
  assert(g.frames == 201 && g.gain == 1);
  assert(!mic_gate_idle(&g, 1));
  for (int i = 0; i < 50; i++) assert(!mic_gate_idle(&g, 0));
  for (int i = 0; i < 500; i++) assert(mic_gate_idle(&g, 0));
  assert(!g.hold && !g.gain && !g.frames);
  assert(!mic_gate_idle(&g, 1e-12));
  for (int i = 0; i < 5; i++) {
    update(&g, 480e6, 480e6, 420e6, 480, 2, 1, 2, 65, 26, 0);
  }
  assert(g.speech);

  // The filters should decay to digital silence even on a processor that
  // computes subnormals. Leave the thread's floating point mode alone.
  MicFilter state = mic_filter_make(1, 120, 48000);
  mic_filter_run(&state, 32767);
  for (int i = 0; i < 48000; i++) mic_filter_run(&state, 0);
  assert(!state.y1 && !state.y2);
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

  // Even a motor that survives denoising mustn't fade in at the two-second
  // handoff. A first word after the two seconds still opens immediately.
  mic_gate_init(&g, 48000);
  const MicBands motor = {480e6, 48e6, 0};
  for (int block = 0; block < 250; block++) {
    for (int i = 0; i < 480; i++) x[i] = 500;
    mic_gate_update(&g, motor, (MicBands){120e6, 1e6, 96e6}, 480, 2, 0.99f, 2, 65, 26, 0);
    assert(mic_gate_call(&g, x, 480, 0));
    assert(x[479] == 0);
  }
  for (int i = 0; i < 480; i++) x[i] = 1000;
  mic_gate_update(&g, motor, (MicBands){480e6, 60e6, 432e6}, 480, 2, 1, 2, 65, 26, 0);
  mic_gate_call(&g, x, 480, 0);
  assert(x[479] > 950);
}

static void narrowband(void) {
  MicGate g;
  // Three very confident readings on a quiet Bluetooth syllable are
  // enough even if the score never reaches 99% during startup.
  mic_gate_init(&g, 8000);
  for (int i = 0; i < 8; i++) {
    update(&g, 800000, 400000, 320000, 80, 2, i < 5 ? 0 : 0.96f, 2, 30, 12, 0);
    assert(g.speech == (i == 7));
  }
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
  idle();
  background();
  quietWordAfterFan();
  startupNoise();
  fallback();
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
