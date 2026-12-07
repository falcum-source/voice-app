import 'package:livekit_client/livekit_client.dart';

/// A new clean-up for the microphone, at [strength] (0 off, 1 light, 2 normal, 3 strong) with the input [volume] (1 is
/// as it comes); null where there's none (outside the browser).
NoiseFilter? newNoiseFilter({required int strength, required double volume}) => null;

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
  /// Changes the strength and input volume straight away, while the microphone keeps going.
  void set({required int strength, required double volume});
}
