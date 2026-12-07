// The microphone clean-up (native/voice_clean) plugged into the voice engine's own processing, so it works on the
// sound after echo cancellation and before it's sent. Dart turns it on and sets it over the "destinova/voice_clean"
// channel (lib/voice_clean.dart).
#ifndef RUNNER_VOICE_CLEAN_WINDOWS_H_
#define RUNNER_VOICE_CLEAN_WINDOWS_H_

#include <flutter/binary_messenger.h>

namespace voice_clean {

void Register(flutter::BinaryMessenger* messenger);
void Unregister();

}  // namespace voice_clean

#endif  // RUNNER_VOICE_CLEAN_WINDOWS_H_
