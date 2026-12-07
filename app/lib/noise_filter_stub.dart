import 'package:livekit_client/livekit_client.dart';

/// A new clean-up for the microphone, starting [on] or off; null where there's none (outside the browser).
NoiseFilter? newNoiseFilter({required bool on}) => null;

abstract class NoiseFilter implements TrackProcessor<AudioProcessorOptions> {
  /// Turns it on or off straight away, while the microphone keeps going.
  void setOn(bool on);
}
