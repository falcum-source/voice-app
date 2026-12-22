import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice extends VoiceController {
  int mutes = 0;
  int deafens = 0;

  @override
  Future<void> toggleMic() async => mutes++;
  @override
  Future<void> toggleDeafen() async => deafens++;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const desktop = MethodChannel('destinova/desktop');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> typeInAChat(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Material(child: TextField(autofocus: true))));
    await tester.pump(const Duration(seconds: 1)); // the voice controller's start-up look at the headphones
    expect(tester.testTextInput.hasAnyClients, isTrue);
  }

  testWidgets('In the Windows app F1 and mouse buttons mute while you type there, typing keys do not', (tester) async {
    var inFront = true;
    messenger.setMockMethodCallHandler(desktop, (call) async => call.method == 'focused' ? inFront : null);
    addTearDown(() => messenger.setMockMethodCallHandler(desktop, null));
    final voice = _Voice();
    addTearDown(voice.dispose);
    await typeInAChat(tester);

    // What the Windows side sends when the shortcut is pressed.
    Future<int> presses(ToggleKey key, {bool deafen = false}) async {
      await voice.setToggleKey(deafen: deafen, key: key);
      final before = voice.mutes + voice.deafens;
      await messenger.handlePlatformMessage(
        desktop.name,
        desktop.codec.encodeMethodCall(MethodCall('toggleKey', deafen ? 1 : 0)),
        (_) {},
      );
      await tester.pump();
      return voice.mutes + voice.deafens - before;
    }

    expect(await presses(const ToggleKey(0x70, 0, 'F1')), 1);
    expect(await presses(const ToggleKey(0x7b, ToggleKey.ctrl, 'F12')), 1);
    expect(await presses(const ToggleKey(0x05, 0, 'Mouse 4')), 1);
    expect(await presses(const ToggleKey(0x71, 0, 'F2'), deafen: true), 1);
    expect(voice.deafens, 1);

    expect(await presses(const ToggleKey(0x4d, 0, 'M')), 0);
    expect(await presses(const ToggleKey(0x4d, ToggleKey.ctrl, 'M')), 0);
    expect(await presses(const ToggleKey(0x2e, 0, 'Delete')), 0);

    // With a game in front they all work.
    inFront = false;
    expect(await presses(const ToggleKey(0x4d, 0, 'M')), 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Elsewhere F1 mutes while you type, a letter types', (tester) async {
    final voice = _Voice();
    addTearDown(voice.dispose);
    await typeInAChat(tester);

    await voice.setToggleKey(deafen: false, key: ToggleKey(LogicalKeyboardKey.f1.keyId, 0, 'F1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    expect(voice.mutes, 1);

    await voice.setToggleKey(deafen: false, key: ToggleKey(LogicalKeyboardKey.keyM.keyId, 0, 'M'));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    expect(voice.mutes, 1);
    await voice.setToggleKey(deafen: false);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
