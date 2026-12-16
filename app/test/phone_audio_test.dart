import 'package:destinova/audio_mode.dart';
import 'package:destinova/phone_audio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ios = MethodChannel('destinova/mic');
const _android = MethodChannel('destinova/audioRoutes');

Future<(PhoneAudio, List<Object?>, PhoneAudioDevice)> _iphone(WidgetTester tester) async {
  final selected = <Object?>[];
  var bluetooth = false;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_ios, (call) async {
    if (call.method == 'routes') {
      return {
        'headset': true,
        'outputs': [
          {'type': 'BluetoothA2DPOutput', 'uid': 'audio', 'name': 'Headset'},
        ],
        'inputs': [
          {'type': 'MicrophoneBuiltIn', 'uid': 'phone'},
          if (bluetooth) {'type': 'BluetoothHFP', 'uid': 'bluetooth', 'name': 'Headset'},
        ],
      };
    }
    if (call.method == 'setInput') selected.add(call.arguments);
    return true;
  });
  final audio = PhoneAudio.instance;
  audio.left();
  await audio.setOutput(null);
  await audio.setInput(null);
  await audio.joined();
  selected.clear();
  final choices = await audio.load();
  final headset = choices.inputs.firstWhere((mic) => mic.kind == PhoneAudioKind.bluetooth);
  expect(headset.id, startsWith('bt-mic:'));
  bluetooth = true;
  addTearDown(audio.left);
  return (audio, selected, headset);
}

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('a slow Bluetooth lookup cannot replace the microphone picked afterwards', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    await audio.setInput((await audio.load()).inputs.first);
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(audio.input?.id, 'phone');
    expect(selected, ['phone']);
  }, variant: ios);

  testWidgets('leaving voice cancels the pending iPhone headset selection', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    audio.left();
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(selected, isEmpty);
  }, variant: ios);

  testWidgets('a headset found after switching audio profiles is applied to an active call', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(audio.input?.id, 'bluetooth');
    expect(selected, ['bluetooth']);
    expect(iphoneBluetoothMic, isTrue);
    await audio.setInput(null);
    expect(iphoneBluetoothMic, isFalse);
    expect(selected.last, isNull);
  }, variant: ios);

  testWidgets('on Android a new room does not inherit a delayed device reset from the old room', (tester) async {
    var loads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method == 'state') {
        loads++;
        return <String, Object?>{};
      }
      return true;
    });
    final audio = PhoneAudio.instance;
    audio.left();
    audio.input = null;
    audio.output = null;
    addTearDown(audio.left);
    final first = audio.joined();
    await tester.pump(const Duration(milliseconds: 400));
    audio.left();
    final second = audio.joined();
    await tester.pump(const Duration(milliseconds: 400));
    await first;
    expect(loads, 0);
    await tester.pump(const Duration(milliseconds: 400));
    await second;
    expect(loads, 1);
  }, variant: android);
}
