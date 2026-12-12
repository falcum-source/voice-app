#include "voice_plugins.h"

// The plugins' own headers first, unchanged: the generated list below includes them again, and their include guards
// leave them out then, so the renaming below only touches the calls in that list.
#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>
#include <livekit_client/live_kit_plugin.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
FlutterDesktopPluginRegistrarRef g_webrtc = nullptr;
FlutterDesktopPluginRegistrarRef g_livekit = nullptr;
bool g_loaded = false;
}  // namespace

// The voice plugins' registrars are only kept here; Load registers the plugins with them.
static void KeepWebRtcRegistrar(FlutterDesktopPluginRegistrarRef registrar) { g_webrtc = registrar; }
static void KeepLiveKitRegistrar(FlutterDesktopPluginRegistrarRef registrar) { g_livekit = registrar; }

// Flutter's generated list of plugins (so a plugin added later is registered here too), with the two voice plugins'
// registration swapped for keeping their registrars.
#define RegisterPlugins RegisterPluginsWithoutVoice
#define FlutterWebRTCPluginRegisterWithRegistrar KeepWebRtcRegistrar
#define LiveKitPluginRegisterWithRegistrar KeepLiveKitRegistrar
void RegisterPluginsWithoutVoice(flutter::PluginRegistry* registry);
#include "flutter/generated_plugin_registrant.cc"
#undef RegisterPlugins
#undef FlutterWebRTCPluginRegisterWithRegistrar
#undef LiveKitPluginRegisterWithRegistrar

namespace voice_plugins {

void RegisterOthers(flutter::PluginRegistry* registry) { RegisterPluginsWithoutVoice(registry); }

void Load() {
  if (g_loaded) return;
  g_loaded = true;
  // As RegisterPlugins would have, in the same order (flutter_webrtc first: livekit_client builds on it).
  if (g_webrtc) FlutterWebRTCPluginRegisterWithRegistrar(g_webrtc);
  if (g_livekit) LiveKitPluginRegisterWithRegistrar(g_livekit);
}

bool Loaded() { return g_loaded; }

}  // namespace voice_plugins
