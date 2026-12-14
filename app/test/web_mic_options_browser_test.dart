@TestOn('browser')
library;

import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a picked microphone keeps the clean-up settings the app asked for', () {
    const picked = WebMicOptions(deviceId: 'mic-1', noiseSuppression: false, echoCancellation: false, autoGainControl: false);
    final map = picked.toMediaConstraintsMap();
    expect(map['deviceId'], isNotNull);
    expect(map['echoCancellation'], isFalse);
    expect(map['noiseSuppression'], isFalse);
    expect(map['autoGainControl'], isFalse);
    expect(map['voiceIsolation'], isFalse);

    // Without a device the library sends them itself.
    const usual = WebMicOptions(noiseSuppression: false, echoCancellation: true, autoGainControl: false);
    final plain = usual.toMediaConstraintsMap();
    expect(plain.containsKey('optional'), isTrue);
    expect(plain.containsKey('echoCancellation'), isFalse);

    // The library restarts a track only with settings of the same class.
    final other = usual.copyWith(deviceId: 'mic-2');
    expect(other, isA<WebMicOptions>());
    expect(other.runtimeType, usual.runtimeType);
    expect(other.deviceId, 'mic-2');
    expect(other.echoCancellation, isTrue);
    expect(other.toMediaConstraintsMap()['echoCancellation'], isTrue);
  });
}
