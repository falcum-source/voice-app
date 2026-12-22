import 'dart:convert';
import 'dart:io';

import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/voice.dart' show VoiceController;
import 'package:destinova/stream_alerts.dart';
import 'package:destinova/stream_overlay.dart';
import 'package:destinova/ui/stream_overlay_editor.dart';
import 'package:destinova/ui/stream_alerts_view.dart';
import 'package:destinova/ui/stream_source_controls.dart';
import 'package:destinova/ui/theme.dart' show defaultAccent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final overlay = StreamOverlay.instance;
  final alerts = StreamAlerts.instance;
  final folder = Directory.systemTemp.createTempSync('stream_sources');
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'streamOut.alerts.position': 'bottom'});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    await overlay.load();
    await overlay.folder();
    await alerts.load();
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  test('old alerts migrate once, live sources stay out of the static picture', () async {
    final old = overlay.source('alerts')!;
    expect(old.y, .65);
    expect(overlay.addLive('alerts'), same(old));
    final chat = overlay.addLive('chat');
    expect(overlay.addLive('chat'), same(chat));
    expect(OverlayItem.fromJson(chat.toJson())!.kind, 'chat');
    expect((await overlay.output(1280, 720))['overlay'], isNull);
    await overlay.remove(chat);
  });

  test('chat works separately, disabled alerts and credentials are omitted', () async {
    const rect = [12, 24, 300, 100];
    await alerts.save(token: 'local', kind: 'follow', on: false);
    await alerts.defaults.save(style: 'Classic', speech: true, volume: 39);
    expect(await alerts.forStream(bounds: null, chat: null), isNull);
    final chat = (await alerts.forStream(bounds: null, chat: rect))!;
    expect(chat['chat'], rect);
    expect(chat.containsKey('token'), isFalse);
    expect(chat.containsKey('texts'), isFalse);
    final config = (await alerts.forStream(bounds: rect, chat: null))!;
    final profiles = config['profiles'] as Map;
    expect(profiles, isNot(contains('follow')));
    expect(profiles['donation']['style'], 'Classic');
    expect(profiles['donation']['volume'], 39);
    expect(profiles['donation']['speech'], true);
    expect(profiles['subscription']['speech'], false);
    expect(config['texts'] as Map, isNot(contains('follow')));
    expect(config['texts'] as Map, contains('donation'));
  });

  test('mute, bundled chime and custom clip send the selected bytes', () async {
    await alerts.defaults.save(sound: 'Off');
    expect(await alerts.defaults.audioBytes(), isNull);
    await alerts.defaults.save(sound: 'Chime');
    expect(String.fromCharCodes((await alerts.defaults.audioBytes())!.take(4)), 'RIFF');
    await alerts.defaults.soundFile.writeAsBytes([1, 2, 3]);
    await alerts.defaults.save(sound: 'Custom', customName: 'thanks.wav');
    expect(await alerts.defaults.audioBytes(), [1, 2, 3]);
    await alerts.defaults.save(sound: 'Off');
    expect(await alerts.defaults.audioBytes(), isNull);
  });

  testWidgets('all four previews fit a mobile card and Minimal hides viewer text', (tester) async {
    for (final style in alertStyles) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: SizedBox(width: 252, child: AlertSample(style: style)),
            ),
          ),
        ),
      );
      expect(find.text(r'Nova donated $5.00!'), findsOneWidget);
      expect(find.text('Love the stream!'), style == 'Minimal' ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  test('lime is the default and custom colours reach the broadcast independently', () async {
    expect(alerts.defaults.colour(StreamColour.color), defaultAccent.toARGB32());
    await alerts.defaults.save(style: 'Neon');
    await alerts.defaults.setColour(StreamColour.color, 0x112233);
    expect(alerts.defaults.colour(StreamColour.title), 0xFF112233);
    expect(alerts.defaults.colour(StreamColour.chatName), defaultAccent.toARGB32());
    for (final part in StreamColour.values) {
      await alerts.defaults.setColour(part, 0x123400 + part.index);
    }
    final config = (await alerts.forStream(bounds: [0, 0, 300, 100], chat: [0, 100, 150, 120]))!;
    for (final part in StreamColour.values) {
      final colours = part.name.startsWith('chat') ? config : (config['profiles'] as Map)['donation'] as Map;
      expect(colours[part.name], 0xFF123400 + part.index);
      await alerts.defaults.setColour(part, null);
    }
    expect(alerts.defaults.colour(StreamColour.border), defaultAccent.toARGB32());
  });

  testWidgets('placement presets update the source bounds and stay on screen', (tester) async {
    final item = OverlayItem(id: 'test', kind: 'alerts', size: .3, aspect: 3);
    await tester.pumpWidget(MaterialApp(home: Material(child: SourcePosition(item))));
    for (final label in SourcePosition.labels) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
      final rect = item.rect(1280, 720);
      expect(rect[0] + rect[2], lessThanOrEqualTo(1280));
      expect(rect[1] + rect[3], lessThanOrEqualTo(720));
    }
    expect(item.rect(1280, 720), [568, 468, 648, 216]);
  });

  testWidgets('add, select, resize and remove alerts on a narrow phone', (tester) async {
    if (overlay.source('alerts') case final item?) await overlay.remove(item);
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: StreamOverlayEditor()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add source'));
    await tester.pumpAndSettle();
    expect(find.text('Edit alerts'), findsNothing);
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    expect(find.text('Edit alerts'), findsOneWidget);
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    expect(find.text('Edit alerts'), findsNothing);
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    final slider = find.byType(Slider);
    final before = overlay.source('alerts')!.size;
    await Scrollable.ensureVisible(tester.element(slider), alignment: .5);
    await tester.pumpAndSettle();
    await tester.drag(slider.hitTestable(), const Offset(120, 0));
    await tester.pump();
    expect(overlay.source('alerts')!.size, greaterThan(before));
    final rect = overlay.source('alerts')!.rect(1280, 720);
    expect(rect[0] + rect[2], lessThanOrEqualTo(1280));
    await tester.ensureVisible(find.text('Remove'));
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(overlay.source('alerts'), isNull);
    expect(find.text('Edit alerts'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('each event resolves only its own overrides and inherits future defaults', () async {
    await alerts.save(kind: 'follow', on: true);
    final follow = alerts.profile(alertKinds.first);
    final sub = alerts.profile(alertKinds[1]);
    final donation = alerts.profile(alertKinds.last);
    await alerts.defaults.save(sound: 'Chime', style: 'Modern', volume: 65, speech: true);
    await follow.save(style: 'Minimal', sound: 'Off', volume: 25);
    await sub.save(style: 'Neon', sound: 'Custom', customName: 'sub.mp3');
    await sub.soundFile.writeAsBytes([1, 2]);
    await donation.save(style: 'Classic', sound: 'Custom', customName: 'thanks.wav', speech: false);
    await donation.soundFile.writeAsBytes([3, 4]);
    await donation.setPosition(8);
    await donation.setColour(StreamColour.color, 0x123456);
    await alerts.defaults.save(volume: 45);
    final config = (await alerts.forStream(bounds: [0, 0, 300, 100], chat: null))!;
    final events = config['profiles'] as Map;
    expect(events.length, alertKinds.length);
    expect(events['follow']['style'], 'Minimal');
    expect(events['follow']['volume'], 25);
    expect(events['follow'], isNot(contains('audio')));
    expect(events['subscription']['audio'], 'stream_alert_subscription.audio');
    expect(events['subscription']['ext'], 'mp3');
    expect(events['subscription']['volume'], 45);
    expect(events['donation']['audio'], 'stream_alert_donation.audio');
    expect(events['donation']['anchor'], 8);
    expect(events['donation']['title'], 0xff123456);
    expect(events['donation']['speech'], false);
    expect(events['superchat']['speech'], true);
    expect(events['raid']['audio'], 'ping.wav');
    expect(await donation.audioBytes(), [3, 4]);
    await donation.reset();
    expect(donation.customised, false);
    expect(donation.style, 'Modern');
    expect(donation.sound, 'Chime');
    expect(await donation.soundFile.exists(), false);
    expect(await sub.audioBytes(), [1, 2]);
    expect(await follow.audioBytes(), isNull);
    await follow.reset();
    await sub.reset();
  });

  test('animated GIFs survive import, individual removal and reset', () async {
    final gif = base64Decode(
      'R0lGODlhAQABAIAAAAAAAP///yH5BAAKAAAALAAAAAABAAEAAAICRAEAIfkEAAoAAAAsAAAAAAEAAQAAAgJMAQA7',
    );
    final input = await File('${folder.path}/sample.gif').writeAsBytes(gif);
    final follow = alerts.profile(alertKinds.first);
    final donation = alerts.profile(alertKinds.last);
    expect(await alerts.defaults.setPicture(input.path), true);
    expect(await follow.setPicture(input.path), true);
    expect(await follow.picture!.readAsBytes(), gif);
    expect(follow.forStream()['image'], 'stream_alert_follow.png');
    expect(donation.forStream()['image'], 'stream_alert.png');
    await follow.setPicture(null);
    expect(follow.picture, isNull);
    expect(await donation.picture!.readAsBytes(), gif);
    await follow.inheritPicture();
    expect(follow.picture!.path, donation.picture!.path);
    await alerts.defaults.setPicture(null);
  });

  testWidgets('preview text and appearance come from the selected event', (tester) async {
    final raid = alertKinds[3];
    final profile = alerts.profile(raid);
    await profile.save(style: 'Minimal');
    await profile.setColour(StreamColour.title, 0x123456);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: AlertSample(style: profile.style, kind: raid),
        ),
      ),
    );
    final title = tester.widget<Text>(find.text('Nova is raiding with 24 viewers!'));
    expect(title.style!.color, const Color(0xFF123456));
    expect(find.text('Love the stream!'), findsNothing);
    await tester.runAsync(profile.reset);
  });
  testWidgets('phone editor switches events without changing other styles', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _AlertState();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: const MaterialApp(home: StreamAlertsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> choose(String label) async {
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose(alertKinds.first.label);
    expect(find.text('Nova just followed!'), findsOneWidget);
    await tester.tap(find.text('Classic'));
    await tester.pumpAndSettle();
    expect(alerts.profile(alertKinds.first).style, 'Classic');
    final shared = alerts.defaults.colour(StreamColour.color);
    final accent = find.widgetWithText(ActionChip, StreamColour.color.label);
    await tester.scrollUntilVisible(accent, 200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(accent), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(accent);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '112233');
    await tester.tap(find.text('Use colour'));
    await tester.pumpAndSettle();
    expect(alerts.profile(alertKinds.first).colour(StreamColour.color), 0xFF112233);
    expect(alerts.defaults.colour(StreamColour.color), shared);
    final events = find.byType(DropdownButton<String>);
    await tester.scrollUntilVisible(events, -200, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(events), alignment: .5);
    await tester.pumpAndSettle();
    await choose(alertKinds[1].label);
    expect(find.text('Nova just subscribed!'), findsOneWidget);
    expect(alerts.profile(alertKinds[1]).style, alerts.defaults.style);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(alerts.profile(alertKinds.first).reset);
  });
}

class _AlertState extends Fake with ChangeNotifier implements AppState {
  @override
  final voice = _AlertVoice();
}

class _AlertVoice extends Fake with ChangeNotifier implements VoiceController {}
