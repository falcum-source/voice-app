// Keeps a COM search going while its Play page isn't open: in another server, in a DM, or with the app behind a game.
// The page checks in with the server itself while it's open (ui/com_view.dart); without anyone checking in, the
// server takes you out of the queue after a minute. A match found meanwhile plays its sound, opens Play ([onMatch]) and,
// with the app not in front, shows a notification. Until Play is open, or when it can't open, a card in the app has
// Accept and Decline (ui/call_banner.dart).
//
// A phone in the background can't check in (iOS freezes the app within seconds). There the server sends a push with
// the same sound, and leaves you in the queue without check-ins for apps that say they get it (`reach`, com.mjs).
// Android without that push keeps the app going while its notification of the search shows (search_notice.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'alerts.dart';
import 'api.dart';
import 'audio_mode.dart' show onPhone;
import 'com.dart';
import 'l10n/language.dart' show currentStrings;
import 'push.dart';
import 'search_notice.dart';
import 'sounds.dart';
import 'ui/unsaved_work.dart';
import 'ui/window_active.dart' show windowShown;

class ComWatch extends ChangeNotifier {
  ComWatch(this.api, this.alerts, this.push) {
    windowShown.addListener(_visibility);
  }

  final Api api;
  final Alerts alerts;
  final Push push;

  /// Shared with the page, so a match that one of them announced isn't announced again by the other.
  ComCues cues = ComCues();

  // The sounds of a search. The rest of COM's (invites, party members, results) belong to its page.
  static const _heard = {
    ComCue.searching,
    ComCue.found,
    ComCue.youAccept,
    ComCue.accepted,
    ComCue.cancelled,
    ComCue.queueEnded,
  };

  // The COM pages open now, by how each checks in at once. While there's one, it does the checking.
  final _pages = <Future<void> Function()>[];
  String? _group, _target, _answered;
  ComState? _data;
  Timer? _timer;
  Duration? _every;
  bool _polling = false, _disposed = false;
  int _run = 0, _checks = 0;
  late final _notice = SearchNotice(onLeave: _leave);

  /// Opens Play ([target]) from wherever you are in the app: a match was found, or its game starts.
  void Function(String target)? onMatch;

  /// The match waiting for your answer while COM isn't open, or is under a page that has to stay open.
  ComOffer? get offer {
    final offer = _data?.offer;
    if (_pages.isNotEmpty && !UnsavedWork.open) return null;
    return offer == null || offer.ready || offer.voting || offer.id == _answered ? null : offer;
  }

  /// Play, as a notification's target (AppState.openTarget).
  String? get target => _target;

  /// Whether [state] needs checking on while nobody can see the app.
  bool keepsGoing(ComState? state) {
    if (state == null) return false;
    final searching = state.queued != null || state.offer != null;
    if (kIsWeb || !onPhone) return searching || state.party.isNotEmpty;
    return searching && !push.active; // the server's push tells you
  }

  /// Whether a regular check can be left out. With a phone put away the server wakes the app for a match ([refresh]),
  /// and every fifth check keeps your place in the queue (the server gives it a minute): each one wakes the radio.
  bool skipCheck() => !kIsWeb && onPhone && !windowShown.value && _data?.offer == null && _checks++ % 5 != 0;

  Future<ComState> send(String group, [Map<String, dynamic>? action]) =>
      api.matchmaking(group, action == null || !push.active ? action : {...action, 'reach': true});

  // Pages come and go while Flutter is building: what follows from it waits until that's done.
  void opened(Future<void> Function() refresh) {
    _pages.add(refresh);
    scheduleMicrotask(_sync);
  }

  void closed(Future<void> Function() refresh) {
    _pages.remove(refresh);
    scheduleMicrotask(_sync);
  }

  /// The latest from the server, and the sound that goes with it ([cue]). [target]: its Play channel.
  void follow(String group, ComState next, {String? target, ComCue? cue}) {
    final before = _data;
    _group = group;
    _target = target ?? _target;
    _data = next;
    if (next.offer == null && before?.offer != null) _clearNotice();
    if (cue == ComCue.found && _target != null) alerts.matchFound(next.offer!.label, _target!);
    _sync();
    // An open page shows it itself.
    final starts = before != null && before.match == null && next.match != null;
    if ((cue == ComCue.found || starts) && _pages.isEmpty && _target != null) onMatch?.call(_target!);
  }

  /// Checks in now, if there's a search to check on: also each time the server wakes the app (it does when a match is
  /// found, and at least every 25 seconds), as browsers slow down the timers of a page in the background.
  Future<void> refresh() async {
    final group = _group, before = _data;
    if (group == null || before == null || (before.queued == null && before.offer == null)) return;
    if (_polling) {
      _checks = 0; // that one can be from before the match was found: the next isn't left out
      return;
    }
    if (!windowShown.value && !keepsGoing(before)) return;
    if (_pages.isNotEmpty) {
      _checks = 0;
      return _pages.last();
    }
    await _check(group, before, const {'action': 'pulse'});
  }

  Future<void> _check(String group, ComState before, Map<String, dynamic> action) async {
    _polling = true;
    final run = _run;
    try {
      final next = await send(group, action);
      // A page opened meanwhile asks for itself.
      if (run != _run || _pages.isNotEmpty) return;
      final name = action['action'] as String;
      final cue = cues.change(before, next, action: name == 'pulse' ? null : name);
      if (cue != null && _heard.contains(cue)) Sounds.instance.matchmaking(cue);
      follow(group, next, cue: cue);
    } on ApiException catch (e) {
      if (run != _run) return;
      // Signed out, no longer in the server, or COM isn't for you any more. Anything else is tried again.
      if (const {401, 403, 404}.contains(e.status)) stop();
      if (e.connectionFailed && _answered != null) {
        _answered = null; // the answer didn't get there: the card comes back
        notifyListeners();
      }
    } finally {
      if (run == _run) _polling = false;
    }
  }

  /// Accepts or declines the match on the card.
  Future<void> answer(ComOffer offer, {required bool accept}) async {
    final group = _group, before = _data;
    if (group == null || before == null || before.offer?.id != offer.id) return;
    _answered = offer.id;
    // A check already on its way would bring back the time before the answer.
    _run++;
    notifyListeners();
    await _check(group, before, {'action': accept ? 'acceptMatch' : 'declineMatch', 'matchId': offer.id});
  }

  /// Leaves the queue, from Android's notification of the search.
  Future<void> _leave() async {
    final group = _group, before = _data;
    if (group == null || before?.queued == null) return;
    _run++;
    await _check(group, before!, const {'action': 'leave'});
    if (_pages.isNotEmpty) await _pages.last();
  }

  void _visibility() {
    if (windowShown.value) {
      _clearNotice();
      if (_pages.isEmpty) unawaited(refresh().catchError((Object _) {}));
    }
    _sync();
  }

  void _clearNotice() {
    if (_target case final target?) alerts.matchGone(target);
  }

  void _showSearch() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final data = _data;
    if (data == null || !keepsGoing(data)) return _notice.hide();
    final strings = currentStrings, offer = data.offer;
    if (offer == null) {
      _notice.show(
        strings.comSearching('${data.queued}v${data.queued}'),
        until: DateTime.now().add(Duration(seconds: data.secondsLeft ?? 0)),
        leave: strings.comLeaveQueue,
      );
    } else {
      _notice.show(
        offer.voting
            ? strings.comPickMap
            : offer.ready
            ? strings.comReadyWait
            : strings.comFound,
      );
    }
  }

  void _sync() {
    if (_disposed) return;
    _showSearch();
    final data = _data;
    final every = _pages.isNotEmpty || data == null || (!windowShown.value && !keepsGoing(data))
        ? null
        : data.offer != null
        ? const Duration(seconds: 1)
        : data.queued != null
        ? const Duration(seconds: 4)
        : data.party.isNotEmpty
        ? const Duration(seconds: 15) // here for a search the party's leader starts
        : null;
    if (every != _every) {
      _timer?.cancel();
      _every = every;
      _timer = every == null ? null : Timer.periodic(every, (_) => _tick());
    }
    notifyListeners();
  }

  void _tick() {
    final group = _group, data = _data;
    if (group == null || data == null || _polling || skipCheck()) return;
    unawaited(_check(group, data, const {'action': 'pulse'}).catchError((Object _) {}));
  }

  /// Signed out, or out of the server.
  void stop() {
    _run++;
    _polling = false;
    if (_data?.offer != null) _clearNotice();
    _group = _target = _answered = null;
    _data = null;
    cues = ComCues();
    _sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    _timer?.cancel();
    _notice.hide();
    windowShown.removeListener(_visibility);
    super.dispose();
  }
}
