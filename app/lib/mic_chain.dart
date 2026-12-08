// The apps' microphone sound chain (boost, equaliser, automatic volume, compressor, limiter): native/mic_chain.h in the
// Windows and iPhone apps, MicChain.java in the Android app. The website's copy runs in its noise filter instead
// (web/noise/voice-worklet.js, set through noise_filter_web.dart).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'voice.dart' show MicProcessing;

const _mic = MethodChannel('destinova/mic');

/// Sends [processing]'s sound chain settings to the app's voice engine; they apply straight away, also mid-call.
Future<void> setMicChain(MicProcessing processing) async {
  if (kIsWeb) return;
  if (defaultTargetPlatform != TargetPlatform.windows &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return;
  }
  try {
    await _mic.invokeMethod<bool>('chain', processing.chain);
  } catch (error) {
    debugPrint('Mic sound chain: $error');
  }
}
