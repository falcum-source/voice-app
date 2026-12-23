import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/sounds.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_input_settings.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RoomApi extends Api {
  _RoomApi() : super('https://test.invalid');
  bool fetched = false;

  @override
  Future<VoicePass> voicePass(String roomId) async {
    fetched = true;
    return VoicePass('url', 'token', roomId);
  }
}

void main() {
  final platforms = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') {
        return {for (final id in call.arguments as List) id: 1};
      }
      return 1;
    });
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

  testWidgets('a first call gets its pass during startup and can still be cancelled', (tester) async {
    final previous = audioEngineReady;
    addTearDown(() {
      audioEngineReady = previous;
    });
    final engine = Completer<void>();
    final clearing = Completer<void>();
    audioEngineReady = engine.future;
    final voice = VoiceController()..startCleared = clearing.future;
    // Keep this test independent of the model download and platform file system.
    voice.processing = voice.processing.copyWith(noiseEngine: 1);
    // A custom loadPass represents a DM, which must wait for session cleanup.
    final api = _RoomApi();
    final joining = voice.join(
      api,
      roomId: 'room',
      roomName: 'Room',
      groupId: 'group',
      gameAudio: false,
    );
    await tester.pump();
    expect(api.fetched, isTrue);
    expect(calls.where((call) => call.method == 'chain'), isEmpty);
    engine.complete();
    await tester.pump();
    expect(calls.where((call) => call.method == 'chain'), isNotEmpty);
    expect(voice.connecting, isTrue);
    expect(voice.connected, isFalse);
    await voice.leave();
    clearing.complete();
    await tester.pump(const Duration(seconds: 3));
    await joining;
    expect(voice.connecting, isFalse);
    expect(voice.connected, isFalse);
    expect(voice.error, isNull);
  }, variant: platforms);

  testWidgets('a fresh app levels detected speech and keeps engine gain disabled', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final mic = AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(mic.noiseStrength, 2);
    expect(mic.noiseEngine, isPhone ? 1 : 2);
    expect(mic.chain['level'], isTrue);
    expect(mic.chain['levelMax'], isIOS ? 15 : 12);
    expect(mic.chain['boost'], 1);
    expect(mic.chain['comp'], isFalse);
    expect(mic.captureOptions().autoGainControl, isFalse);
    expect(mic.captureOptions().echoCancellation, isTrue);
    final attached = mic.captureOptions(nativeCleanup: true);
    expect(attached.noiseSuppression, isIOS);
    expect(attached.typingNoiseDetection, isFalse);
    expect(attached.echoCancellation, isTrue);
    expect(attached.highPassFilter, mic.captureOptions().highPassFilter);
    expect(mic.captureOptions().noiseSuppression, isTrue);
    expect(mic.processingOptions(nativeCleanup: true).noiseSuppression, isIOS);
    expect(mic.processingOptions(nativeCleanup: false).noiseSuppression, mic.captureOptions().noiseSuppression);
    expect(mic.copyWith(noiseStrength: 0).chain['level'], isFalse);
    expect(mic.copyWith(autoGain: false).chain['level'], isFalse);
  }, variant: platforms);

  testWidgets('phone heat changes only the running filter and respects settings edited while warm', (tester) async {
    final previous = audioEngineReady;
    addTearDown(() {
      audioEngineReady = previous;
      DeviceHeat.call.stop();
      DeviceHeat.state.value = 0;
    });
    final engine = Completer<void>();
    audioEngineReady = engine.future;
    final voice = VoiceController();
    voice.processing = voice.processing.copyWith(noiseEngine: 2);
    final joining = voice.join(_RoomApi(), roomId: 'room', roomName: 'Room', groupId: 'group', gameAudio: false);
    await tester.pump();
    expect(DeviceHeat.call.active, isTrue);
    final applied = calls.where((c) => c.method == 'set').map((c) => c.arguments['engine']);
    calls.clear();
    DeviceHeat.state.value = 1;
    DeviceHeat.state.value = 2;
    DeviceHeat.state.value = 3;
    await tester.pump();
    expect(applied, [1]);
    expect(voice.processing.noiseEngine, 2);
    expect(calls.where((c) => c.method == 'settle' || c.method == 'voice'), isEmpty);
    await voice.setProcessing(voice.processing.copyWith(noiseEngine: 0));
    await tester.pump();
    expect(applied.last, 1);
    calls.clear();
    DeviceHeat.state.value = 0;
    await tester.pump(const Duration(seconds: 59));
    expect(applied, isEmpty);
    DeviceHeat.state.value = 1;
    DeviceHeat.state.value = 0;
    await tester.pump(const Duration(minutes: 1));
    expect(applied, [0]);
    expect(voice.processing.noiseEngine, 0);

    await voice.setProcessing(voice.processing.copyWith(noiseStrength: 0));
    await tester.pump();
    calls.clear();
    DeviceHeat.state.value = 1;
    DeviceHeat.state.value = 0;
    await voice.leave();
    engine.complete();
    await tester.pump(const Duration(minutes: 2));
    await joining;
    expect(DeviceHeat.call.active, isFalse);
    expect(applied, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('saved iPhone engines survive upgrades and temporary heat limits', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    addTearDown(() => DeviceHeat.state.value = 0);
    for (final chosen in [0, 1, 2]) {
      await prefs.setInt('noiseEngine', chosen);
      DeviceHeat.state.value = 1;
      final saved = AppState.savedMicProcessing(prefs, echoCancellation: true);
      expect(saved.noiseEngine, chosen);
      expect(DeviceHeat.micEngine(saved.noiseEngine), 1);
      DeviceHeat.state.value = 0;
      expect(DeviceHeat.micEngine(saved.noiseEngine), chosen);
      expect(prefs.getInt('noiseEngine'), chosen);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('native mute silences the mic before queued track changes and keeps it silent', (tester) async {
    final voice = VoiceController();
    await tester.pump();
    final output = calls.where((c) => c.method == 'voice').map((c) => c.arguments);
    calls.clear();
    final mute = voice.toggleMic();
    await tester.pump(const Duration(milliseconds: 1));
    await mute;
    expect(output, isNotEmpty);
    expect(output, everyElement(isFalse));

    // Both changes are inside the throttle window. Even if the track has
    // not been restarted, the second mute must reach the native writer now.
    final unmute = voice.toggleMic();
    calls.clear();
    final muteAgain = voice.toggleMic();
    await tester.pump(const Duration(milliseconds: 10));
    expect(output, [false]);
    await tester.pump(const Duration(milliseconds: 300));
    await Future.wait([unmute, muteAgain]);

    calls.clear();
    voice.micOn = true;
    await voice.setPushToTalk(on: true);
    await tester.pump();
    expect(voice.sending, isFalse);
    expect(output, isNotEmpty);
    expect(output, everyElement(isFalse));
    calls.clear();
    await voice.leave();
    await tester.pump(const Duration(seconds: 3));
    expect(output, isNotEmpty);
    expect(output, everyElement(isFalse));
  }, variant: platforms);

  testWidgets('iOS pairs voiceChat with Apple processing on open and after a route change', (tester) async {
    final oldGame = iphoneGameAudio.value;
    final oldBluetooth = iphoneBluetoothMic;
    addTearDown(() {
      iphoneGameAudio.value = oldGame;
      iphoneBluetoothMic = oldBluetooth;
    });
    final headset = MicProcessing.recommended(echoCancellation: false);
    for (final (game, bluetooth, apple) in [
      (false, false, true), // call mode
      (true, false, false), // game audio with headphones and phone mic
      (true, true, true), // select a Bluetooth headset microphone
      (true, false, false), // return to the phone microphone
      (false, true, true), // Bluetooth headset with game audio disabled
    ]) {
      iphoneGameAudio.value = game;
      iphoneBluetoothMic = bluetooth;
      for (final strength in [0, 1, 2, 3]) {
        final mic = headset.copyWith(noiseStrength: strength);
        for (final attached in [true, false]) {
          final capture = mic.captureOptions(nativeCleanup: attached);
          final live = mic.processingOptions(nativeCleanup: attached);
          expect(capture.toMap(), live.toMap());
          expect(live.echoCancellation, apple);
          expect(live.noiseSuppression, apple || (!attached && strength != 0));
          expect(live.highPassFilter, !apple && strength != 0);
          expect(live.autoGainControl, isFalse);
          expect(capture.typingNoiseDetection, !apple && !attached && strength != 0);
          // LiveKit resolves to Apple's Voice Processing I/O only if both
          // components are on and neither is forced to software.
          expect(live.toMap()['echoCancellationMode'], isNot('software'));
          expect(live.toMap()['noiseSuppressionMode'], isNot('software'));
        }
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Hard gives quiet voices more lift without raising the speech threshold', (tester) async {
    final mic = MicProcessing.recommended().copyWith(gate: -68);
    final hard = mic.copyWith(autoGainProfile: EffectProfile.hard);
    expect(hard.chain['gate'], mic.chain['gate']);
    expect(hard.autoGainValues.$1, greaterThan(mic.autoGainValues.$1));
    expect(hard.autoGainValues.$2, greaterThan(mic.autoGainValues.$2));
    expect(hard.copyWith(autoGainProfile: EffectProfile.custom).chain['gate'], -68);
  }, variant: platforms);

  testWidgets('the previous automatic volume default follows the device, except for Custom', (tester) async {
    SharedPreferences.setMockInitialValues({
      'micLevelTarget': -20.0,
      'micLevelMax': 12.0,
      'micGate': -55.0,
    });
    final prefs = await SharedPreferences.getInstance();
    MicProcessing read() => AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(read().autoGainProfile, EffectProfile.middle);
    expect(read().chain['levelMax'], isIOS ? 15.0 : 12.0);
    expect(read().levelMax, 12.0); // Keep the stored slider for Custom.

    await prefs.setString('micLevelProfile', 'custom');
    expect(read().autoGainProfile, EffectProfile.custom);
    expect(read().chain['levelMax'], 12.0);
    await prefs.remove('micLevelProfile');
    await prefs.setDouble('micGate', -53);
    expect(read().autoGainProfile, EffectProfile.custom);
    expect(read().chain['gate'], -53);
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

  testWidgets('rapid volume changes save only the slider and keep the last value', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs, Api('http://localhost:1'));
    final initial = prefs.getKeys();
    await Future.wait([
      for (final boost in [1.2, 1.6, 2.5, 1.8])
        state.setMicProcessing(state.voice.processing.copyWith(inputVolume: boost)),
    ]);
    expect(prefs.getKeys().difference(initial), {'micVolume'});
    final restored = AppState.savedMicProcessing(prefs, echoCancellation: true);
    expect(restored.inputVolume, 1.8);
    expect(restored.autoGain, isTrue);
    expect(restored.noiseEngine, recommendedNoiseEngine);
    expect(calls.where((c) => c.method == 'chain').last.arguments, restored.chain);
    await tester.pump(const Duration(seconds: 3));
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

  testWidgets('picking the mute shortcut as the talk key doesn’t mute you', (tester) async {
    final voice = VoiceController();
    addTearDown(voice.dispose);
    await tester.pump(const Duration(seconds: 1)); // its saved shortcuts are read first
    await voice.setToggleKey(deafen: false, key: ToggleKey(LogicalKeyboardKey.keyM.keyId, 0, 'M'));
    await voice.setPushToTalk(on: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        home: Scaffold(
          body: SingleChildScrollView(child: Builder(builder: (context) => pushToTalkSection(context, voice))),
        ),
      ),
    );
    await tester.pump();
    final on = voice.micOn;
    await tester.tap(find.byType(OutlinedButton).first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(voice.talkKey?.code, LogicalKeyboardKey.keyM.keyId);
    expect(voice.micOn, on);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pumpAndSettle();
    expect(voice.micOn, !on); // the shortcut itself still works
    await voice.setToggleKey(deafen: false);
    await voice.setPushToTalk(on: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
