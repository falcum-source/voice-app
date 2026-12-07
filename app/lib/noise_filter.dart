// The browser version's microphone clean-up (RNNoise and a noise gate, see web/noise/noise.js). The phone and PC apps
// use the clean-up built into their voice engine instead, so there it's null.
export 'noise_filter_stub.dart' if (dart.library.js_interop) 'noise_filter_web.dart';
