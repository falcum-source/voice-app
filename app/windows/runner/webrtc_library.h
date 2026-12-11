#ifndef RUNNER_WEBRTC_LIBRARY_H_
#define RUNNER_WEBRTC_LIBRARY_H_

// A test app can carry trial WebRTC libraries next to the usual one, to compare them on the same computer (build.yml's
// "webrtc_trial" input puts them in webrtc-trial\libwebrtc.dll, webrtc-trial-2\libwebrtc.dll, ...). Settings →
// Performance picks one; it's used from the next start.
//
// How: the two plugins that use the library (flutter_webrtc and livekit_client, which uses flutter_webrtc) are loaded
// late (/DELAYLOAD in CMakeLists.txt), when RegisterPlugins first calls them. Before that, PickWebRtcLibrary loads the
// trial libwebrtc.dll if it's chosen; Windows then gives the plugin that one, as a library of that name is already
// loaded. Without the trial library, or when it isn't chosen, nothing changes: the plugin loads libwebrtc.dll from the
// app's folder as before.
//
// The choice is kept in webrtc-library.txt in the app's folder: "usual", "trial", "trial-2", ... A start with a trial
// library writes it with "-starting" after it, and the app writes the choice back once it's up (lib/webrtc_library_io.dart); if the app
// doesn't get that far, the next start takes the usual library again, so a trial library that breaks the app can't
// keep it from starting.
//
// What it did goes to the app in the DESTINOVA_WEBRTC environment variable: "usual", the trial's choice ("trial",
// "trial-2", ...) or "usual-fallback" (the trial library was chosen but the last start with it didn't finish, or it wouldn't load).

// Call first thing in wWinMain, before anything loads the plugins.
void PickWebRtcLibrary();

// This copy won't be the app after all (it hands over to the one that's open, or opens itself again as
// administrator): false takes back the "-starting" it wrote, so the next start doesn't take it for a start that
// failed. True writes it again (it carries on as the app after all). Nothing without a trial library.
void SetWebRtcLibraryStarting(bool starting);

#endif  // RUNNER_WEBRTC_LIBRARY_H_
