// ignore_for_file: experimental_member_use
import 'package:destinova/audio_mode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

void main() {
  test('Android game mode uses the media stream without claiming focus', () {
    expect(gameAndroidSession.manageAudioFocus, isFalse);
    expect(gameAndroidSession.audioMode, AndroidAudioMode.normal);
    expect(gameAndroidSession.usageType, AndroidAudioAttributesUsageType.media);
    expect(gameAndroidSession.streamType, AndroidAudioStreamType.music);
  });
  test(
    'iPhone keeps mixing enabled on speaker, headphones and Bluetooth mic',
    () {
      for (final config in [
        callAppleSession,
        gameAppleSession,
        gameAppleHeadsetMicSession,
      ]) {
        expect(
          config.categoryOptions,
          contains(AppleAudioCategoryOption.mixWithOthers),
        );
        expect(config.category, AppleAudioCategory.playAndRecord);
      }
      expect(gameAppleSession.mode, AppleAudioMode.default_);
      expect(
        gameAppleHeadsetMicSession.categoryOptions,
        contains(AppleAudioCategoryOption.allowBluetooth),
      );
    },
  );
}
