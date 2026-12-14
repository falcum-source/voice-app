import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'test');
  final left = <(String, bool)>[];
  int sweeps = 0;

  @override
  Future<void> droppedVoice(String id, {required bool call}) async {
    left.add((id, call));
  }

  @override
  Future<void> leaveVoice() async {
    sweeps++;
  }
}

void main() {
  testWidgets('hangup targets one room, switches skip removal, and startup still clears leftovers', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api);
    addTearDown(state.dispose);
    final voice = state.voice;
    voice.onLeft!('room', switching: false, dmCall: false);
    voice.onLeft!('dm', switching: false, dmCall: true);
    voice.onLeft!('switch', switching: true, dmCall: false);
    expect(api.left, [('room', false), ('dm', true)]);
    expect(api.sweeps, 0);
    await state.clearLeftoverVoice();
    expect(api.sweeps, 1);
    // Finish loading preferences and the initial device check before counting notifications.
    await tester.pump(const Duration(seconds: 1));
    var changes = 0;
    voice.addListener(() => changes++);
    await voice.leave(switching: true);
    expect(changes, 0);
    await tester.pump(const Duration(seconds: 1));
  });
}
