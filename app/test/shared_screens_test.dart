// The bar above your own stream: what you share, and Watch, Quality, Change and Stop.
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrack;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Track extends Fake implements VideoTrack {}

class _Voice extends VoiceController {
  @override
  final screens = [SharedScreen(id: 'me', name: 'Me', track: _Track(), isYou: true)];
  bool sharing = true;

  @override
  Future<void> setScreenShare(
    bool on, {
    String? sourceId,
    bool window = false,
    String? cameraId,
    String? label,
    ScreenQuality? quality,
    bool? withSound,
    bool fresh = false,
  }) async => sharing = on;
}

void main() {
  for (final (width, text) in [(1000.0, 1.0), (520.0, 1.0), (380.0, 1.0), (300.0, 1.0), (380.0, 1.6)]) {
    testWidgets('what you share and every button fit in a window $width wide, text ×$text', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = Size(width, 700);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
        );
      }
      final voice = _Voice();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(padding: const EdgeInsets.all(16), child: SharedScreens(voice)),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      for (final label in ['Watch', 'Quality', 'Change', 'Stop']) {
        final box = tester.getRect(find.text(label));
        expect(box.left, greaterThanOrEqualTo(16), reason: label);
        expect(box.right, lessThanOrEqualTo(width - 16), reason: label);
      }
      expect(tester.getSize(find.textContaining('You’re live')).width, greaterThan(100));
      await tester.tap(find.text('Stop'));
      expect(voice.sharing, isFalse);
      await tester.pump(const Duration(seconds: 8));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
