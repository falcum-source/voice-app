// The in-game chat's own window (ui/game_overlay.dart): while it has the keyboard, nothing in the main window can
// take it (Flutter brings a window whose view takes the keyboard to the front, over the game).
import 'dart:io';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:destinova/ui/game_overlay.dart';
import 'package:destinova/voice.dart' show VoiceMember;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('overlay ignores camera and share changes but retains all visible speaker changes', () {
    VoiceMember row(String name, {bool talking = false, bool muted = false, bool deaf = false,
        bool me = false, bool share = false}) => VoiceMember(
      id: name, name: name, speaking: talking, muted: muted, deafened: deaf, isYou: me, sharing: share,
    );
    final old = [row('A'), row('B')];
    expect(sameOverlayMembers(old, [row('A', share: true), row('B')]), isTrue);
    expect(sameOverlayMembers(old, old.reversed.toList()), isFalse);
    expect(sameOverlayMembers(old, [row('A')]), isFalse);
    for (final changed in [
      row('C'), row('B', talking: true), row('B', muted: true), row('B', deaf: true), row('B', me: true),
    ]) {
      expect(sameOverlayMembers(old, [row('A'), changed]), isFalse);
    }
  });

  test('overlay ignores the marks of people it draws no row for', () {
    VoiceMember row(int i, {String? name, bool talking = false, bool muted = false, bool deaf = false}) => VoiceMember(
      id: '$i', name: name ?? 'P$i', speaking: talking, muted: muted, deafened: deaf, isYou: i == 0,
    );
    List<VoiceMember> people(int count, [Map<int, VoiceMember> changed = const {}]) =>
        [for (var i = 0; i < count; i++) changed[i] ?? row(i)];

    // The runner draws the rows: the numbers here only hold for as many as it draws.
    final runner = File('windows/runner/overlay.cpp').readAsStringSync();
    expect(runner, contains('constexpr size_t kMostRows = 10;'));

    // 12 people: nine rows and "+3 more".
    for (final mark in [row(11, talking: true), row(11, muted: true), row(11, deaf: true)]) {
      expect(sameOverlayMembers(people(12), people(12, {11: mark})), isTrue);
    }
    expect(sameOverlayMembers(people(12), people(12, {9: row(9, talking: true)})), isTrue);
    expect(sameOverlayMembers(people(12), people(12, {8: row(8, talking: true)})), isFalse);
    expect(sameOverlayMembers(people(12), people(12, {11: row(11, name: 'Q')})), isFalse);
    expect(sameOverlayMembers(people(12), people(11)), isFalse);
    // 10 people all have a row.
    expect(sameOverlayMembers(people(10), people(10, {9: row(9, talking: true)})), isFalse);

    // Only the people talking: whoever stays silent isn't shown, whatever their place.
    bool same(List<VoiceMember> a, List<VoiceMember> b) => sameOverlayMembers(a, b, onlyTalking: true);
    expect(same(people(3), people(3, {1: row(1, muted: true)})), isTrue);
    expect(same(people(3), people(3, {1: row(1, name: 'Q')})), isFalse);
    expect(same(people(3), people(3, {1: row(1, talking: true)})), isFalse);
    expect(same(people(3, {1: row(1, talking: true)}), people(3)), isFalse);
    expect(same(people(3, {1: row(1, talking: true)}), people(3, {1: row(1, talking: true, muted: true)})), isFalse);
    expect(same(people(12), people(12, {11: row(11, talking: true)})), isFalse);
  });

  testWidgets('the main window only takes the keyboard from the in-game chat once Windows gives it', (tester) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    late BuildContext inMain;
    await tester.pumpWidget(
      wrapWithView: false,
      GameChatViews(
        app: MaterialApp(
          home: Material(
            child: Builder(
              builder: (context) {
                inMain = context;
                return TextField(focusNode: field);
              },
            ),
          ),
        ),
        chat: (_) => const SizedBox(),
      ),
    );
    final chat = GameChat.instance;
    void windows(int view, ViewFocusState state) => tester.binding.handleViewFocusChanged(
      ViewFocusEvent(viewId: view, state: state, direction: ViewFocusDirection.undefined),
    );
    void setOpen(bool open) {
      chat
        ..open = open
        ..viewId = open ? 99 : null
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        ..notifyListeners();
    }

    addTearDown(() => setOpen(false));
    final main = tester.view.viewId;

    // No box: as always.
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isTrue);
    expect(GameChat.keysAreFor(inMain), isTrue);
    windows(main, ViewFocusState.unfocused); // a game comes in front
    await tester.pump();
    expect(field.hasFocus, isFalse);

    // The box opens over the game and gets the keyboard: a chat opening in the main window can't take it.
    setOpen(true);
    windows(99, ViewFocusState.focused);
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isFalse);
    expect(GameChat.keysAreFor(inMain), isFalse);

    // The main window clicked: it has the keyboard again, and its message box is back as it was.
    windows(99, ViewFocusState.unfocused);
    windows(main, ViewFocusState.focused);
    await tester.pump();
    expect(field.hasFocus, isTrue);
    expect(GameChat.keysAreFor(inMain), isTrue);

    // Back in the box.
    windows(main, ViewFocusState.unfocused);
    windows(99, ViewFocusState.focused);
    await tester.pump();
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isFalse);

    // The box closed: as always.
    setOpen(false);
    expect(GameChat.keysAreFor(inMain), isTrue);
    windows(main, ViewFocusState.focused);
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isTrue);
  });
}
