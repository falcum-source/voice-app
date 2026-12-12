#ifndef RUNNER_VOICE_PLUGINS_H_
#define RUNNER_VOICE_PLUGINS_H_

#include <flutter/plugin_registry.h>

// The voice plugins (flutter_webrtc and livekit_client, and with them libwebrtc.dll: its threads, audio devices and
// memory) start only when the app first needs voice (lib/voice_library.dart: joining a call, the device lists in
// Settings, the screen picker), not when the app opens. Both are loaded late already (/DELAYLOAD in CMakeLists.txt),
// so until Load is called none of their code, or WebRTC's, is in the app.
namespace voice_plugins {

// Every plugin but the voice ones, in place of RegisterPlugins; keeps their registrars for Load.
void RegisterOthers(flutter::PluginRegistry* registry);

// Starts the voice plugins (once; later calls do nothing). On the main thread.
void Load();

// Whether Load has run: nothing may call into the voice plugins before (it would load them).
bool Loaded();

}  // namespace voice_plugins

#endif  // RUNNER_VOICE_PLUGINS_H_
