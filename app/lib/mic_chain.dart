// The apps' microphone sound chain (boost, equaliser, automatic volume, compressor, limiter): native/mic_chain.h in the
// Windows and iPhone apps, MicChain.java in the Android app. The website's copy runs in its noise filter instead
// (web/noise/voice-worklet.js, set through noise_filter_web.dart).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'mic_level_stub.dart' if (dart.library.ffi) 'mic_level_io.dart';
import 'voice.dart' show MicProcessing;

const _mic = MethodChannel('destinova/mic');

// The Windows processor is retained for the app's lifetime. Its attachment
// is refreshed separately by setAppMicCleanup and settleMic on each join.
MicProcessing? _appliedChain;
int _chainRevision = 0;

/// Sends [processing]'s sound chain settings to the app's voice engine; they apply straight away, also mid-call.
Future<void> setMicChain(MicProcessing processing) async {
  if (kIsWeb) return;
  if (defaultTargetPlatform != TargetPlatform.windows &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return;
  }
  try {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    if (windows && identical(processing, _appliedChain)) return;
    final revision = ++_chainRevision;
    if (windows) _appliedChain = null;
    final attached = await _mic.invokeMethod<bool>('chain', processing.chain);
    if (windows && attached == true && revision == _chainRevision) _appliedChain = processing;
  } catch (error) {
    debugPrint('Mic sound chain: $error');
  }
}

/// Windows and Android: for the microphone's next 2 seconds, while the voice engine's noise suppression and echo
/// cancelling learn the room (the microphone stays on so they do learn), the app's own noise suppression keeps the hiss
/// out (native/mic_cleanup.h; its gate starts closed). With that off, Windows cleans it with RNNoise and a voice gate
/// instead, so you can talk straight away without the hiss, and Android sends silence then fades in.
/// False where the app's own sound chain isn't there or not running yet: then the caller silences the track instead.
Future<bool> settleMic() async {
  if (kIsWeb || (defaultTargetPlatform != TargetPlatform.windows && defaultTargetPlatform != TargetPlatform.android)) {
    return false;
  }
  try {
    return await _mic.invokeMethod<bool>('settle') ?? false;
  } catch (error) {
    debugPrint('Mic settle: $error');
    return false;
  }
}

/// Windows: how long ago (ms) the sound you send was last loud enough to count as talking, -1 if not yet; read
/// straight from the sound (native mic_chain_windows.cpp), so your own green ring needn't wait for WebRTC's stats.
/// Null elsewhere, or when the app's sound chain isn't getting the microphone's sound (then the stats are used).
Future<int?> micLoudAgo() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;
  try {
    // -2 means no fresh audio. A missing symbol alone needs the legacy channel.
    final direct = readMicLevel?.call();
    if (direct != null) return direct == -2 ? null : direct;
    final map = await _mic.invokeMapMethod<String, Object?>('loudness');
    final heard = (map?['heardAgo'] as num?)?.toInt();
    final loud = (map?['loudAgo'] as num?)?.toInt();
    if (heard == null || loud == null || heard < 0 || heard > 300) return null;
    return loud;
  } catch (error) {
    return null;
  }
}

bool get _phoneApp =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// Phones: starts (or stops) mixing your shared screen's sound into the microphone's stream (ScreenSound.java on
/// Android 10 and newer, ScreenSoundMixer in MicCleanup.m on the iPhone). True if it's going.
Future<bool> setScreenSound(bool on) async {
  if (!_phoneApp) return false;
  try {
    return await _mic.invokeMethod<bool>('screenSound', on) ?? false;
  } catch (error) {
    debugPrint('Screen sound: $error');
    return false;
  }
}

/// Protect the screen mix if WebRTC stops delivering the playback reference.
Future<void> setScreenSpeaker(bool active) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
  try {
    await _mic.invokeMethod<void>('screenSpeaker', active);
  } catch (error) {
    debugPrint('Screen speaker: $error');
  }
}

/// iPhone, for the performance report: how taking the call's own voices out of your shared screen's sound went since
/// the last call (native/screen_echo.h). Null while the screen's sound isn't shared, and elsewhere.
Future<String?> iphoneScreenEchoStatus() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
  try {
    return await _mic.invokeMethod<String>('screenEcho');
  } catch (error) {
    return null;
  }
}

/// Phones: whether your voice goes out in the microphone's stream; false silences it while the stream stays on to
/// carry your shared screen's sound.
Future<void> setVoiceGoesOut(bool on) async {
  if (!_phoneApp) return;
  try {
    await _mic.invokeMethod<void>('voice', on);
  } catch (error) {
    debugPrint('Voice: $error');
  }
}
