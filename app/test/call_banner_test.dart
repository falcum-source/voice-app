// "… is calling", shown beside the app's pages: what went wrong while answering is still said.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/call_banner.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');
  final shops = <Completer<Map<String, dynamic>>>[];

  @override
  Future<DmInbox> dms() async => throw ApiException.unreachable();

  @override
  Future<Map<String, dynamic>> shopJson() {
    shops.add(Completer());
    return shops.last.future;
  }

  @override
  Future<Map<String, dynamic>> betaClaim(String style) async => {'shown': true, 'noWatermark': true};
}

Future<AppState> _state(WidgetTester tester, _Api api) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({'alerts.notifications': false});
  return AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
}

void main() {
  testWidgets('a call that can’t be answered yet says why and goes on ringing', (tester) async {
    final state = await _state(tester, _Api());
    state.incomingCalls = [IncomingCall('chat', 'pal', false, 'pal', 'pal#0001')];
    final navigator = GlobalKey<NavigatorState>();
    pagesOverlay = () => navigator.currentState?.overlay;
    addTearDown(() => pagesOverlay = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        // As in main.dart: beside the pages, not on one.
        builder: (context, page) => Stack(children: [page!, IncomingCallBanner(state)]),
        home: const Scaffold(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Answer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(ApiException.unreachable().toString()), findsOneWidget);
    expect(state.incomingCalls, hasLength(1));
    expect(find.bySemanticsLabel('Answer'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('an older answer of the shop isn’t put over what a claim just changed', (tester) async {
    final api = _Api();
    final state = await _state(tester, api);
    final slow = state.loadShop();
    await state.betaClaim('gold');
    expect(state.noWatermark, isTrue);
    api.shops.single.complete({'shown': true, 'noWatermark': false});
    await slow;
    expect(state.noWatermark, isTrue);
    // Asked for after it: taken.
    final next = state.loadShop();
    api.shops.last.complete({'shown': true, 'noWatermark': false});
    await next;
    expect(state.noWatermark, isFalse);
    await tester.pump(const Duration(seconds: 2));
    state.dispose();
  });
}
