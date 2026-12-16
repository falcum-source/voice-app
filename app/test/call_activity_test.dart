import 'package:destinova/call_activity.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Call extends Fake with ChangeNotifier implements VoiceController {
  @override
  String? roomId;
  @override
  bool get connecting => roomId != null;
  @override
  bool get connected => false;
  @override
  DateTime? since;
  @override
  List<VoiceMember> get members => [];
  @override
  bool get micLive => true;
  @override
  bool get serverMuted => false;
  @override
  bool deafened = false;
  @override
  bool dmCall = false;

  void change(String? room) {
    roomId = room;
    notifyListeners();
  }
}

void main() {
  testWidgets('a call ends on the lock screen immediately and a throttled update cannot bring it back', (tester) async {
    const channel = MethodChannel('destinova/call_activity');
    final events = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call.method == 'end' ? 'end' : (call.arguments as Map)['callId'] as String);
      return null;
    });
    final voice = _Call();
    CallActivity.follow(voice, () => (room: 'Room', server: 'Team', picture: null));
    voice.change('one');
    await tester.pump(const Duration(milliseconds: 510));
    expect(events, ['one']);
    voice.deafened = true;
    voice.change('one');
    voice.change(null);
    await tester.pump();
    expect(events, ['one', 'end']);
    await tester.pump(const Duration(seconds: 1));
    expect(events, ['one', 'end']);
    voice.change('two');
    voice.change(null);
    await tester.pump(const Duration(seconds: 1));
    expect(events, ['one', 'end']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
