// DeepFilterNet's models for the noise removal in the Windows and Android apps (Settings → Voice & audio: Standard
// and Test), fetched from the site the first time they're needed; the website and the iPhone app need none.
export 'noise_models_io.dart' if (dart.library.js_interop) 'noise_models_web.dart';
