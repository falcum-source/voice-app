import 'dart:async' show Timer, unawaited;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences/shared_preferences.dart' show SharedPreferences;

import '../api.dart';
import '../card_access.dart' show CardAccess;
import '../chat.dart';
import '../com.dart';
import '../l10n/language.dart';
import '../state.dart';
import '../sounds.dart';
import '../visible_timer.dart';
import 'chat_view.dart' show ChatView;
import 'card_customiser.dart' show customiseCard;
import 'card_styles.dart';
import 'beta_cards_view.dart' show CardOnMyProfile;
import 'com_emblem.dart';
import 'com_lineup.dart';
import 'com_recap_motion.dart';
import 'cops_view.dart' show CopsPlayerDetails;
import 'custom_emoji.dart' show ServerAvatar;
import 'dialogs.dart';
import 'font_choices.dart';
import 'game_overlay.dart' show GameChat;
import 'home_screen.dart' show openChannel, showInvite;
import 'profile_banner.dart';
import 'profile_card.dart' show showProfile;
import 'swipe_back.dart' show SwipeBackRoute;
import 'theme.dart';
import 'unsaved_work.dart';
import 'window_active.dart' show SlowClock, whileShown, windowActive, windowShown;

part 'com_admin.dart';
part 'com_reports.dart';
part 'com_result.dart';
part 'com_channels.dart';
part 'com_friends.dart';
part 'com_missions.dart';
part 'com_motion.dart';
part 'com_profile.dart';
part 'com_profile_banner.dart';
part 'com_ready.dart';
part 'com_recap.dart';
part 'com_sidebar.dart';
part 'com_staff.dart';
part 'com_streamer.dart';

// COM's internal team IDs describe the assigned starting side, even when
// the game swaps factions at halftime.
String _sideName(AppLocalizations s, String team) => team == 'A' ? s.comSideCoalition : s.comSideBreach;

String _sideLabel(AppLocalizations s, String team, String? mine) =>
    team == mine ? s.comOwnSide(_sideName(s, team)) : _sideName(s, team);

String? _roundStats(AppLocalizations s, ComResult r) {
  if (r.rounds <= 0 || (r.damage == null && r.kills == null)) return null;
  return s.comRoundStats(ComResult.perRound([r], (g) => g.damage, 1), ComResult.perRound([r], (g) => g.kills, 2));
}

// Only actual rating or record changes invalidate history. Waiting counts
// update on every poll and must not keep reloading the graph.
bool _ratingsChanged(List<ComRank>? before, List<ComRank>? after) {
  if (before == null || after == null || identical(before, after)) return false;
  if (before.length != after.length) return true;
  for (int i = 0; i < before.length; i++) {
    final a = before[i], b = after[i];
    if (a.size != b.size || a.rating != b.rating || a.wins != b.wins || a.losses != b.losses) return true;
  }
  return false;
}

/// Shared by the lineup, leaderboards, match rows and the embedded chat.
/// Outside COM, let the caller use the regular profile actions.
bool openComProfile(BuildContext context, User user, {int? mode}) {
  final frame = context.findAncestorStateOfType<_ComFrameState>();
  if (frame == null) return false;
  frame._open(_Panel.profile, player: user, mode: mode);
  return true;
}

/// The same profile where no COM page is behind it (a report's channel, an old game's scoreboard): over what's open,
/// or as its own page on a phone.
void showComProfile(BuildContext context, AppState state, String groupId, User user, {int? mode}) {
  if (openComProfile(context, user, mode: mode)) return;
  final member = state.group?.memberById(user.id) ?? user;
  Widget profile(BuildContext page, [Animation<double>? sliding]) =>
      _ComProfile(state, groupId, null, mode ?? 5, () => Navigator.pop(page), member: member, sliding: sliding);
  if (MediaQuery.sizeOf(context).width < 820) {
    late final SwipeBackRoute<void> route;
    route = SwipeBackRoute<void>(builder: (page) => Scaffold(body: profile(page, route.animation)));
    Navigator.push(context, route);
  } else {
    showAppDialog<void>(
      context: context,
      builder: (page) => Dialog(
        backgroundColor: pageDialogColor,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(28),
        child: profile(page),
      ),
    );
  }
}

/// On a phone a COM channel is a page of its own: back to the list first, so [channel] opens over that.
void _openFromCom(BuildContext context, AppState state, TextChannel channel) {
  final navigator = Navigator.of(context);
  final root = navigator.overlay?.context;
  if (root == null) return;
  if (MediaQuery.sizeOf(root).width < 820) navigator.popUntil((route) => route.isFirst);
  openChannel(root, state, channel);
}

class ComView extends StatefulWidget {
  const ComView(this.state, this.groupId, {this.kind = 'com', this.showBack = false, super.key});
  final AppState state;
  final String groupId, kind;
  final bool showBack;

  @override
  State<ComView> createState() => _ComViewState();
}

class _ComViewState extends State<ComView> {
  final _watch = ValueNotifier(windowShown.value);
  // A game covering the app (or another tab) should not stop an active ready
  // check or silence the match-found alert. Idle panels still pause when covered.
  void _syncVisibility() => _watch.value = windowShown.value || state.comWatch.keepsGoing(data);

  late final VisibleTimer timer;
  late final VisibleTimer offerTimer;
  ComState? data;
  Object? error;
  String Function(AppLocalizations)? summary;
  bool busy = false, polling = false, gift = false;
  // Between pressing Find a match and the server's answer.
  bool joining = false;
  ComCue? queueMotion;
  Timer? rankCue;
  // The sound of a game that ended while you were still in it. It and the results wait until you're back in the app.
  ComCue? resultCue;
  // The game whose results still have to play their animation.
  String? freshResult;
  int revision = 0, mode = 5;
  DateTime? deadline, joinDeadline, walkoutDeadline, timeout;
  Future<List<ComResult>>? history;
  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.comWatch.opened(_refresh);
    _refresh();
    windowShown.addListener(_syncVisibility);
    windowActive.addListener(_playResult);
    timer = VisibleTimer(_watch, const Duration(seconds: 4), () {
      if (!state.comWatch.skipCheck()) _refresh();
    }, refreshOnResume: true);
    offerTimer = VisibleTimer(
      _watch,
      const Duration(seconds: 1),
      _refresh,
      initialVisibility: false,
      refreshOnResume: true,
    );
  }

  @override
  void dispose() {
    state.comWatch.closed(_refresh); // it checks on a search from here
    rankCue?.cancel();
    timer.dispose();
    offerTimer.dispose();
    windowShown.removeListener(_syncVisibility);
    windowActive.removeListener(_playResult);
    _watch.dispose();
    super.dispose();
  }

  // A slow poll must never replace a newer join, leave or match result.
  Future<void> _refresh() async {
    if (busy || polling) return;
    polling = true;
    final version = revision;
    try {
      final active = data?.queued != null || data?.party.isNotEmpty == true;
      final status = await state.comWatch.send(widget.groupId, active ? {'action': 'pulse'} : null);
      if (!mounted || version != revision || (error == null && identical(status, data))) return;
      if (_sameAsShown(status)) {
        // The search goes on elsewhere too, with the newest countdown.
        state.comWatch.follow(widget.groupId, status, target: _playTarget());
        queueMotion = null;
        _syncVisibility();
      } else {
        _apply(status);
      }
    } catch (e) {
      if (mounted && version == revision) setState(() => error = e);
    } finally {
      polling = false;
    }
  }

  // What the page shows that isn't in COM's own answers (who's online, names, new messages in the chats) and whose it
  // is, as it was when it was last drawn. On a phone nothing else draws the page again for those.
  List<Object?> _drawnWith = const [];
  List<Object?> get _around => [state.rev, state.group, namesTurn, state.api.token];

  /// Whether drawing the page again for [next] would show the same: in a search, a party or a game each check gives a
  /// new answer, mostly with only the time that's left changed, and the countdowns run by themselves.
  bool _sameAsShown(ComState next) {
    final now = DateTime.now();
    bool same(DateTime? shown, int? seconds) =>
        shown == null || seconds == null || (shown.difference(now).inMilliseconds - seconds * 1000).abs() < 1500;
    return error == null &&
        data?.sameBut(next) == true &&
        same(deadline, next.secondsLeft) &&
        same(joinDeadline, next.match?.joinSeconds) &&
        same(walkoutDeadline, next.match?.walkoutSeconds) &&
        listEquals(_drawnWith, _around);
  }

  void _apply(ComState next, {String? action}) {
    final old = data;
    final cue = state.comWatch.cues.change(old, next, action: action, play: widget.kind == 'com');
    state.comWatch.follow(widget.groupId, next, target: _playTarget(), cue: cue);
    queueMotion = cue;
    final ended = next.result?.matchId != old?.result?.matchId;
    if (ended) {
      rankCue?.cancel();
      resultCue = cue;
      freshResult = const [ComCue.win, ComCue.loss, ComCue.missed, ComCue.cheater].contains(cue)
          ? next.result?.matchId
          : null;
    } else if (cue != null) {
      Sounds.instance.matchmaking(cue);
    }
    // Whoever accepted searches on when someone else didn't.
    final searchesOn = old?.offer?.voting == false && next.queued != null;
    if ((cue == ComCue.cancelled || searchesOn) && !next.paused) {
      showMessage(context, context.l10n.comReadyCancelled);
    }
    timer.shown = next.offer == null;
    offerTimer.shown = next.offer != null;
    if ((old?.match != null && next.match == null) || _ratingsChanged(old?.queues, next.queues)) {
      history = null;
      state.profileCards.invalidate();
    }
    if (next.queued != null || next.match != null || next.offer != null || next.result != null) {
      summary = null;
    } else if (old?.queued != null && !busy && !next.paused) {
      summary = (strings) => strings.comEnded;
    }
    joinDeadline = next.match?.joinSeconds == null
        ? null
        : DateTime.now().add(Duration(seconds: next.match!.joinSeconds!));
    walkoutDeadline = next.match?.walkoutSeconds == null
        ? null
        : DateTime.now().add(Duration(seconds: next.match!.walkoutSeconds!));
    timeout = next.cooldown == 0 ? null : DateTime.now().add(Duration(seconds: next.cooldown));
    deadline = next.secondsLeft == null ? null : DateTime.now().add(Duration(seconds: next.secondsLeft!));
    setState(() {
      if (next.result != null && (old == null || next.result!.matchId != old.result?.matchId)) {
        mode = next.result!.size;
      }
      if (next.queued != null) mode = next.queued!;
      if (next.party.length > mode && next.queued == null) mode = next.party.length <= 2 ? 2 : 5;
      data = next;
      error = null;
    });
    _playResult();
    _syncVisibility();
    _showGift();
    final starts = old != null && old.match == null && next.match != null;
    if (cue == ComCue.found || starts) _uncover();
    if (starts) _showPlay();
  }

  /// The Christmas banner you got for opening COM today: once, when nothing else needs you here.
  Future<void> _showGift() async {
    final next = data, christmas = next?.christmas;
    final banner = christmas?.today;
    if (gift || banner == null || !windowShown.value || ModalRoute.of(context)?.isCurrent != true) return;
    if (next!.offer != null || next.match != null || next.queued != null || !state.comGiftDue(banner)) return;
    // Its picture may be a newer app's.
    final shown = comBannerOf(banner);
    if (shown.id != banner) return;
    gift = true;
    state.comGiftShown(banner);
    // The page has to be there first: this may be its first answer.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      await showAppDialog<void>(context: context, builder: (_) => _ComGift(state, widget.groupId, shown, christmas!));
    }
    gift = false;
  }

  /// A match found, or its game starting, while Settings or another page covers this one: back to it.
  void _uncover() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive || route.isCurrent || UnsavedWork.open) return;
    Navigator.of(context).popUntil((r) => r == route);
  }

  TextChannel? get _play {
    final group = state.group;
    return group?.id == widget.groupId ? group!.channels.where((c) => c.kind == 'com').firstOrNull : null;
  }

  // Null while the server on screen has changed already: the watch then keeps the one it had.
  String? _playTarget() => _play == null ? null : 'group:${widget.groupId}:${_play!.id}';

  /// A game that starts while Rank Leaderboards or History is open: to Play, with the room and its join deadline.
  void _showPlay() {
    if (widget.kind != 'com-ranks' && widget.kind != 'com-history') return;
    final play = _play;
    if (play == null) return;
    // On a phone this is a page of its own: don't close one that had to stay open over it.
    if (MediaQuery.sizeOf(context).width < 820 && ModalRoute.of(context)?.isCurrent != true) return;
    _openFromCom(context, state, play);
  }

  void _playResult() {
    final cue = resultCue, current = data;
    if (cue == null || current == null || !windowActive.value) return;
    setState(() => resultCue = null);
    Sounds.instance.matchmaking(cue);
    if (freshResult == null) return;
    // With the badge on the results, after the sound of the result itself.
    if (ComCues.rank(current) case final rank?) {
      rankCue = Timer(
        Duration(milliseconds: (RecapScene.rankAt * 1000).round()),
        () => Sounds.instance.matchmaking(rank),
      );
    }
  }

  // Match known API messages without altering protocol values or custom text.
  String _errorText(Object error) {
    if (error is! ApiException) return error.toString();
    final strings = context.l10n;
    if (error.connectionFailed) return strings.connectionError;
    if (error.players.isNotEmpty) {
      final count = error.players.length;
      final names = error.players.map((p) => state.group?.nameOf(p) ?? shownName(p)).join(', ');
      switch (error.message) {
        case 'A party member is unavailable.':
          return strings.comMembersUnavailable(count, names);
        case 'Your party has a matchmaking timeout.':
          return strings.comMembersTimeout(count, names);
        case 'Critical Ops accounts have to be at least a month old to play COM.':
          return strings.comMembersTooNew(count, names);
        case 'That Critical Ops player is already playing.':
          return strings.comMemberPlaying(names);
      }
    }
    return switch (error.message) {
      'Choose a valid COM action.' => strings.comInvalid,
      'COM is unavailable here.' => strings.comUnavailable,
      'Matchmaking is paused.' => strings.comPaused,
      'Only the server’s owner can do that.' => strings.comForbidden,
      'You’re muted in this server.' => strings.comMuted,
      'Choose 5v5, 2v2 or 1v1.' => strings.comMode,
      'Leave your current queue or finish the match first.' => strings.comFinish,
      'Only the party leader can do that.' => strings.comPartyControl,
      'Only your party leader can start a search.' => strings.comOnlyLeader,
      'Your party is too large for this queue.' => strings.comLarge,
      'A party member is unavailable.' => strings.comMember,
      'A match already started.' => strings.comStarted,
      'This match has ended.' => strings.comOver,
      'Only the captains can do that.' => strings.comCaptains,
      'Only the host can share the room once.' => strings.comOnlyHost,
      'Choose a match result.' => strings.comPick,
      'Leave the queue or finish the match before changing parties.' => strings.comBeforeChange,
      'Choose another player.' => strings.comOther,
      'That player isn’t available for a party.' => strings.comUnavailablePlayer,
      'A party holds up to five players.' => strings.comCapacity,
      'Cancel a pending invitation first.' => strings.comCancelPending,
      'That invitation has expired.' => strings.comExpired,
      'Enter your Critical Ops name.' => strings.comGameName,
      'Critical Ops is unavailable. Try again shortly.' => strings.comGameBusy,
      'Critical Ops player not found.' => strings.comGameMissing,
      'Every party member needs a Critical Ops name.' => strings.comNeedNames,
      'That Critical Ops player is already playing.' => strings.comGameTaken,
      'Your party has a matchmaking timeout.' => strings.comTimeoutError,
      'Critical Ops accounts have to be at least a month old to play COM.' => strings.comAccountTooNew,
      'Critical Ops controls this match.' => strings.comAutomatic,
      _ => error.message,
    };
  }

  Future<void> _act(
    String action, {
    int? size,
    bool? enabled,
    ComMatch? game,
    String? matchId,
    Object? vote,
    String? lobby,
    String? password,
    String? other,
  }) async {
    if (!mounted || busy) return;
    revision++;
    setState(() {
      busy = true;
      joining = action == 'joinReady';
    });
    try {
      final next = await state.comWatch.send(widget.groupId, {
        'action': action,
        'other': ?other,
        'enabled': ?enabled,
        'size': ?size,
        'matchId': ?(matchId ?? game?.id),
        'vote': ?vote,
        'lobby': ?lobby,
        'password': ?password,
      });
      if (mounted) _apply(next, action: action);
    } catch (e) {
      if (mounted) showError(context, _errorText(e));
    } finally {
      if (mounted) setState(() => busy = joining = false);
    }
  }

  Future<void> _voice(ComMatch game) async {
    if (game.size == 1 || game.roomId == null || game.roomName == null) return;
    if (state.askBeforeJoining && !await confirmJoinVoice(context, state, game.roomName!)) return;
    if (!mounted || state.group?.id != widget.groupId || data?.match?.id != game.id) return;
    final room = VoiceRoom(game.roomId!, game.roomName!, [], const {}, null, 0, game.size);
    await state.joinVoice(room, keepChannel: true);
    if (mounted && state.voice.error != null) showError(context, state.voice.error!);
  }

  Future<void> _depart() async {
    // Hang up first: the server takes whoever leaves the party out of its voice, which reads as being removed.
    final room = data?.partyVoiceId;
    if (room != null && state.voice.roomId == room) await state.voice.leave();
    await _act('depart');
  }

  Future<void> _publish(ComMatch game) async {
    final name = TextEditingController(), pass = TextEditingController();
    final details = await showAppDialog<(String, String)>(
      context: context,
      builder: (context) => DisposeWith(
        [name, pass],
        child: AlertDialog(
          title: Text(context.l10n.comShare),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.comShareHint),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                autofocus: true,
                maxLength: 40,
                obscureText: state.streamerMode.value,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: context.l10n.comCode),
              ),
              TextField(
                controller: pass,
                maxLength: 32,
                obscureText: state.streamerMode.value,
                autocorrect: false,
                decoration: InputDecoration(labelText: context.l10n.comPassword),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
            ValueListenableBuilder(
              valueListenable: name,
              builder: (_, value, _) => FilledButton(
                onPressed: value.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, (value.text.trim(), pass.text.trim())),
                child: Text(context.l10n.comShareRoom),
              ),
            ),
          ],
        ),
      ),
    );
    if (details != null) await _act('lobby', game: game, lobby: details.$1, password: details.$2);
  }

  Future<void> _identify(ComState current) async {
    final field = TextEditingController(text: current.gameName);
    final name = await showAppDialog<String>(
      context: context,
      builder: (context) => DisposeWith(
        [field],
        child: AlertDialog(
          title: Text(context.l10n.comGameName),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.comGameHint),
              const SizedBox(height: 14),
              TextField(
                controller: field,
                autofocus: true,
                autocorrect: false,
                maxLength: 40,
                onSubmitted: (s) {
                  if (s.trim().isNotEmpty) Navigator.pop(context, s.trim());
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, field.text.trim()), child: Text(context.l10n.save)),
          ],
        ),
      ),
    );
    if (!mounted || name == null || name.isEmpty || busy) return;
    revision++;
    setState(() => busy = true);
    try {
      final next = await state.api.comPlayer(widget.groupId, name);
      if (mounted) _apply(next);
    } catch (e) {
      if (mounted) showError(context, _errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _drawnWith = _around;
    final offer = data?.offer;
    if (offer != null) {
      return SafeArea(
        child: _ReadyScreen(
          offer,
          busy,
          error == null ? null : _errorText(error!),
          (action, vote) => _act(action, matchId: offer.id, vote: vote),
          key: ValueKey((offer.id, offer.voting)),
        ),
      );
    }
    return _ComFrame(
      state,
      widget.groupId,
      data,
      mode,
      busy,
      (action, id) => _act(action, other: id),
      (enabled) => _act('setMatchmaking', enabled: enabled),
      _body,
    );
  }

  Widget _body(Widget? controls, VoidCallback matchChat, bool wide) {
    final current = data;
    final group = state.group;
    final match = current?.match;
    final strings = context.l10n;
    final selected = current?.queues.where((q) => q.size == (current.queued ?? mode)).firstOrNull;
    final past = widget.kind == 'com-history';
    final ranks = widget.kind == 'com-ranks';
    final tickets = widget.kind == 'com-ticket';
    // Your game, its results and your party are only on Play.
    final play = !past && !ranks && !tickets;
    final recap = current?.result;
    // The staff log stays open during your own games and results.
    if (widget.kind == 'com-log') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showBack || controls != null)
            Row(
              children: [
                if (widget.showBack) const BackButton(),
                // Six buttons and Back don't fit side by side on the narrowest phones.
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(fit: BoxFit.scaleDown, child: controls),
                  ),
                ),
              ],
            ),
          Expanded(
            child: current == null && error == null
                ? const Center(child: CircularProgressIndicator())
                : current?.canReview == true
                ? _ComStaff(state, widget.groupId)
                : Center(child: Text(error == null ? strings.comUnavailable : _errorText(error!))),
          ),
        ],
      );
    }
    if (play && match == null && current?.queued == null && recap != null && recap.showRecap) {
      return _ComRecap(
        state,
        recap,
        busy ? null : () => _act('dismissResult', matchId: recap.matchId),
        ranks: current!.resultRanks,
        animate: freshResult == recap.matchId,
        waiting: resultCue != null,
        shown: () => freshResult = null,
        key: ValueKey(recap.matchId),
      );
    }
    // Leave the page background to Destinova, including its glass and seasonal effects.
    return LayoutBuilder(
      builder: (context, space) {
        final tall = wide && space.maxHeight >= 930;
        final split =
            controls != null && space.maxWidth < (widget.showBack ? 488 : 414) + (current?.canManage == true ? 50 : 0);
        final inset = wide ? (space.maxWidth * .046).clamp(24.0, 98.0) : 16.0;
        final maxWidth = !play || match != null ? 1120.0 : (space.maxHeight * 1.4).clamp(900.0, 1660.0);
        final vertical = tall
            ? 38.0
            : split
            ? 6.0
            : 18.0;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal: math.max(inset, (space.maxWidth - maxWidth) / 2),
                vertical: vertical,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            if (widget.showBack) const BackButton(),
                            ServerAvatar(
                              widget.groupId,
                              'COM',
                              icon: group?.icon,
                              square: true,
                              size: tall
                                  ? 62
                                  : wide
                                  ? 50
                                  : 42,
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'COM',
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: tall ? 32 : 24,
                                      height: 1.1,
                                      letterSpacing: 1.5,
                                      fontWeight: FontWeight.w900,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                  if (controls == null || space.maxWidth > 458 || ranks || past || tickets)
                                    Text(
                                      past
                                          ? strings.comHistory
                                          : ranks
                                          ? strings.comBoards
                                          : tickets
                                          ? strings.comReports
                                          : strings.comMatchmaking,
                                      style: tall ? _hint.copyWith(fontSize: 16) : _hint,
                                    ),
                                ],
                              ),
                            ),
                            if (!split && controls != null) controls,
                            if (group != null)
                              IconButton.filledTonal(
                                style: wide ? IconButton.styleFrom(minimumSize: Size.square(tall ? 50 : 42)) : null,
                                tooltip: strings.comInvite,
                                icon: const Icon(Icons.person_add_alt),
                                onPressed: () => showInvite(context, state, group),
                              ),
                          ],
                        ),
                        if (split) Align(alignment: Alignment.centerRight, child: controls),
                        SizedBox(height: tall ? 34 : 18),
                        if (error != null)
                          Row(
                            children: [
                              Expanded(
                                child: Text(_errorText(error!), style: const TextStyle(color: danger)),
                              ),
                              TextButton(onPressed: _refresh, child: Text(strings.retry)),
                            ],
                          ),
                        if (current == null && error == null) const Center(child: CircularProgressIndicator()),
                        if (play && match != null)
                          ..._game(match, matchChat)
                        else if (current != null && selected != null) ...[
                          if (!play) ...[
                            if (current.queued != null) _searching(current, selected, wide, tall),
                          ] else ...[
                            if (summary != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(summary!(strings), style: TextStyle(color: accent)),
                              ),
                            if (group != null) ..._party(context, current, group, selected, wide, tall),
                            if (current.queued != null)
                              _searching(current, selected, wide, tall)
                            else
                              _queueTransition(_modes(current, selected, wide, tall), selected.size, leaving: true),
                            SizedBox(height: tall ? 18 : 10),
                            Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 18,
                              runSpacing: 4,
                              children: [
                                _stat(Icons.sports_esports_outlined, strings.comLive('${current.liveMatches}')),
                                _stat(
                                  Icons.groups_outlined,
                                  strings.comTotal('${current.queues.fold(0, (n, q) => n + q.waiting)}'),
                                ),
                                _StreamerSwitch(state),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  if (tickets && current != null)
                    SliverToBoxAdapter(
                      child: _ComTickets(state, widget.groupId, staff: current.canReview, page: true),
                    ),
                  if (current != null && selected != null) ...[
                    if (past) _history(),
                    if (ranks) _Leaderboard(state.api, widget.groupId, state.user?.id, current.queues, _errorText),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _stat(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 17, color: mutedText),
      const SizedBox(width: 6),
      Flexible(child: Text(label, style: _hint)),
    ],
  );

  Widget _identity(ComState current) => Tooltip(
    message: context.l10n.comGameName,
    child: TextButton.icon(
      icon: const Icon(Icons.sports_esports_outlined, size: 18),
      style: TextButton.styleFrom(foregroundColor: mutedText),
      onPressed: busy ? null : () => _identify(current),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(current.gameName ?? context.l10n.comGameName, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 6),
          Icon(current.gameName == null ? Icons.add : Icons.edit_outlined, size: 14),
        ],
      ),
    ),
  );

  Widget _history() {
    final strings = context.l10n;
    return FutureBuilder<List<ComResult>>(
      future: history ??= state.api.comHistory(widget.groupId),
      builder: (context, snapshot) => SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Expanded(child: Text(strings.comHistory, style: _heading)),
                  IconButton(
                    tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
                    icon: const Icon(Icons.refresh),
                    onPressed: () => setState(() => history = null),
                  ),
                ],
              ),
            ),
          ),
          if (snapshot.hasError)
            SliverToBoxAdapter(child: Text(_errorText(snapshot.error!)))
          else if (!snapshot.hasData)
            const SliverToBoxAdapter(child: LinearProgressIndicator())
          else if (snapshot.data!.isEmpty)
            SliverToBoxAdapter(child: _panel([Text(strings.comEmptyHistory, style: _hint)]))
          else
            SliverList.builder(
              itemCount: snapshot.requireData.length,
              itemBuilder: (_, i) => _historyEntry(snapshot.requireData[i]),
            ),
        ],
      ),
    );
  }

  Widget _historyEntry(ComResult r) {
    final strings = context.l10n;
    final title = switch (r.outcome) {
      'reverted' => strings.comReverted,
      'refund' => strings.comRefund,
      'adjusted' => strings.comAdjusted,
      'win' => strings.comVictory,
      'loss' => strings.comDefeat,
      'failed' => strings.comAutoFail,
      'missed' => strings.comMissed,
      'void' => _closed(strings, r),
      _ => strings.comNoRating,
    };
    final locale = MaterialLocalizations.of(context);
    final date = r.ended == null ? null : DateTime.fromMillisecondsSinceEpoch(r.ended!);
    return _panel(
      [
        _pastGame(
          state,
          r,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (date != null)
                Text(
                  '${locale.formatShortDate(date)}  ·  ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                  style: _hint,
                ),
              Text(
                ['${r.size}v${r.size}', title, ?_walkout(strings, r), if (r.scores.isNotEmpty) r.scores.join(' – '), ?r.map].join('  ·  '),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (r.rating != null && r.delta != null)
                Text(
                  '${strings.comEloValue('${r.rating}')}   (${r.delta! > 0 ? '+' : ''}${r.delta})',
                  style: TextStyle(
                    color: r.delta! < 0
                        ? danger
                        : r.delta! > 0
                        ? accent
                        : mutedText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if ([r.kills, r.deaths, r.assists, r.damage].any((n) => n != null))
                Text(
                  strings.comGameStats(
                    '${r.kills ?? '–'}',
                    '${r.deaths ?? '–'}',
                    '${r.assists ?? '–'}',
                    '${r.damage ?? '–'}',
                  ),
                  style: _hint,
                ),
              if (_roundStats(strings, r) case final line?) Text(line, style: _hint),
            ],
          ),
        ),
      ],
      tone: r.outcome == 'win'
          ? accent
          : r.outcome == 'missed'
          ? danger
          : null,
    );
  }

  static const _heading = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);
  static const _hint = TextStyle(color: mutedText, height: 1.4, fontSize: 13);

  Widget _panel(List<Widget> children, {Color? tone}) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: tone == null ? surfaceColor : Color.alphaBlend(tone.withValues(alpha: .06), surfaceColor),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: tone?.withValues(alpha: .48) ?? lineColor),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );

  bool _leader(ComState current) => current.party.isEmpty || current.party.first.id == state.user?.id;

  List<User> _candidates(Group group, ComState current) {
    final exclude = {
      state.user?.id,
      for (final p in current.party) p.id,
      for (final p in current.pending) p.id,
      for (final p in state.blocked) p.id,
    };
    final buckets = List.generate(4, (_) => <User>[]);
    for (final user in group.members) {
      if (exclude.contains(user.id)) continue;
      final index = switch (state.statusOf(user)) {
        'online' => 0,
        'idle' => 1,
        'dnd' => 2,
        _ => 3,
      };
      buckets[index].add(user);
    }
    for (final bucket in buckets) {
      bucket.sort((a, b) => a.username.compareTo(b.username));
    }
    return [for (final bucket in buckets) ...bucket];
  }

  Future<void> _invite(BuildContext source, Group group, ComState current) async {
    final frame = source.findAncestorStateOfType<_ComFrameState>();
    bool inspect = false;
    final other = await showAppDialog<User>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.comInviteParty),
        insetPadding: const EdgeInsets.all(14),
        scrollable: true,
        content: SizedBox(
          width: 350,
          height: 360,
          child: _Directory(state, _candidates(group, current), (person, preview) {
            inspect = preview;
            Navigator.pop(context, person);
          }),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.close))],
      ),
    );
    if (!mounted || other == null) return;
    if (inspect) {
      frame?._open(_Panel.profile, player: other);
    } else {
      await _act('invite', other: other.id);
    }
  }

  List<Widget> _party(BuildContext source, ComState current, Group group, ComRank selected, bool wide, bool tall) {
    final lead = _leader(current);
    final me = state.user;
    final members = current.party.isEmpty && me != null ? [(id: me.id, username: me.username)] : current.party;
    final searching = current.queued != null;
    final canInvite = lead && !searching && members.length + current.pending.length < 5;
    final invite = canInvite && !busy ? () => _invite(source, group, current) : null;
    final strings = context.l10n;
    return [
      Container(
        clipBehavior: wide ? Clip.none : Clip.antiAlias,
        margin: EdgeInsets.only(bottom: wide ? 20 : 14),
        decoration: wide
            ? const BoxDecoration()
            : BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.45,
                  center: const Alignment(0, -.2),
                  colors: [Color.alphaBlend(accent.withValues(alpha: .115), surfaceColor), surfaceColor],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: lineColor),
              ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 16, top: 5, right: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.comParty('${members.length}'),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: tall
                            ? 19
                            : wide
                            ? 16
                            : 14,
                      ),
                    ),
                  ),
                  if (wide && current.partyVoiceId != null)
                    _PartyVoice(state, widget.groupId, current.partyVoiceId!, size: tall ? 18 : null),
                  if (canInvite)
                    TextButton.icon(
                      icon: Icon(Icons.add, size: tall ? 22 : 18),
                      label: Text(strings.comAdd, style: tall ? const TextStyle(fontSize: 18) : null),
                      onPressed: invite,
                    ),
                  if (current.party.isNotEmpty && !searching)
                    IconButton(
                      tooltip: lead ? strings.comDisband : strings.comLeave,
                      icon: const Icon(Icons.logout, size: 19),
                      onPressed: busy ? null : _depart,
                    ),
                  if (searching) const SizedBox(height: 40),
                ],
              ),
            ),
            ComLineup(
              state,
              group,
              members,
              current,
              selected,
              invite,
              manage: lead && !busy && !searching ? (action, other) => _act(action, other: other) : null,
            ),
            // No space for it beside the other buttons on a phone.
            if (!wide && current.partyVoiceId != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: _PartyVoice(state, widget.groupId, current.partyVoiceId!),
              ),
            if ((!lead && !searching) || current.pending.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Column(
                  children: [
                    if (!lead && !searching) Text(strings.comLeaderStarts, style: _hint),
                    if (current.pending.isNotEmpty) Text(strings.comDuration, style: _hint),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _meter(ComRank q, Color tone, [int? filled]) => Row(
    children: [
      for (var i = 0; i < q.size * 2; i++)
        Expanded(
          child: Container(
            margin: EdgeInsets.only(right: i == q.size - 1 ? 5 : 2),
            height: 5,
            decoration: BoxDecoration(
              color: i < (filled ?? q.waiting) ? tone : Colors.white12,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
    ],
  );

  Widget _modes(ComState current, ComRank selected, bool wide, bool tall) {
    final strings = context.l10n;
    final canStart =
        !current.paused &&
        current.readyCheck &&
        !busy &&
        _leader(current) &&
        selected.size >= current.party.length;
    final identify = current.autoHost && current.gameName == null;
    final waitingForNames = current.autoHost && current.needsNames && !identify;
    // The party member whose timeout it is, when it isn't yours.
    final blocked = current.party.where((p) => p.id == current.timeoutPlayer).firstOrNull?.username;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                strings.comTypes,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: tall ? 20 : 16),
              ),
            ),
            if (current.autoHost && !identify)
              Expanded(
                child: Align(alignment: Alignment.centerRight, child: _identity(current)),
              ),
            Tooltip(
              message: [
                if (current.autoHost) ...[strings.comRatedHint, strings.comJoinRule] else strings.comElo,
                strings.comPartyEloHint,
                strings.comBoostHint,
              ].join('\n'),
              triggerMode: TooltipTriggerMode.tap,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.info_outline, color: mutedText, size: 18),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        LayoutBuilder(
          builder: (context, space) {
            final narrow = space.maxWidth < 590;
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, q) in current.queues.indexed) ...[
                    if (i != 0) SizedBox(width: narrow ? 6 : 12),
                    Expanded(child: _mode(q, q == selected, q.size < current.party.length, narrow, wide, tall)),
                  ],
                ],
              ),
            );
          },
        ),
        if (current.boost case final boost?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              '${_boostText(strings, boost.elo, boost.xp)} · ${strings.comBoostUntil(_dateTime(context, boost.until))}',
              textAlign: TextAlign.center,
              style: TextStyle(color: accent, fontWeight: FontWeight.w700),
            ),
          ),
        if (current.paused)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
              liveRegion: true,
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Icon(Icons.pause_circle_outline_rounded, color: accent, size: 20),
                  Text(
                    strings.comPaused,
                    style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          )
        else if (!current.readyCheck)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(strings.comWaitingServer, style: _hint, textAlign: TextAlign.center),
          ),
        if (identify)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(strings.comGameHint, textAlign: TextAlign.center, style: _hint),
          ),
        if (waitingForNames)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(strings.comNeedNames, style: _hint),
          ),
        if (selected.size < current.party.length)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(strings.comLarge, style: _hint),
          ),
        SizedBox(height: tall ? 32 : 18),
        Center(
          child: SizedBox(
            width: wide ? 520 : 350,
            child: joining
                ? _SearchingButton(strings.comSearching(selected.mode), wide: wide, tall: tall)
                : timeout != null && !identify
                ? _TimeoutButton(
                    blocked == null
                        ? strings.comCantSearch
                        : strings.comPlayerCantSearch(state.group?.nameOf(blocked) ?? shownName(blocked)),
                    timeout!,
                    reason: blocked != null
                        ? null
                        : current.timeoutReason == null
                        ? strings.comStaffNoShow
                        : _reason(strings, current.timeoutReason!),
                    wide: wide,
                    tall: tall,
                  )
                : FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: Size(0, _findHeight(wide, tall)),
                      shape: wide ? _findShape : null,
                    ),
                    icon: Icon(identify ? Icons.sports_esports_outlined : Icons.search_rounded, size: 22),
                    label: Text(
                      identify ? strings.comGameName : strings.comFind,
                      style: _findText(wide, tall),
                      textAlign: TextAlign.center,
                    ),
                    onPressed: busy
                        ? null
                        : identify
                        ? () => _identify(current)
                        : canStart && !waitingForNames
                        ? () => _act('joinReady', size: selected.size)
                        : null,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _mode(ComRank q, bool chosen, bool tooBig, bool narrow, bool wide, bool tall) {
    final strings = context.l10n;
    final radius = BorderRadius.circular(wide ? 10 : 15);
    final tone = chosen ? accent : mutedText;
    final title = q.placed ? q.title : strings.comUnranked;
    return _ComChoice(
      selected: chosen,
      radius: radius,
      onTap: busy || tooBig
          ? null
          : () {
              if (mode != q.size) Sounds.instance.matchmaking(ComCue.mode);
              setState(() => mode = q.size);
            },
      child: Padding(
        padding: EdgeInsets.all(
          narrow
              ? 9
              : tall
              ? 22
              : 15,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (!narrow) ...[
                  Icon(
                    q.size == 5
                        ? Icons.groups_rounded
                        : q.size == 2
                        ? Icons.group_rounded
                        : Icons.person_rounded,
                    color: tone,
                    size: 23,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      q.mode,
                      style: TextStyle(
                        fontSize: narrow
                            ? 20
                            : tall
                            ? 31
                            : 23,
                        height: 1.15,
                        color: chosen ? accent : null,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                MotionIcon(
                  tooBig
                      ? Icons.lock_outline
                      : chosen
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: chosen ? accent : Colors.white38,
                  size: narrow ? 15 : 19,
                ),
              ],
            ),
            const SizedBox(height: 9),
            Row(
              children: [
                ComEmblem.of(
                  q,
                  size: narrow
                      ? 20
                      : tall
                      ? 34
                      : 24,
                ),
                SizedBox(width: narrow ? 4 : 8),
                Expanded(
                  child: narrow
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                strings.comEloValue('${q.rating}'),
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                              Text(title, style: const TextStyle(fontSize: 11, color: mutedText)),
                            ],
                          ),
                        )
                      : Text(
                          strings.comRating('${q.rating}', title),
                          style: TextStyle(fontSize: tall ? 16 : 13, fontWeight: FontWeight.w600),
                        ),
                ),
              ],
            ),
            const Spacer(),
            const SizedBox(height: 16),
            _meter(q, tone),
            const SizedBox(height: 7),
            Text(
              tooBig
                  ? strings.comTooBig
                  : narrow
                  ? strings.comQueued('${q.waiting}')
                  : strings.comModeStats('${q.waiting}', '${q.size * 2}'),
              style: _hint.copyWith(
                fontSize: narrow
                    ? 11
                    : tall
                    ? 15
                    : 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searching(ComState current, ComRank q, bool wide, bool tall) {
    // Not everyone in the queue: most may be too far off in Elo to play with you.
    final fill = current.fill;
    final needed = 2 * q.size - (fill ?? q.waiting);
    final panel = _panel([
      _SearchingButton(context.l10n.comSearching(q.mode), deadline: deadline, wide: wide, tall: tall),
      const SizedBox(height: 18),
      Semantics(
        liveRegion: true,
        child: Text(
          fill == null ? context.l10n.comCount('${q.waiting}') : context.l10n.comMatchFill('$fill', '${q.size * 2}'),
          style: TextStyle(color: accent, fontSize: 30, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(height: 10),
      _meter(q, accent, fill),
      const SizedBox(height: 8),
      Text(
        needed > 0 ? context.l10n.comNeeded('$needed', '${q.size * 2}') : context.l10n.comBalanced('${q.size}'),
        style: _hint,
      ),
      const SizedBox(height: 12),
      Text(
        current.range == null ? context.l10n.comOpen : context.l10n.comRange('${current.range}'),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      Text(context.l10n.comSearchAway, style: _hint),
      const SizedBox(height: 14),
      OutlinedButton(onPressed: busy ? null : () => _act('leave'), child: Text(context.l10n.comLeaveQueue)),
    ], tone: accent);
    return _queueTransition(panel, q.size);
  }

  Widget _queueTransition(Widget panel, int size, {bool leaving = false}) {
    return MotionIn(
      key: leaving ? const ValueKey('com-leave') : ValueKey(('com-search', size)),
      onMount: queueMotion == (leaving ? ComCue.leaving : ComCue.searching),
      rise: leaving ? -12 : 12,
      child: panel,
    );
  }

  List<Widget> _game(ComMatch m, VoidCallback matchChat) {
    final side = _sideName(context.l10n, m.team);
    final host = m.players.firstWhere((p) => p.captain && p.team == 'A');
    final mine = m.team == 'A' ? m.voteA : m.voteB;
    String result(String? v) => v == null
        ? context.l10n.comPending
        : v == 'void'
        ? context.l10n.comVoid
        : _sideName(context.l10n, v);
    return [
      Text(context.l10n.comStartingSide('${m.size}v${m.size}', side), style: _heading),
      const SizedBox(height: 12),
      if (m.map != null) ...[
        Row(
          children: [
            _mapPreview(m.map!, width: 112),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                [?m.mode, ?m.map].join('  ·  '),
                style: TextStyle(color: accent, fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (m.chatId != null)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.forum_outlined, size: 18),
            onPressed: matchChat,
            label: Text(context.l10n.comMatchChat),
          ),
        ),
      if (m.size > 1 && m.roomId != null && m.chatId != null) const SizedBox(height: 8),
      if (m.size > 1 && m.roomId != null)
        ListenableBuilder(
          listenable: state.voice,
          builder: (context, _) {
            final connected = state.voice.connected && state.voice.roomId == m.roomId;
            return FilledButton.icon(
              icon: Icon(connected ? Icons.graphic_eq : Icons.headset_mic_outlined),
              label: Text(connected ? context.l10n.comVoiceConnected(side) : context.l10n.comVoiceJoin(side)),
              onPressed: connected || state.voice.connecting ? null : () => _voice(m),
            );
          },
        ),
      const SizedBox(height: 14),
      _panel([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(context.l10n.comRoom, style: const TextStyle(fontWeight: FontWeight.w700)),
            _StreamerSwitch(state),
          ],
        ),
        const SizedBox(height: 6),
        if (m.autoHost) ...[
          if (m.scores.length == 2) Text(m.scores.join(' – '), style: _heading),
          Text(
            m.team == 'A' ? context.l10n.comCoalition : context.l10n.comBreach,
            style: TextStyle(color: accent, fontWeight: FontWeight.w700),
          ),
          Text(context.l10n.comAutomatic, style: _hint),
        ],
        if (m.lobby != null) ...[
          Text(context.l10n.comCustom, style: _hint),
          _RoomDetail(state, m.lobby!, (v) => '${context.l10n.comRoomLabel}  ·  $v'),
          if (m.password != null)
            _RoomDetail(state, m.password!, (v) => '${context.l10n.password}  ·  $v', password: true),
        ] else if (m.autoHost)
          Text(context.l10n.comAutoRoom, style: _hint)
        else if (m.host) ...[
          Text(context.l10n.comHost, style: _hint),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: busy ? null : () => _publish(m), child: Text(context.l10n.comShareDetails)),
        ] else
          Text(context.l10n.comWait(shownName(host.username)), style: _hint),
      ]),
      if (walkoutDeadline != null)
        _panel([
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    m.walkoutTeam == m.team ? context.l10n.comTeamGone : context.l10n.comOpponentsGone,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _Countdown(walkoutDeadline!),
            ],
          ),
        ], tone: m.walkoutTeam == m.team ? danger : accent),
      if (m.autoHost && m.lobby != null)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      m.players.any((p) => p.joined == null)
                          ? context.l10n.comUnknown
                          : context.l10n.comArrivals(
                              '${m.players.where((p) => p.joined == true).length}',
                              '${m.players.length}',
                            ),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (joinDeadline != null) _Countdown(joinDeadline!),
                ],
              ),
              Text(
                joinDeadline != null
                    ? context.l10n.comJoinRule
                    : m.size == 5
                    ? context.l10n.comLeaverRule
                    : context.l10n.comLeaveRule,
                style: _hint,
              ),
            ],
          ),
        ),
      LayoutBuilder(
        builder: (_, space) => space.maxWidth >= 450
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _team(m, 'A')),
                  const SizedBox(width: 12),
                  Expanded(child: _team(m, 'B')),
                ],
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_team(m, 'A'), _team(m, 'B')]),
      ),
      if (m.closeVote case final ballot?)
        _panel([
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: busy || ballot.passed ? null : () => _act('closeMap', game: m, vote: !ballot.voted),
                icon: Icon(ballot.voted ? Icons.undo_rounded : Icons.how_to_vote_outlined, size: 18),
                label: Text(ballot.voted ? context.l10n.comWithdraw : context.l10n.comVoteClose),
              ),
              for (final (team, count) in [('A', ballot.a), ('B', ballot.b)])
                Text(
                  '${_sideName(context.l10n, team)}  $count/${ballot.needed}',
                  style: TextStyle(color: count >= ballot.needed ? accent : mutedText, fontWeight: FontWeight.w700),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            ballot.passed
                ? context.l10n.comCheckingAttendance
                : m.autoHost
                ? context.l10n.comCloseWaiting('${ballot.needed}', '${m.size}')
                : context.l10n.comCloseRule('${ballot.needed}', '${m.size}'),
            style: _hint,
          ),
        ]),
      if (m.lobby != null && !m.autoHost)
        _panel([
          Text(context.l10n.comResult, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(context.l10n.comSideVotes(result(m.voteA), result(m.voteB)), style: _hint),
          const SizedBox(height: 8),
          Text(m.voteA != null && m.voteB != null ? context.l10n.comDisagree : context.l10n.comChoose, style: _hint),
          if (m.captain) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final vote in ['A', 'B'])
                  ChoiceChip(
                    label: Text(result(vote)),
                    selected: mine == vote,
                    onSelected: busy ? null : (_) => _act('vote', game: m, vote: vote),
                  ),
              ],
            ),
          ],
        ]),
    ];
  }

  Widget _team(ComMatch m, String team) => _panel([
    Text(_sideLabel(context.l10n, team, m.team), style: const TextStyle(fontWeight: FontWeight.w700)),
    const SizedBox(height: 6),
    for (final p in m.players.where((player) => player.team == team))
      Builder(
        builder: (context) => InkWell(
          onTap: () => openComProfile(context, state.group?.memberById(p.id) ?? User(p.id, p.username), mode: m.size),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    p.gameName ?? p.username,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.id == state.user?.id ? accent : null),
                  ),
                ),
                if (m.autoHost)
                  Expanded(
                    child: Text(
                      p.joined == null
                          ? context.l10n.comUnknown
                          : p.joined!
                          ? context.l10n.comJoined
                          : context.l10n.comMissing,
                      textAlign: TextAlign.end,
                      style: _hint.copyWith(
                        color: p.joined == null
                            ? mutedText
                            : p.joined!
                            ? accent
                            : danger,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (!m.autoHost && p.captain) Text(context.l10n.comCaptain, style: _hint),
              ],
            ),
          ),
        ),
      ),
  ], tone: team == m.team ? accent : null);
}

class _Countdown extends StatefulWidget {
  const _Countdown(this.deadline, {this.text});
  final DateTime deadline;

  /// The words around the time. Without them, only the time.
  final String Function(String time)? text;
  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final clock = VisibleTimer(windowShown, const Duration(seconds: 1), () => setState(() {}));

  @override
  void initState() {
    super.initState();
    clock.shown = true;
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = math.max(0, (widget.deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil());
    String two(int n) => n.toString().padLeft(2, '0');
    final time = s >= 86400
        ? _span(context.l10n, s ~/ 3600 * 60)
        : s >= 3600
        ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}'
        : '${s ~/ 60}:${two(s % 60)}';
    return Text(
      widget.text?.call(time) ?? time,
      textAlign: TextAlign.center,
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
    );
  }
}
