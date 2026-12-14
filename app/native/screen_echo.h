// Takes the call's own sound out of a shared screen's sound (iPhone).
//
// iOS hands the screen extension everything the phone plays, and that includes the voices Destinova itself plays. Sent
// on with the screen's sound, everyone watching heard themselves (and each other twice), a moment late. iOS has no way
// to leave one app out, so the app takes its own sound out again: it knows exactly what it played.
//
//  1. What the call plays is kept (screen_echo_played, from the voice engine just before it's played).
//  2. Where that sits in the phone's sound isn't known: iOS hands it over some tenths of a second later. Both are
//     compared at 4 kHz (300 Hz to 1.4 kHz, where voices are) over the last second, for every delay up to 1.5 s, a
//     few delays per block so it costs little. A delay that clearly stands out, or that comes out on top twice in a
//     row, is taken.
//  3. At that delay a filter (256 taps around it, 5 ms) learns how the played sound comes back (its level, and what
//     iOS's resampling does to it) and takes it away: normalised LMS. Its steps start as large as the share of the
//     phone's sound that is the call (so a loud game isn't disturbed), and get smaller as it settles.
//  4. When delivery falls behind, check for one missing packet against the learned voice path.
//     If the timing and audio agree, move the reference forward without discarding the learned filter.
//     Otherwise, if taking the filter's guess away leaves more sound than before (iOS dropped a piece, or the
//     sound moved to other headphones, and the delay changed), it lets go and looks again.
//  5. What the filter can't take out is turned down (residual echo suppression): in each 10 ms piece where its guess
//     of the call's sound is large next to what's left, the phone's sound is turned down, down to -50 dB when it's
//     nearly all the call's (a game about as loud as the voices dips about 7 dB while someone talks).
//  6. Until the filter has a delay and has learned for half a second, the phone's sound is turned down to -50 dB
//     while the call plays voices to limit leakage (the first seconds of sharing, and after
//     every fresh start). If it keeps looking without finding the call in the phone's sound (iOS left it out), it
//     stops turning it down: the voices aren't there.
// While nobody talks in the call, the phone's sound goes through untouched.
//
// Implementation in dfn/src/screen_echo.rs. One playback writer may run
// concurrently with one mixer. The mixer serializes clean, restart, apart
// and take_stats. Free only after both threads stop.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// Zero at the start of each broadcast. The app publishes the new count
// after this function writes to the 48000-sample stream_voice ring.
typedef struct { double phase; float last; } VoiceResampler;
uint64_t stream_voice_write(VoiceResampler *state, float *ring, uint64_t written, const float *x, int frames);

typedef struct ScreenEcho ScreenEcho;
ScreenEcho *screen_echo_new(void);
void screen_echo_free(ScreenEcho *e);
void screen_echo_played(ScreenEcho *e, const float *x, int n, int rate);
void screen_echo_clean(ScreenEcho *e, float *x, int n);
// Under the mixer lock, start at the current published count. Each mix reads
// from the 48000-float shared ring after acquiring its count, into a 10 ms mic block.
void screen_echo_start(ScreenEcho *e, uint64_t written);
void screen_echo_mix(ScreenEcho *e, const float *ring, uint64_t written, float *mic, int frames, int remoteSpeaking);
void screen_echo_restart(ScreenEcho *e);
int screen_echo_apart(const ScreenEcho *e, int calls);

/// For the performance report: what happened since the last call (from the thread that cleans, or under its lock).
typedef struct {
  int locked;          // a delay is in use
  double delayMs;      // that delay (counted from when the call handed its sound over)
  double downDb;       // how far the call's voices were brought down while it played them (0: nothing to measure)
  double turnedDown;   // share of that time the phone's sound was turned down (steps 5 and 6), 0 to 1
  double voiced;       // share of the time the call played voices, 0 to 1
  int locks, letGo;    // delays taken and let go, since sharing started
  int gaveUp;          // looked and didn't find the call's voices in the phone's sound
  int protectedBlocks; // 10 ms screen blocks skipped for a missing playback reference
} ScreenEchoStats;

ScreenEchoStats screen_echo_take_stats(ScreenEcho *e);

#ifdef ECHO_TEST
void screen_echo_test_clean(ScreenEcho *e, float *x, int n, float *gains);
#endif
#ifdef __cplusplus
}
#endif
