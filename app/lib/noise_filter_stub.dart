import 'package:livekit_client/livekit_client.dart';

void prepareNoiseFilter() {}

/// A new clean-up for the microphone, at [strength] (0 off, 1 light, 2 normal, 3 strong), followed by the sound [chain]
/// (MicProcessing.chain); null where there's none (outside the browser).
NoiseFilter? newNoiseFilter({required int strength, required Map<String, Object> chain}) => null;

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
  void joining(Future<bool> chime);
  bool get guardsStart;
  abstract void Function()? onMicEnded;

  /// Changes the strength and the sound chain straight away, while the microphone keeps going.
  void set({required int strength, required Map<String, Object> chain});
}
