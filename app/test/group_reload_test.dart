// After joining a room, an edit and the like the open server is asked for again: it's only drawn again when it changed.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'one');
  int unread = 0, loads = 0;
  String name = 'Team';
  bool gone = false;

  /// What everyone with the server open waits on: complete it to say it changed.
  var change = Completer<Map<String, String?>>();

  Group get server => Group(
    id: 'team', name: name, isOwner: false, inviteCode: '', members: [User('ben', 'ben#0001')],
    rooms: [VoiceRoom('lounge', 'Lounge', []), VoiceRoom('games', 'Games', [User('ben', 'ben#0001')])],
    channels: [TextChannel('news', 'news', unread: unread), TextChannel('main', 'main')],
  );

  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    loads++;
    if (gone) throw ApiException(404, 'Not here.');
    return (server, 'mark$loads', '$name $unread');
  }

  @override
  Future<Group> group(String id) async => (await groupWhenChanged(id, '')).$1;
  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) => change.future;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) => Completer<ChannelPage>().future;
  @override
  Future<(List<GroupSummary>, String)> groups() async =>
      gone ? (<GroupSummary>[], '') : ([GroupSummary('team', name, false)], name);
}

void main() {
  testWidgets('the open server is only drawn again when it changed, and what was changed here never sticks', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null);
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..groups = [GroupSummary('team', 'Team', false)];
    await tester.pump(const Duration(seconds: 1));
    await state.openGroup('team');
    await tester.pump(const Duration(seconds: 1));
    var drawn = 0;
    state.addListener(() => drawn++);
    TextChannel news() => state.group!.channels.first;
    List<String> inGames() => [for (final u in state.group!.rooms.last.inVoice) u.id];

    // Nothing new, as after joining a room that the live update already showed.
    final shown = state.group;
    var before = api.loads;
    await state.reloadGroup(quiet: true);
    expect((api.loads - before, drawn), (1, 0));
    expect(state.group, same(shown));

    // The live update brings a change, then the reload for the same thing finds nothing more to do.
    api.unread = 2;
    api.change.complete({'group:team': 'other'});
    api.change = Completer();
    await tester.pump();
    expect((news().unread, drawn), (2, 1));
    await state.reloadGroup();
    expect(drawn, 1);

    // And the other way around.
    api.name = 'Renamed';
    await state.reloadGroup();
    expect((state.group!.name, drawn), ('Renamed', 2));
    api.change.complete({'group:team': 'again'});
    api.change = Completer();
    await tester.pump();
    expect(drawn, 2);

    // What an edit sent back is shown, and so is an answer from before it.
    state.setGroup(Group(id: 'team', name: 'Edited', isOwner: false, inviteCode: '', rooms: [], members: []));
    expect(state.group!.name, 'Edited');
    await state.reloadGroup();
    expect(state.group!.name, 'Renamed');

    // Reading a channel takes its dot away here. The same answer as before it, for something new in it, puts it back.
    state.openChannel(news());
    state.closeChannel();
    expect(news().unread, 0);
    await state.reloadGroup();
    expect(news().unread, 2);

    // Someone you moved, who the server still has where they were.
    state.showMoved('team', User('ben', 'ben#0001'), 'lounge');
    expect(inGames(), isEmpty);
    await state.reloadGroup();
    expect(inGames(), ['ben']);

    api.gone = true;
    await state.reloadGroup();
    expect(state.group, isNull);
    await tester.pump(const Duration(seconds: 1));
    state.dispose();
  });
}
