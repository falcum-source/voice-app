import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/main.dart';
import 'package:destinova/sounds.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final platforms = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    for (final name in [
      'FlutterWebRTC.Method',
      'FlutterWebRTC.Event',
      'destinova/audioRoutes',
      'destinova/desktop',
      'destinova/mic',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (name == 'destinova/mic') calls.add(call);
        return call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null;
      });
    }
  });

  testWidgets('a fresh app levels detected speech and keeps engine gain disabled', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final mic = AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(mic.noiseStrength, 2);
    expect(mic.noiseEngine, isAndroid ? (canChooseNoiseEngine ? 0 : 1) : 2);
    expect(mic.chain['level'], isTrue);
    expect(mic.chain['levelMax'], isIOS ? 15 : 12);
    expect(mic.chain['boost'], 1);
    expect(mic.chain['comp'], isFalse);
    expect(mic.captureOptions().autoGainControl, isFalse);
    expect(mic.captureOptions().echoCancellation, isTrue);
    expect(mic.copyWith(noiseStrength: 0).chain['level'], isFalse);
    expect(mic.copyWith(autoGain: false).chain['level'], isFalse);
  }, variant: platforms);

  testWidgets('saved choices override recommendations and legacy switches still work', (tester) async {
    SharedPreferences.setMockInitialValues({
      'noiseSuppression': false,
      'noiseEngine': 0,
      'autoGain.v2': false,
      'micVolume': 2.5,
      'micLevelMax': 7.0,
    });
    final prefs = await SharedPreferences.getInstance();
    final mic = AppState.savedMicProcessing(prefs, echoCancellation: false);
    expect(mic.noiseStrength, 0);
    expect(mic.noiseEngine, canChooseNoiseEngine ? 0 : 1);
    expect(mic.autoGain, isFalse);
    expect(mic.echoCancellation, isFalse);
    expect(mic.chain['boost'], 2.5);
    expect(mic.autoGainProfile, EffectProfile.custom);
    expect(mic.chain['levelMax'], 7);
    await prefs.setInt('noiseStrength', 3);
    expect(AppState.savedMicProcessing(prefs, echoCancellation: true).noiseStrength, 3);
  }, variant: platforms);

  testWidgets('microphone settings work on a small screen and restore without losing custom sliders', (tester) async {
    tester.view.physicalSize = Size(isPhone ? 360 : 1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs, Api('http://localhost:1'));
    state.user = User('me', 'me#0001');
    state.voice.processing = AppState.savedMicProcessing(prefs, echoCancellation: true);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const VoiceSettings()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final list = find.byType(ListView).first;
    final microphone = find.text('Noise suppression');
    for (int i = 0; i < 20 && microphone.evaluate().isEmpty; i++) {
      await tester.drag(list, const Offset(0, -350));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(microphone, findsOneWidget);
    expect(find.text('Automatic volume'), findsOneWidget);
    expect(find.text('Recommended settings in use'), findsOneWidget);
    expect(find.text('Noise removal'), canChooseNoiseEngine ? findsOneWidget : findsNothing);
    await tester.ensureVisible(find.text('Light'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(state.voice.processing.noiseStrength, 1);
    await state.setMicProcessing(
      state.voice.processing.copyWith(
        autoGain: false,
        inputVolume: 2,
        levelMax: 7,
        autoGainProfile: EffectProfile.custom,
        noiseEngine: 1,
      ),
    );
    await tester.pump();
    final changed = AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(changed.autoGain, isFalse);
    expect(changed.noiseStrength, 1);
    expect(changed.noiseEngine, 1);
    await tester.ensureVisible(find.text('Full'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full'));
    await tester.pumpAndSettle();
    expect(state.voice.micSounds, MicSounds.full);
    expect(prefs.getString('micSounds'), 'full');
    final restore = find.text('Restore recommended settings');
    await tester.ensureVisible(restore);
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(state.usingRecommendedMic, isTrue);
    expect(state.voice.micSounds, MicSounds.automatic);
    expect(prefs.getString('micSounds'), 'automatic');
    final saved = AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(saved.chain, MicProcessing.recommended().chain);
    expect(saved.noiseStrength, 2);
    expect(saved.noiseEngine, recommendedNoiseEngine);
    expect(saved.levelMax, 7);
    expect(saved.autoGainProfile, EffectProfile.middle);
    expect(calls.where((c) => c.method == 'chain').last.arguments, saved.chain);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: platforms);
}
