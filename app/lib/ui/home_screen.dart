// The main screen. On a PC or tablet: groups on the left, the group's text channels and voice rooms next to them, and
// the open channel, voice room (or the member list) filling the rest, like Discord. On a phone: the channels and rooms
// list, with a voice bar along the bottom; a channel opens as its own page.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../api.dart';
import '../audio_mode.dart';
import '../avatars.dart' show Avatars;
import '../banners.dart' show bannerAspect;
import '../chat.dart' show ChannelChat;
import '../incoming_links.dart';
import '../main.dart';
import '../perf_context.dart';
import '../server_folders.dart';
import '../state.dart';
import '../voice.dart' show VoiceController, VoiceMember;
import '../web_address.dart';
import 'app_links.dart';
import 'chat_view.dart';
import 'custom_emoji.dart' show FolderPicture, ServerAvatar;
import 'custom_status.dart';
import 'dialogs.dart';
import 'dms_view.dart';
import 'friends_view.dart';
import 'group_turn.dart';
import 'inbox_view.dart';
import 'font_choices.dart' show appFontFamily, nameStyleOf;
import 'levels_view.dart';
import 'loading.dart';
import 'onboarding.dart' show offerOnboarding, showOnboarding;
import 'message_search.dart' show showMessageSearch, isFindKey, SearchShortcut, SearchResults, TwoThumbSwipeDown;
import 'privacy_dialog.dart';
import 'profile_card.dart' show canMoveIn, changeNickname, memberActions, moveToRoom;
import 'role_name.dart';
import 'server_banner.dart';
import 'server_dashboard.dart' show openServerDashboard, canSeeDashboard;
import 'server_settings.dart';
import 'device_menu.dart';
import 'settings_screen.dart';
import 'screen_share.dart' show LiveBadge;
import 'snowfall.dart';
import 'still_panel.dart';
import 'resize_edge.dart';
import 'theme.dart';
import 'tutorial.dart';
import 'swipe_back.dart';
import 'unsaved_work.dart';
import 'voice_view.dart';
import 'window_active.dart' show chatScrolling;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final _swipe = TwoThumbSwipeDown(_swipedDown);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_find);
    phonePages.addListener(_pageMoved);
    _swipe.start();
    unawaited(SearchShortcut.load());
    unawaited(SearchResults.load());
    // Wait for the welcome tour before presenting an invite over it. IncomingLinks keeps
    // the most recent link while the app starts or the person finishes signing in.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final state = AppScope.of(context);
      if (state.tutorialPending) await showTutorial(context);
      if (!mounted || !state.signedIn) return;
      if (!kIsWeb) {
        IncomingLinks.instance.listen(_openIncoming);
        return;
      }
      final link = startLink();
      if (link == null) return;
      replaceWebAddress('/app');
      await openAppLink(context, state, link);
    });
  }

  /// Dismiss Settings and other pages before opening the target inline or as a phone page.
  void _openFromNotification(String target) {
    if (!mounted) return;
    final state = AppScope.of(context);
    final navigator = Navigator.of(context);
    // The chat you left the app in: its page stays, with what you were writing in it.
    final open = state.chat;
    final onTop = open != null && !open.unavailable && chatPageOnTop(open);
    final parts = target.split(':');
    if (target.startsWith('dm:')) {
      final dm = state.dms.where((d) => d.id == target.substring(3)).firstOrNull;
      if (dm == null) return;
      if (onTop && open.channelId == dm.channelId) {
        open.reopened();
        state.openDmChat(dm);
        return;
      }
      navigator.popUntil((route) => route.isFirst);
      openDm(context, state, dm);
    } else if (onTop && open.isServer && parts.length > 2 && parts[1] == state.group?.id && parts[2] == open.channelId) {
      open.reopened();
      state.openTarget(target);
    } else {
      navigator.popUntil((route) => route.isFirst);
      state.openTarget(target, showChannel: (channel) {
        if (mounted) openChannel(context, state, channel);
      });
    }
  }

  /// COM found you a match, or its game starts: Play opens by itself. Over unsaved work there's only the card to
  /// accept the match on (call_banner.dart).
  void _openMatch(String target) {
    if (!UnsavedWork.open) _openFromNotification(target);
  }

  void _openIncoming(String address) {
    final link = incomingAppLink(address);
    if (link == null || !mounted) return;
    unawaited(openAppLink(context, AppScope.of(context), link));
  }

  AppState? _state;

  void _micError(String message) {
    if (mounted) showError(context, message);
  }

  void _screenSilent() {
    if (mounted) showError(context, context.l10n.shareNoSound);
  }

  @override
  void dispose() {
    if (_state?.showFromNotification == _openFromNotification) _state?.showFromNotification = null;
    if (_state?.comWatch.onMatch == _openMatch) _state?.comWatch.onMatch = null;
    if (_state?.voice.onMicError == _micError) _state?.voice.onMicError = null;
    if (_state?.voice.onScreenSilent == _screenSilent) _state?.voice.onScreenSilent = null;
    HardwareKeyboard.instance.removeHandler(_find);
    phonePages.removeListener(_pageMoved);
    _hearing?.removeListener(_heard);
    _catchUp?.cancel();
    _swipe.stop();
    IncomingLinks.instance.stopListening(_openIncoming);
    super.dispose();
  }

  /// The search shortcut (Ctrl+F unless changed) with no chat on screen (the friends list, a voice room, a server's members): the search, to find
  /// someone and message them. An open chat takes Ctrl+F itself, to search its messages too.
  bool _find(KeyEvent event) {
    if (!isFindKey(event) || !mounted || ChatView.anyOpen) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    unawaited(showMessageSearch(context, AppScope.of(context), null));
    return true;
  }

  /// Two thumbs dragged down on both sides of the screen (phones and tablets): the search, as Ctrl+F. The newest chat on screen takes it, to
  /// search its messages too; with none, it opens here, as [_find].
  void _swipedDown() {
    if (!mounted || ChatView.openSearch()) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    unawaited(showMessageSearch(context, AppScope.of(context), null));
  }

  Widget? _layout;
  bool _layoutWide = false;
  Object? _layoutPlace;

  /// The app or the call said something that isn't in [_layout].
  bool _behind = false;
  Listenable? _hearing;
  void _heard() => _behind = true;

  // Under a page of the phone layout, [_layout] is still brought up to date now and then, when nothing moves. So going
  // back finds it as it should be, instead of building all of it while that page slides away.
  Timer? _catchUp;
  int _waited = 0;
  bool _afresh = false;

  /// One of those pages starts to move, or stands still now: in its place, gone, or halfway under a finger that rests.
  void _pageMoved() {
    _catchUp?.cancel();
    _catchUp = null;
    _afresh = false;
    if (phonePages.moving || _layoutWide) return;
    if (!Motion.unseen(context)) {
      if (_behind || !Navigator.of(context).userGestureInProgress) setState(() {});
    } else if (_behind) {
      // What opening it changed here (a chat that's read, its row marked).
      _catchUp = Timer(const Duration(milliseconds: 400), _bringUpToDate);
    }
  }

  void _bringUpToDate() {
    _catchUp = null;
    if (!mounted || !Motion.unseen(context)) return;
    // The page over it is moving: in a moment. (Not for ever: a picture or a name in it may never stop.)
    final frames = SchedulerBinding.instance;
    if (chatScrolling.value || (frames.transientCallbackCount > 0 || frames.hasScheduledFrame) && _waited++ < 8) {
      _catchUp = Timer(const Duration(milliseconds: 400), _bringUpToDate);
      return;
    }
    setState(() => _afresh = true);
  }

  /// Where you are, for the performance report: only the kind of place, no names.
  static String _place(AppState state) {
    final chat = state.chat;
    final where = state.showFriends ? 'Friends and DMs' : (state.group == null ? 'No server' : 'Server');
    final what = chat == null
        ? (state.showFriends ? 'friends list' : 'no chat open')
        : (chat.isServer ? 'text channel' : '${chat.kind} chat');
    return '$where, $what${state.voice.connected ? ', in a voice room' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!identical(state, _state)) {
      _hearing?.removeListener(_heard);
      _hearing = Listenable.merge([state, state.voice])..addListener(_heard);
      _state = state;
    }
    state.showFromNotification = _openFromNotification;
    state.comWatch.onMatch = _openMatch;
    state.voice.onMicError = _micError;
    state.voice.onScreenSilent = _screenSilent;
    PerfContextCollector.where = () => _place(state);
    return ListenableBuilder(
      listenable: _hearing!,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= wideLayoutWidth;
        state.wideLayout = wide;
        // Joined a server with onboarding and not gone through it yet: it opens (once).
        offerOnboarding(context, state);
        // Under another page (an open chat on a phone, settings, a stream watched full screen) nobody sees this one:
        // it's kept as it was instead of being built again for everything the app hears. Flutter turns [TickerMode]
        // off under a page and back on the moment this one shows (also while swiping back), which builds it afresh.
        // But not while a page of the phone layout slides over it or away again, or follows a finger: it's far more to
        // build than anything that moves then, so the page stood still for it and jumped. It's kept until that's over,
        // unless you're going back to another place than it shows (a chat opened from elsewhere and left at once), or
        // the call isn't as it shows: just joined or left, or your microphone or sound turned on or off.
        final voice = state.voice;
        final call = (voice.connected || voice.connecting, voice.micLive, voice.deafened);
        final place = (state.showFriends, state.group?.id, state.starting, call);
        final sliding = !wide && phonePages.moving && (place == _layoutPlace || phonePages.covering);
        final kept = _layout, covered = !TickerMode.valuesOf(context).enabled;
        if (kept != null && _layoutWide == wide && (sliding || covered && !_afresh)) {
          // (Less often in a call, where something is said all the time. And not under Settings and the like, which
          // slide over it without any of this: that would only take a frame from those now and then.)
          if (!wide && !sliding && _behind && phonePages.open) {
            _catchUp ??= Timer(Duration(seconds: voice.connected ? 15 : 3), _bringUpToDate);
          }
          return kept;
        }
        _layoutWide = wide;
        _layoutPlace = place;
        _behind = _afresh = false;
        _catchUp?.cancel();
        _catchUp = null;
        _waited = 0;
        return _layout = Column(
          children: [
            if (state.reconnecting)
              Material(
                color: cardColor,
                child: SafeArea(
                  bottom: false,
                  minimum: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(child: Text(state.connectionHint ?? 'Connection lost. Trying again…')),
                      TextButton(onPressed: state.retryConnection, child: const Text('Retry')),
                    ],
                  ),
                ),
              ),
            Expanded(child: wide ? _WideLayout(state) : _PhoneLayout(state)),
          ],
        );
      },
    );
  }
}

/// The open chat beside the channels (PC/tablet). The page around it is built again for everything the app hears
/// (a poll, someone's status, anything in a call); the chat and each message on screen were laid out again with it.
/// This keeps the chat as it is until something it shows from the app's state has changed. The chat listens to its
/// own messages itself, and so do its title, buttons and call panel (as on a phone, where nothing above the chat
/// rebuilds it either).
class _HeldChat extends StatefulWidget {
  const _HeldChat(this.state, {super.key});
  final AppState state;

  @override
  State<_HeldChat> createState() => _HeldChatState();
}

class _HeldChatState extends State<_HeldChat> {
  Widget? _kept;
  final _around = ChatSurroundings();

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final chat = s.chat;
    if (chat == null) return _kept ?? const SizedBox.shrink(); // on its way out
    final kept = _kept;
    if (!_around.changed(s, chat) && kept != null) return kept;
    return _kept = ChatView(s, chat, key: ValueKey(chat.channelId));
  }
}

/// What an open chat shows from the app's state, so from around its own messages, without listening to it. Whoever
/// keeps a chat as it is has it built again once any of this changed. Something new a chat reads from there, when it
/// doesn't listen to it itself, has to be added here.
class ChatSurroundings {
  final _settled = GroupTurn();
  List<Object?> _last = const [];

  /// Whether any of it is different from the last time this was asked.
  bool changed(AppState s, ChannelChat chat) {
    final group = chat.isServer ? s.group : null;
    final settled = _settled.of(group);
    final kind = group?.channels.where((c) => c.id == chat.channelId).firstOrNull?.kind;
    final now = <Object?>[
      chat,
      chat.channelName,
      messagesOnly.contains(kind) ? settled : group,
      // Shown by the clock: that you're muted, and which messages are from today.
      group?.memberById(chat.myId)?.muted,
      DateUtils.dateOnly(DateTime.now()),
      chat.isServer ? null : s.listedDm(chat.channelId)?.members.map((m) => '${m.id} ${m.username}').join(','),
      s.openRequest,
      s.openRestricted,
      s.user,
      s.admin,
      s.copsEnabled,
      s.myEmojis,
      s.alerts.replyPing,
      namesTurn,
    ];
    if (listEquals(now, _last)) return false;
    _last = now;
    return true;
  }
}

/// A part of the home screen, kept as it is while everything in [from] is the same (compared one by one). The page is
/// built again for everything the app and the call hear; the servers, the DMs, the friends and the members show
/// nothing from the call, so what happens there (someone muting, a camera) leaves them alone. The language, the
/// appearance and the size still reach them, as they ask for those themselves.
class _Held extends StatefulWidget {
  const _Held(this.from, this.make, {super.key});
  final List<Object?> from;
  final Widget Function() make;

  @override
  State<_Held> createState() => _HeldState();
}

class _HeldState extends State<_Held> {
  Widget? _kept;
  List<Object?> _from = const [];

  @override
  Widget build(BuildContext context) {
    final kept = _kept;
    if (kept != null && listEquals(widget.from, _from)) return kept;
    _from = widget.from;
    return _kept = widget.make();
  }
}

// What each of those shows, but for what it listens to itself. (namesTurn: a name or its font changed.)
Widget _heldRail(AppState state) => _Held(
  [state.rev, namesTurn, state.voice.groupId], // (the speaker on the call's server)
  () => StillPanel.around(GroupRail(state)),
);
Widget _heldHome(AppState state) => _Held([state.rev, namesTurn], () => HomeSidebar(state), key: const ValueKey('home'));
Widget _heldFriends(AppState state) =>
    _Held([state.rev, namesTurn], () => FriendsView(state), key: const ValueKey('friends'));
Widget _heldMembers(AppState state, Group group) =>
    _Held([state.rev, namesTurn, group], () => MembersView(state, group), key: const ValueKey('members'));

/// The channels' and members' widths beside the chat (PC/tablet): narrower on a tablet or a small window. The
/// channels / DMs column can be dragged wider or narrower at its right edge ([AppState.channelsWidth]), keeping room
/// for the chat.
double _defaultChannelsWidth(double width) => width < 1200 ? 220 : 264;
double _maxChannelsWidth(double width) => (width - 72 - 420).clamp(_minChannelsWidth, 520.0);
const _minChannelsWidth = 180.0;
double _channelsWidth(double width, AppState state) =>
    ((resizingAllowed ? state.channelsWidth : null) ?? _defaultChannelsWidth(width)).clamp(_minChannelsWidth, _maxChannelsWidth(width));
double _membersWidth(double width) => width < 1200 ? 210 : 232;

/// True when the chat would be too narrow with the member list beside it (a tablet held upright): the member list
/// then slides over the chat instead.
bool membersOverChat(double width, AppState state) =>
    width - 72 - _channelsWidth(width, state) - _membersWidth(width) < 480;

Widget _sidebar(BuildContext context, AppState state, {required bool phone}) {
  final group = state.group;
  final home = state.showFriends || (!phone && group == null && !state.starting);
  final Widget channels;
  if (group == null) {
    channels = state.starting ? LoadingChannels(layout: state.savedSidebar) : (phone ? const NoGroupView() : const SizedBox());
  } else {
    channels = RoomsPanel(state, group, onMembers: phone ? () => openMembersPage(context, state) : null);
  }
  return MotionIn(
    change: home ? 'home' : (group?.id, state.starting),
    onMount: false,
    fade: !Appearance.instance.glassy,
    child: home ? _heldHome(state) : (phone ? channels : _belowStatusBar(channels)),
  );
}

class _WideLayout extends StatelessWidget {
  const _WideLayout(this.state);
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final group = state.group;
    final inThisGroup = (state.voice.connected || state.voice.connecting) && state.voice.groupId == group?.id;
    final width = MediaQuery.sizeOf(context).width;
    final membersWidth = _membersWidth(width);
    final over = membersOverChat(width, state);
    final membersOpen = over ? state.membersOver : state.showMembers;
    // The servers and the channels, with the call and you at the bottom across both (so there's no empty corner
    // beside them).
    final side = ResizeEdge(
      axis: Axis.horizontal,
      onResize: (w) => state.setChannelsWidth((w - 72).clamp(_minChannelsWidth, _maxChannelsWidth(width))),
      onDone: state.saveLayoutSizes,
      onReset: () {
        state.setChannelsWidth(null);
        state.saveLayoutSizes();
      },
      child: SizedBox(
        width: 72 + _channelsWidth(width, state),
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  _heldRail(state),
                  Expanded(
                    child: ColoredBox(
                      color: panelColor,
                      child: Column(
                        children: [
                          Expanded(
                            child: StillPanel.around(_sidebar(context, state, phone: false)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            MotionSize(child: state.voice.connected || state.voice.connecting ? VoiceStatusCard(state) : null),
            // (a button that lights up in it, or in the chat's bar at the top, doesn't paint the other one again)
            RepaintBoundary(child: UserBar(state)),
          ],
        ),
      ),
    );
    final content = state.showFriends
        ? (state.chat != null
              ? _HeldChat(state, key: ValueKey(state.chat!.channelId))
              : state.starting
              ? const LoadingMessages()
              : _heldFriends(state))
        : group == null
        ? _belowStatusBar(state.starting ? const LoadingMessages() : const NoGroupView())
        : state.chat != null
        ? _HeldChat(state, key: ValueKey(state.chat!.channelId))
        : inThisGroup
        ? SafeArea(left: false, right: false, child: VoiceView(state))
        : _belowStatusBar(_heldMembers(state, group));
    final main = MotionIn(
      // Chats already animate their own timeline, leaving the composer in place.
      change: state.chat == null ? (state.showFriends, group?.id, state.starting, inThisGroup) : null,
      onMount: false,
      // Avoid compositing an entire live video or glass pane into an opacity layer.
      fade: !Appearance.instance.glassy && !inThisGroup,
      child: content,
    );
    // The member list on the right, opened and closed with the members button in the channel's header.
    final withMembers = !state.showFriends && group != null &&
        !group.channels.any((c) => c.isCom) && (state.chat != null || inThisGroup);
    final reserveMembers = group == null && !over && membersOpen && (state.savedSidebar?.$1 ?? 0) > 0;
    final members = !withMembers
        ? reserveMembers
            ? SizedBox(width: membersWidth, child: ColoredBox(color: panelColor))
            : null
        : !over
        ? _MembersBeside(state, group, open: membersOpen, width: membersWidth)
        : ClipRect(
            child: AnimatedContainer(
              duration: Motion.time(context, 180),
              curve: Motion.enter,
              width: membersOpen ? membersWidth : 0,
              decoration: BoxDecoration(
                color: panelColor,
                boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 16)],
              ),
              // A Material of its own: the rows' hover and press would otherwise be drawn behind the panel's colour.
              child: Material(
                type: MaterialType.transparency,
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: membersWidth,
                  maxWidth: membersWidth,
                  child: _MembersPane(state, group, open: membersOpen),
                ),
              ),
            ),
          );
    // On a tablet the colours reach under the status bar and the home indicator (no empty band above or below): the
    // headers (app bars) and the servers keep their contents below the status bar, and your bar and the message box
    // keep theirs above the home indicator.
    return Scaffold(
      body: SafeArea(
        top: false,
        bottom: false,
        child: Row(
          children: [
            side,
            if (over && members != null)
              // Over the chat, with a tap beside it closing it.
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: main),
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: !membersOpen,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => state.toggleMembersOver(false),
                          child: AnimatedContainer(
                            duration: Motion.time(context),
                            curve: Motion.enter,
                            color: membersOpen ? Colors.black26 : Colors.transparent,
                          ),
                        ),
                      ),
                    ),
                    Positioned(top: 0, bottom: 0, right: 0, child: members),
                  ],
                ),
              )
            else ...[
              Expanded(child: main),
              ?members,
            ],
          ],
        ),
      ),
    );
  }
}

/// The member list beside the chat, which slides in from the window's edge and out again. Its place is all there from
/// the start of that until it has gone: the chat takes its new width once, instead of laying out every message again
/// for each step.
class _MembersBeside extends StatefulWidget {
  const _MembersBeside(this.state, this.group, {required this.open, required this.width});
  final AppState state;
  final Group group;
  final bool open;
  final double width;

  @override
  State<_MembersBeside> createState() => _MembersBesideState();
}

class _MembersBesideState extends State<_MembersBeside> with SingleTickerProviderStateMixin {
  late final _shown = AnimationController(vsync: this, value: widget.open ? 1 : 0)
    ..addStatusListener((status) {
      if (status.isDismissed) setState(() {}); // gone: the chat gets its place
    });
  late final _place = _shown.drive(Tween(begin: const Offset(1, 0), end: Offset.zero));

  @override
  void didUpdateWidget(_MembersBeside old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    // From where it is, also in the middle of the way.
    final time = Motion.seen(context, 180);
    widget.open
        ? _shown.animateTo(1, duration: time, curve: Motion.enter)
        : _shown.animateBack(0, duration: time, curve: Motion.enter);
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.open || !_shown.isDismissed ? widget.width : 0,
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: widget.width,
        maxWidth: widget.width,
        child: SlideTransition(
          position: _place,
          child: RepaintBoundary(
            child: ColoredBox(
              color: panelColor,
              // A Material of its own: the rows' hover and press would otherwise be drawn behind the panel's colour.
              child: Material(
                type: MaterialType.transparency,
                child: _MembersPane(widget.state, widget.group, open: widget.open),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The member list on the right (PC/tablet). Closed, nobody sees it, but it was still laid out behind the edge and
/// built again for everything the app hears, and a sliding role name in it kept the whole app drawing. So it's first
/// built when it's opened, and once closed it's left as it was: not built, nothing in it moving, and where you had
/// scrolled to kept for the next time.
class _MembersPane extends StatefulWidget {
  const _MembersPane(this.state, this.group, {required this.open});
  final AppState state;
  final Group group;
  final bool open;

  @override
  State<_MembersPane> createState() => _MembersPaneState();
}

class _MembersPaneState extends State<_MembersPane> {
  Widget? _kept;
  List<Object?> _from = const [];

  @override
  void didUpdateWidget(_MembersPane old) {
    super.didUpdateWidget(old);
    if (old.group.id != widget.group.id) _kept = null;
  }

  @override
  Widget build(BuildContext context) {
    final from = [widget.state.rev, namesTurn, widget.group];
    if (widget.open && (_kept == null || !listEquals(from, _from))) {
      _from = from;
      _kept = _belowStatusBar(StillPanel.around(MembersView(widget.state, widget.group, showHeader: false, compact: true)));
    }
    // (always here, so opening and closing it keeps the list itself)
    return TickerMode(enabled: widget.open, child: _kept ?? const SizedBox.shrink());
  }
}

/// A part of the tablet layout without an app bar of its own: its contents start below the status bar, with its
/// colour reaching under it.
Widget _belowStatusBar(Widget child) => SafeArea(left: false, right: false, bottom: false, child: child);

/// Phones (and narrow windows): the same as the PC layout, without the main area. The servers and Home down the left,
/// then the open server's channels and rooms (or, for Home, Friends and your DMs). A chat, the friends page, the
/// members and the call open full screen on top.
class _PhoneLayout extends StatelessWidget {
  const _PhoneLayout(this.state);
  final AppState state;

  @override
  Widget build(BuildContext context) {
    // The colours reach under the status bar and the home indicator (no empty band above or below), and your bar at
    // the bottom runs the whole width, under the servers too.
    return Scaffold(
      backgroundColor: railColor,
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                _heldRail(state),
                Expanded(
                  child: ColoredBox(
                    color: panelColor,
                    child: SafeArea(
                      bottom: false,
                      left: false,
                      child: SwipeIntoChat(
                        marked: (c) => _openMarkedChannel(c, state),
                        child: Column(
                          children: [
                            Expanded(
                              child: _sidebar(context, state, phone: true),
                            ),
                            MotionSize(child: state.voice.connected || state.voice.connecting ? VoiceStatusCard(state) : null),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          UserBar(state),
        ],
      ),
    );
  }
}

/// In a server channel's (or voice room's) header: shows or hides the member list on the right (PC/tablet), or opens
/// the members page (phone).
class MembersButton extends StatelessWidget {
  const MembersButton(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width;
      final wide = width >= 820;
      final over = membersOverChat(width, state);
      final shown = wide && (over ? state.membersOver : state.showMembers);
      return IconButton(
        tooltip: !wide ? 'Members' : (shown ? 'Hide members' : 'Show members'),
        isSelected: shown,
        icon: const Icon(Icons.people_alt_outlined),
        selectedIcon: Icon(Icons.people_alt, color: accent),
        onPressed: !wide
            ? () => openMembersPage(context, state)
            : over
            ? () => state.toggleMembersOver()
            : state.toggleMembers,
      );
    },
  );
}

/// On a phone: the open server's members as their own page.
void openMembersPage(BuildContext context, AppState state) => Navigator.push(
  context,
  SwipeBackRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('Members')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) =>
            state.group == null ? const SizedBox() : MembersView(state, state.group!, showHeader: false),
      ),
    ),
  ),
);

/// The column of group icons on the far left (PC/tablet).
class GroupRail extends StatelessWidget {
  const GroupRail(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final rail = state.rail;
    final hold = _holdToDrag;
    final header = <Widget>[
          // Home: Friends and DMs. Its number: friend requests not looked at yet (unread DMs show as their own pictures
          // below). Once the Friends page has shown a request it stops counting here; the Friends row still shows it.
          _RailItem(
            selected: state.showFriends,
            tooltip: context.l10n.homeHint,
            onTap: state.openHome,
            onMenu: (at) => showMarkReadMenu(context, state, at),
            child: _WithCount(
              state.newFriendRequests,
              child: SnowLedge(
                radius: 24,
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor: state.showFriends ? accent : cardColor,
                  child: Icon(Icons.people_alt_rounded, color: state.showFriends ? accentInk : accent),
                ),
              ),
            ),
          ),
          // Unread DMs and group chats, like Discord: their picture under Home; a tap opens the conversation, and
          // once it's open (so read) it leaves this list.
          _UnreadDms(state),
          const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 8), child: Divider(height: 1)),
          if (state.starting && state.groups.isEmpty) const LoadingServers(),
    ];
    return Container(
      width: 72,
      color: railColor,
      child: ListView.builder(
        padding: EdgeInsets.only(top: 12 + MediaQuery.paddingOf(context).top, bottom: 12),
        itemCount: header.length + rail.length + 1,
        itemBuilder: (_, index) {
          if (index < header.length) return header[index];
          final slot = index - header.length;
          if (slot < rail.length) {
            final e = rail[slot];
            if (e.folder case final f?) return _RailFolder(state, f, e.servers, hold: hold);
            return _ServerDropTarget(
                state: state,
                anchor: e.server.id,
                canHold: true,
                child: _ServerDrag(
                  dragKey: e.server.id,
                  hold: hold,
                  feedback: ServerAvatar(e.server.id, e.server.name, icon: e.server.icon, size: 48),
                  child: _RailServer(state, e.server),
                ),
              );
          }
          return _ServerDropTarget(
            state: state,
            // Dropped here: after everything else.
            anchor: rail.isEmpty ? '' : _entryKey(rail.last),
            after: true,
            child: Center(
              child: SnowLedge(
                radius: 24,
                child: IconButton.filledTonal(
                  tooltip: context.l10n.createJoinServer,
                  iconSize: 26,
                  style: IconButton.styleFrom(fixedSize: const Size(48, 48)),
                  onPressed: () => showAddGroup(context, state),
                  icon: Icon(Icons.add, color: accent),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The menu on the Home (friends) icon, opened with a right-click or a long press: mark the servers, the DMs and
/// group chats, or everything read. Each is greyed out while nothing there is unread.
Future<void> showMarkReadMenu(BuildContext context, AppState state, Offset at) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  PopupMenuItem<String> item(String value, IconData icon, String label, bool enabled) => PopupMenuItem(
    value: value,
    enabled: enabled,
    child: Row(
      children: [
        Icon(icon, size: 20, color: enabled ? accent : mutedText),
        const SizedBox(width: 12),
        Text(label),
      ],
    ),
  );
  final picked = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      item('servers', Icons.dns_rounded, 'Mark servers as read', state.anyServerUnread),
      item('dms', Icons.chat_bubble_rounded, 'Mark DMs as read', state.anyDmUnread),
      item('all', Icons.done_all_rounded, 'Mark all as read', state.anyUnread),
    ],
  );
  if (picked == null || !context.mounted) return;
  final only = picked == 'all' ? null : picked;
  try {
    await state.markAllRead(only: only);
    if (context.mounted) {
      showMessage(context, switch (only) {
        'servers' => 'Marked servers as read',
        'dms' => 'Marked DMs as read',
        _ => 'Marked everything as read',
      });
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// One server's icon in the left bar: the marker for the open one or unread messages, muted, mentions and voice.
class _RailServer extends StatelessWidget {
  const _RailServer(this.state, this.g);
  final AppState state;
  final GroupSummary g;

  bool get _othersInVoice => state.voice.groupId != g.id && g.voice > 0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Tooltip(
        message: _othersInVoice ? null : g.name,
        // Others in its voice rooms (and you aren't): their pictures under the name, like Discord.
        richMessage: _othersInVoice ? WidgetSpan(child: _VoiceHover(g)) : null,
        preferBelow: false,
        // On a phone, holding a server drags it (into a folder or another place); the name's own hold would win
        // over the drag, so it isn't shown on a hold there.
        triggerMode: _holdToDrag ? TooltipTriggerMode.manual : null,
        child: Row(
          children: [
            // Like Discord: a tall marker for the open group, a dot for one with unread messages.
            AnimatedContainer(
              duration: Motion.seen(context, 150),
              curve: Motion.enter,
              width: 4,
              height: state.group?.id == g.id && !state.showFriends
                  ? 36
                  : g.unread
                  ? 8
                  : 0,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.horizontal(right: Radius.circular(4)),
              ),
            ),
            const SizedBox(width: 8),
            // The hover and press show on the round icon only, not the marker beside it.
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => state.openGroup(g.id).catchError((Object e) {
                if (context.mounted) showError(context, e);
              }),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  SnowLedge(
                    radius: 24,
                    // Initials are drawn 4.5 in (their ring), a picture 2.
                    inset: g.icon == null ? 4.5 : 2,
                    child: ServerAvatar(g.id, g.name, icon: g.icon, size: 48),
                  ),
                  if (state.alerts.isMuted(g.id))
                    Positioned(
                      left: -4,
                      bottom: -4,
                      child: Tooltip(
                        message: 'Muted',
                        child: CircleAvatar(
                          radius: 9,
                          backgroundColor: cardColor,
                          child: const Icon(Icons.notifications_off, size: 11, color: mutedText),
                        ),
                      ),
                    ),
                  if (state.mentionsIn(g) > 0)
                    Positioned(right: -4, bottom: -4, child: _MentionCount(state.mentionsIn(g))),
                  if (state.voice.groupId == g.id && state.mentionsIn(g) == 0)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: CircleAvatar(
                        radius: 9,
                        backgroundColor: accent,
                        child: Icon(Icons.volume_up, size: 12, color: accentInk),
                      ),
                    ),
                  // Others in one of its voice rooms (and you aren't): the same icon, greyed out.
                  if (state.voice.groupId != g.id && g.voice > 0 && state.mentionsIn(g) == 0)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Tooltip(
                        message: g.voice == 1 ? '1 person in voice' : '${g.voice} people in voice',
                        child: CircleAvatar(
                          radius: 9,
                          backgroundColor: cardColor,
                          child: const Icon(Icons.volume_up, size: 12, color: mutedText),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What hovering a server with people in voice shows: its name, then a speaker and their pictures (a few, then +N).
class _VoiceHover extends StatelessWidget {
  const _VoiceHover(this.g);
  final GroupSummary g;

  @override
  Widget build(BuildContext context) {
    const size = 24.0, overlap = 7.0;
    final people = g.voicePeople.take(5).toList();
    final more = g.voice - people.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(g.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.volume_up, size: 16, color: mutedText),
              const SizedBox(width: 6),
              if (people.isNotEmpty)
                SizedBox(
                  width: size + (people.length - 1) * (size - overlap),
                  height: size,
                  child: Stack(
                    children: [
                      for (var i = 0; i < people.length; i++)
                        Positioned(
                          left: i * (size - overlap),
                          // The picture's own ring space filled with the tooltip's colour, so each looks cut out of
                          // the one after it.
                          child: DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: dialogColor.withValues(alpha: 1)),
                            child: Avatar(people[i], size: size),
                          ),
                        ),
                    ],
                  ),
                ),
              if (more > 0)
                Container(
                  margin: EdgeInsets.only(left: people.isEmpty ? 0 : 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '+$more',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------- Server folders (see server_folders.dart) ----------

/// On phones and tablets (the website there too) a server is picked up by holding it (a plain drag scrolls the
/// list); with a mouse at once.
bool get _holdToDrag => _touchFirst;

/// What a place in the server list is called when something is dropped beside it.
String _entryKey(RailEntry e) => e.folder == null ? e.server.id : ServerLayout.folderKey(e.folder!.id);

Color _folderColor(ServerFolder f) => f.color == null ? accent : Color(0xFF000000 | f.color!);

String _folderTitle(ServerFolder f, List<GroupSummary> servers) =>
    f.name.isNotEmpty ? f.name : servers.map((g) => g.name).join(', ');

/// A server (its id) or a folder (`folder:<id>`) that can be dragged to another place in the server list. It only
/// moves up and down, in its own column ([inset]: how far in its picture is), and doesn't leave the list.
class _ServerDrag extends StatelessWidget {
  const _ServerDrag({
    required this.dragKey,
    required this.feedback,
    required this.child,
    this.hold = false,
    this.inset = 12,
  });
  final String dragKey;
  final Widget feedback;
  final Widget child;
  final bool hold;
  final double inset;

  /// Where the pointer is in what's dragged: level with its top (the picture is drawn half its height up from
  /// there, so it's held by its middle, and the drop targets go by where the pointer is), and as far in as it is in
  /// the row, so the picture stays in its column.
  static Offset _anchor(Draggable<Object> draggable, BuildContext context, Offset position) {
    final box = context.findRenderObject()! as RenderBox;
    return Offset(box.globalToLocal(position).dx, 0);
  }

  @override
  Widget build(BuildContext context) {
    final list = Scrollable.maybeOf(context)?.context;
    final shown = Transform.translate(
      offset: Offset(inset, -24),
      child: _KeepIn(
        within: list,
        child: Material(
          type: MaterialType.transparency,
          child: Opacity(opacity: .85, child: feedback),
        ),
      ),
    );
    final left = Opacity(opacity: .3, child: child);
    return hold
        ? LongPressDraggable<String>(
            data: dragKey,
            axis: Axis.vertical,
            feedback: shown,
            childWhenDragging: left,
            dragAnchorStrategy: _anchor,
            hapticFeedbackOnStart: true,
            child: child,
          )
        : Draggable<String>(
            data: dragKey,
            axis: Axis.vertical,
            feedback: shown,
            childWhenDragging: left,
            dragAnchorStrategy: _anchor,
            child: child,
          );
  }
}

/// Draws [child] no higher or lower than the list [within] reaches on screen, wherever it's put (a dragged server
/// stops at the ends of the server bar).
class _KeepIn extends SingleChildRenderObjectWidget {
  const _KeepIn({required this.within, super.child});
  final BuildContext? within;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderKeepIn(within);

  @override
  void updateRenderObject(BuildContext context, _RenderKeepIn renderObject) => renderObject.within = within;
}

class _RenderKeepIn extends RenderProxyBox {
  _RenderKeepIn(this.within);
  BuildContext? within;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    var shift = 0.0;
    final list = within != null && within!.mounted ? within!.findRenderObject() : null;
    if (list is RenderBox && list.attached && list.hasSize) {
      final top = localToGlobal(Offset.zero).dy;
      final first = list.localToGlobal(Offset.zero).dy;
      final last = math.max(first, first + list.size.height - size.height);
      shift = top.clamp(first, last) - top;
    }
    context.paintChild(child, offset + Offset(0, shift));
  }
}

/// A place in the server list something can be dropped on: its top or bottom part puts it before or after [anchor];
/// with [canHold], its middle puts a server in a folder with it (or, for a folder, in that folder). With [after] set,
/// anywhere on it drops beside [anchor] that way.
class _ServerDropTarget extends StatefulWidget {
  const _ServerDropTarget({
    required this.state,
    required this.anchor,
    required this.child,
    this.canHold = false,
    this.after,
    this.round = true,
  });
  final AppState state;
  final String anchor;
  final Widget child;
  final bool canHold;
  final bool? after;

  /// The highlight for dropping onto it: round (the server bar) or a rounded row (the phone list).
  final bool round;

  @override
  State<_ServerDropTarget> createState() => _ServerDropTargetState();
}

class _ServerDropTargetState extends State<_ServerDropTarget> {
  RailDrop? _hover;

  RailDrop? _dropFor(String dragged, Offset global) {
    if (widget.anchor.isEmpty || dragged == widget.anchor) return null;
    if (widget.after != null) return DropBeside(widget.anchor, after: widget.after!);
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final f = box.globalToLocal(global).dy / box.size.height;
    if (widget.canHold && !dragged.startsWith('folder:') && f > .25 && f < .75) return DropOnto(widget.anchor);
    return DropBeside(widget.anchor, after: f >= .5);
  }

  void _show(RailDrop? drop) {
    final same = switch ((drop, _hover)) {
      (null, null) => true,
      (DropOnto(), DropOnto()) => true,
      (DropBeside(after: final a), DropBeside(after: final b)) => a == b,
      _ => false,
    };
    if (!same) setState(() => _hover = drop);
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (d) => d.data != widget.anchor,
    onMove: (d) => _show(_dropFor(d.data, d.offset)),
    onLeave: (_) => _show(null),
    onAcceptWithDetails: (d) {
      final drop = _dropFor(d.data, d.offset);
      _show(null);
      if (drop != null) widget.state.moveInRail(d.data, drop);
    },
    builder: (context, _, _) {
      final hover = _hover;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (hover is DropOnto)
            Positioned(
              left: widget.round ? 10 : 4,
              top: -2,
              width: widget.round ? 52 : null,
              right: widget.round ? null : 4,
              bottom: widget.round ? 6 : -2,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .18),
                    border: Border.all(color: accent, width: 2),
                    borderRadius: BorderRadius.circular(widget.round ? 18 : 12),
                  ),
                ),
              ),
            ),
          if (hover is DropBeside)
            Positioned(
              left: widget.round ? 12 : 16,
              right: widget.round ? 12 : 16,
              top: hover.after ? null : -5,
              bottom: hover.after ? (widget.round ? 2 : -2) : null,
              height: 3,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// A folder's own picture: the one you chose, or its servers' icons (up to four) on its colour.
class _FolderTile extends StatelessWidget {
  const _FolderTile(this.folder, this.servers, {this.size = 48, this.open = false});
  final ServerFolder folder;
  final List<GroupSummary> servers;
  final double size;

  /// Open: a folder sign instead of the servers' icons.
  final bool open;

  @override
  Widget build(BuildContext context) {
    final color = _folderColor(folder);
    // Round like the servers' icons; the small icons sit well inside so the circle doesn't cut them.
    final small = (size * .68 - 2) / 2;
    final plain = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: open ? .22 : .3),
        shape: BoxShape.circle,
      ),
      padding: EdgeInsets.all(size * .16),
      alignment: Alignment.center,
      child: open
          ? Icon(Icons.folder_open_rounded, color: color, size: size * .5)
          : Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final g in servers.take(4))
                  SizedBox.square(
                    dimension: small,
                    child: ServerAvatar(g.id, g.name, icon: g.icon, size: small),
                  ),
              ],
            ),
    );
    final picture = folder.picture;
    if (picture == null || open) return plain;
    return SizedBox.square(
      dimension: size,
      child: FolderPicture(folder.id, picture, size: size, round: true, fallback: plain),
    );
  }
}

/// A folder in the left bar: closed, one tile (a tap opens it); open, its sign and then its servers on its colour.
/// Right-click (or hold, on touch) for its name, colour and picture.
class _RailFolder extends StatelessWidget {
  const _RailFolder(this.state, this.folder, this.servers, {this.hold = false});
  final AppState state;
  final ServerFolder folder;
  final List<GroupSummary> servers;
  final bool hold;

  void _toggle() {
    folder.open = !folder.open;
    state.serverFoldersChanged();
  }

  @override
  Widget build(BuildContext context) {
    final key = ServerLayout.folderKey(folder.id);
    final openHere = !state.showFriends && servers.any((g) => g.id == state.group?.id);
    final unread = servers.any((g) => g.unread);
    final mentions = servers.fold<int>(0, (n, g) => n + state.mentionsIn(g));
    final inVoice = servers.any((g) => g.id == state.voice.groupId);
    final title = _folderTitle(folder, servers);
    Widget head = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Tooltip(
        message: title,
        preferBelow: false,
        child: GestureDetector(
          onSecondaryTap: () => showFolderSettings(context, state, folder),
          onLongPress: hold ? () => showFolderSettings(context, state, folder) : null,
          child: Row(
            children: [
              AnimatedContainer(
                duration: Motion.seen(context, 150),
                curve: Motion.enter,
                width: 4,
                height: folder.open
                    ? 0
                    : openHere
                    ? 36
                    : unread
                    ? 8
                    : 0,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.horizontal(right: Radius.circular(4)),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                customBorder: const CircleBorder(),
                onTap: _toggle,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SnowLedge(radius: 24, child: _FolderTile(folder, servers, open: folder.open)),
                    if (!folder.open && mentions > 0) Positioned(right: -4, bottom: -4, child: _MentionCount(mentions)),
                    if (!folder.open && inVoice && mentions == 0)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: CircleAvatar(
                          radius: 9,
                          backgroundColor: accent,
                          child: Icon(Icons.volume_up, size: 12, color: accentInk),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Folders are moved with a mouse; on touch, holding one opens its settings.
    if (!hold) {
      head = _ServerDrag(dragKey: key, feedback: _FolderTile(folder, servers), child: head);
    }
    head = _ServerDropTarget(state: state, anchor: key, canHold: true, child: head);
    return MotionSize(
      curve: Curves.easeOutCubic,
      child: !folder.open
          ? head
          : Stack(
              children: [
                Positioned(
                  left: 8,
                  width: 56,
                  top: 0,
                  // As tight below the last server as above the sign (4): past its 8 of room and the inset its
                  // icon is drawn at (initials 4.5, a picture 2).
                  bottom: servers.isEmpty ? 4 : (servers.last.icon == null ? 8.5 : 6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _folderColor(folder).withValues(alpha: .1),
                      border: Border.all(color: _folderColor(folder).withValues(alpha: .25)),
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                ),
                Column(
                  children: [
                    Padding(padding: const EdgeInsets.only(top: 4), child: head),
                    for (final g in servers)
                      _ServerDropTarget(
                        state: state,
                        anchor: g.id,
                        child: _ServerDrag(
                          dragKey: g.id,
                          hold: hold,
                          feedback: ServerAvatar(g.id, g.name, icon: g.icon, size: 48),
                          child: _RailServer(state, g),
                        ),
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// A folder's name, colour and picture, and taking the folder away (its servers stay).
Future<void> showFolderSettings(BuildContext context, AppState state, ServerFolder opened) async {
  // Your server list can arrive anew meanwhile (moved or opened on another device): always its folder as it is now.
  ServerFolder folder() => state.serverLayout.folder(opened.id) ?? opened;
  final named = opened.name;
  final name = TextEditingController(text: named);
  var busy = false;
  final colors = [null, ...roleColors];
  final removed = await showAppDialog<bool>(
    context: context,
    builder: (context) => DisposeWith(
      [name],
      child: StatefulBuilder(
        builder: (context, setState) {
          Future<void> upload() async {
            try {
              final picked = await pickServerPicture(
                context,
                size: 256,
                picked: () {
                  if (context.mounted) setState(() => busy = true);
                },
              );
              if (picked != null) {
                final picture = await state.api.setFolderPicture(opened.id, picked.$1, picked.$2);
                folder().picture = picture; // (looked up only now: the list may have changed while it went up)
                state.serverFoldersChanged();
              }
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
            if (context.mounted) setState(() => busy = false);
          }

          Future<void> removePicture() async {
            setState(() => busy = true);
            try {
              await state.api.removeFolderPicture(opened.id);
              folder().picture = null;
              state.serverFoldersChanged();
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
            if (context.mounted) setState(() => busy = false);
          }

          final servers = [
            for (final id in folder().servers) ?state.groups.where((g) => g.id == id).firstOrNull,
          ];
          return AlertDialog(
            title: const Text('Folder'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: name,
                    maxLength: 40,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(labelText: 'Name', hintText: servers.map((g) => g.name).join(', ')),
                  ),
                  const SizedBox(height: 8),
                  const Text('Colour', style: TextStyle(color: mutedText, fontSize: 12.5)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in colors)
                        Tooltip(
                          message: c == null ? 'Your accent colour' : '#${c.toRadixString(16).padLeft(6, '0')}',
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              setState(() => folder().color = c);
                              state.serverFoldersChanged();
                            },
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: c == null ? accent : roleColor(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: folder().color == c ? Colors.white : Colors.transparent,
                                  width: 3,
                                ),
                              ),
                              child: folder().color == c ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text('Picture', style: TextStyle(color: mutedText, fontSize: 12.5)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _FolderTile(folder(), servers),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: busy ? null : upload,
                              icon: const Icon(Icons.upload_outlined, size: 18),
                              label: Text(folder().picture == null ? 'Upload' : 'Change'),
                            ),
                            if (folder().picture != null)
                              TextButton(onPressed: busy ? null : removePicture, child: const Text('Remove')),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove folder', style: TextStyle(color: danger)),
              ),
              FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Done')),
            ],
          );
        },
      ),
    ),
  );
  final words = name.text.trim();
  if (removed == true) {
    state.removeServerFolder(opened.id);
  } else if (words != named) {
    folder().name = words;
    state.serverFoldersChanged();
  }
}

/// The pictures of unread DMs and group chats under Home. Each one grows and fades in when a message arrives, and
/// shrinks away when the conversation is opened.
class _UnreadDms extends StatefulWidget {
  const _UnreadDms(this.state);
  final AppState state;

  @override
  State<_UnreadDms> createState() => _UnreadDmsState();
}

class _ShownDm {
  _ShownDm(this.dm, this.controller)
    : curve = CurvedAnimation(parent: controller, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic),
      pop = CurvedAnimation(parent: controller, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
  DmChat dm;
  final AnimationController controller;
  final CurvedAnimation curve;
  final CurvedAnimation pop;
  bool leaving = false;

  void dispose() {
    curve.dispose();
    pop.dispose();
    controller.dispose();
  }
}

class _UnreadDmsState extends State<_UnreadDms> with TickerProviderStateMixin {
  final _shown = <_ShownDm>[];

  @override
  void initState() {
    super.initState();
    _sync(animate: false); // already there when the app opens: no animation
  }

  @override
  void didUpdateWidget(_UnreadDms old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync({bool animate = true}) {
    final state = widget.state;
    final (pinned, rest) = state.dmSections;
    final now = {
      for (final dm in pinned.followedBy(rest))
        if (dm.unread > 0 && !state.readingNow(dm.channelId)) dm.id: dm,
    };
    final moving = animate && !Motion.unseen(context);
    final byId = {for (final s in _shown) s.dm.id: s};
    for (final s in [..._shown]) {
      if (now.containsKey(s.dm.id)) continue;
      if (!moving) {
        _shown.remove(s);
        s.dispose();
        continue;
      }
      if (s.leaving) continue;
      s.leaving = true;
      s.controller.reverse().whenComplete(() {
        if (!mounted || !s.leaving) return;
        setState(() => _shown.remove(s));
        s.dispose();
      });
    }
    for (final dm in now.values) {
      final existing = byId[dm.id];
      if (existing != null) {
        existing.dm = dm;
        if (existing.leaving) {
          existing.leaving = false;
          existing.controller.forward();
        }
        continue;
      }
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 320),
        reverseDuration: const Duration(milliseconds: 220),
        value: moving ? 0 : 1,
      );
      final added = _ShownDm(dm, controller);
      byId[dm.id] = added;
      _shown.add(added);
      if (moving) controller.forward();
    }

    // Reorder even when only the latest message changed. Keep shrinking bubbles
    // in their slots until their exit animations finish.
    final ids = now.keys.iterator;
    for (var i = 0; i < _shown.length; i++) {
      if (_shown[i].leaving) continue;
      ids.moveNext();
      _shown[i] = byId[ids.current]!;
    }
  }

  @override
  void dispose() {
    for (final s in _shown) {
      s.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Column(
      children: [
        for (final s in _shown)
          SizeTransition(
            key: ValueKey(s.dm.id),
            sizeFactor: s.curve,
            alignment: Alignment.topCenter,
            child: FadeTransition(
              opacity: s.curve,
              child: ScaleTransition(
                scale: Tween<double>(begin: .4, end: 1).animate(s.pop),
                child: IgnorePointer(
                  ignoring: s.leaving,
                  child: _RailItem(
                    selected: false,
                    tooltip: s.dm.title,
                    onTap: () => openDm(context, state, s.dm),
                    child: _WithCount(
                      s.dm.unread,
                      child: SnowLedge(
                        radius: 24,
                        inset: s.dm.isGroup ? 0 : 4.5,
                        child: DmAvatar(s.dm, myId: state.user?.id ?? '', size: 48),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A round button in the left bar with the white marker when it's the open page.
class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.selected,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.onMenu,
  });
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  /// A right-click or long press, where it was (on screen).
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Tooltip(
      message: tooltip,
      preferBelow: false,
      child: GestureDetector(
        onLongPressStart: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          child: Row(
            children: [
              AnimatedContainer(
                duration: Motion.seen(context, 150),
                curve: Motion.enter,
                width: 4,
                height: selected ? 36 : 0,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.horizontal(right: Radius.circular(4)),
                ),
              ),
              const SizedBox(width: 8),
              child,
            ],
          ),
        ),
      ),
    ),
  );
}

/// (The page asks for the newest list itself.)
void openFriendsScreen(BuildContext context, AppState state) =>
    Navigator.push(context, PhonePageRoute<void>(builder: (_) => FriendsScreen(state)));

/// The server list in the phone menu.
class GroupList extends StatelessWidget {
  const GroupList(this.state, {super.key, this.onPicked});
  final AppState state;
  final VoidCallback? onPicked;

  /// A server in the list ([indent]: in an open folder). Held, it can be dragged onto another to make a folder, or
  /// between others to move it.
  Widget _serverTile(BuildContext context, GroupSummary g, {bool indent = false}) => _ServerDropTarget(
    state: state,
    anchor: g.id,
    canHold: !indent,
    round: false,
    child: _ServerDrag(
      dragKey: g.id,
      hold: true,
      inset: indent ? 32 : 16,
      feedback: ServerAvatar(g.id, g.name, icon: g.icon, size: 40),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: EdgeInsets.only(left: indent ? 32 : 16, right: 16),
          leading: state.mentionsIn(g) > 0
              ? Badge(
                  label: Text(state.mentionsIn(g) > 99 ? '99+' : '${state.mentionsIn(g)}'),
                  backgroundColor: danger,
                  textColor: Colors.white,
                  child: ServerAvatar(g.id, g.name, icon: g.icon, size: 40),
                )
              : Badge(
                  isLabelVisible: g.unread && state.group?.id != g.id,
                  backgroundColor: Colors.white,
                  smallSize: 10,
                  child: ServerAvatar(g.id, g.name, icon: g.icon, size: 40),
                ),
          title: Text(g.name, style: TextStyle(fontWeight: g.unread ? FontWeight.w700 : null)),
          selected: state.group?.id == g.id,
          trailing: state.voice.groupId == g.id ? Icon(Icons.volume_up, color: accent) : null,
          onTap: () {
            onPicked?.call();
            state.openGroup(g.id).catchError((Object e) {
              if (context.mounted) showError(context, e);
            });
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rail = state.rail;
    return ListView(
      children: [
        const SizedBox(height: 8),
        // Right-click or hold: mark servers, DMs or everything read.
        GestureDetector(
          onSecondaryTapUp: (d) => showMarkReadMenu(context, state, d.globalPosition),
          onLongPressStart: (d) => showMarkReadMenu(context, state, d.globalPosition),
          child: ListTile(
            leading: CircleAvatar(
              radius: 20,
              backgroundColor: cardColor,
              child: Icon(Icons.people_alt_rounded, color: accent),
            ),
            title: Text(context.l10n.friends),
            trailing: state.friends.incoming.isEmpty
                ? null
                : Badge(label: Text('${state.friends.incoming.length} new')),
            onTap: () {
              onPicked?.call();
              openFriendsScreen(context, state);
            },
          ),
        ),
        ListTile(
          leading: CircleAvatar(
            radius: 20,
            backgroundColor: cardColor,
            child: Icon(Icons.chat_bubble_rounded, color: accent),
          ),
          title: Text(context.l10n.messages),
          subtitle: Text(context.l10n.dmGroups, style: const TextStyle(color: mutedText, fontSize: 12)),
          trailing: state.dmUnread == 0 ? null : Badge(label: Text('${state.dmUnread}')),
          onTap: () {
            onPicked?.call();
            openMessagesScreen(context, state);
          },
        ),
        ListTile(
          leading: CircleAvatar(
            radius: 20,
            backgroundColor: cardColor,
            child: Icon(Icons.alternate_email, color: accent),
          ),
          title: Text(context.l10n.inbox),
          subtitle: Text(context.l10n.tagged, style: const TextStyle(color: mutedText, fontSize: 12)),
          // No count: each server below already shows its own.
          onTap: () {
            onPicked?.call();
            unawaited(showInbox(context, state));
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Text(
            context.l10n.yourServers,
            style: TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8),
          ),
        ),
        for (final e in rail)
          if (e.folder case final f?) ...[
            _ServerDropTarget(
              state: state,
              anchor: ServerLayout.folderKey(f.id),
              canHold: true,
              round: false,
              child: ListTile(
                leading: _FolderTile(f, e.servers, size: 40, open: f.open),
                title: Text(
                  _folderTitle(f, e.servers),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: !f.open && e.servers.any((g) => g.unread) ? FontWeight.w700 : null),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (e.servers.fold<int>(0, (n, g) => n + state.mentionsIn(g)) case final n when n > 0 && !f.open)
                      Badge(label: Text(n > 99 ? '99+' : '$n'), backgroundColor: danger, textColor: Colors.white),
                    AnimatedRotation(
                      duration: Motion.time(context, 160),
                      curve: Motion.enter,
                      turns: f.open ? .5 : 0,
                      child: const Icon(Icons.expand_more, color: mutedText),
                    ),
                  ],
                ),
                onTap: () {
                  f.open = !f.open;
                  state.serverFoldersChanged();
                },
                onLongPress: () => showFolderSettings(context, state, f),
              ),
            ),
            MotionSize(
              child: !f.open ? null : Column(
                children: [for (final g in e.servers) _serverTile(context, g, indent: true)],
              ),
            ),
          ] else
            _serverTile(context, e.server),
        _ServerDropTarget(
          state: state,
          anchor: rail.isEmpty ? '' : _entryKey(rail.last),
          after: true,
          round: false,
          child: ListTile(
            leading: CircleAvatar(
              radius: 20,
              backgroundColor: cardColor,
              child: Icon(Icons.add, color: accent),
            ),
            title: Text(context.l10n.createJoinServer),
            onTap: () {
              onPicked?.call();
              showAddGroup(context, state);
            },
          ),
        ),
      ],
    );
  }
}

/// The group's text channels, then its voice rooms with the people in each.
class RoomsPanel extends StatelessWidget {
  const RoomsPanel(this.state, this.group, {super.key, this.showHeader = true, this.onMembers});
  final AppState state;
  final Group group;
  final bool showHeader;

  /// On phones, where the members aren't shown beside the channels: opens them.
  final VoidCallback? onMembers;

  /// The server's name, how many are in it, and its menu.
  Widget _header(BuildContext context, {bool onBanner = false}) => Row(
    children: [
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              group.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            Text(
              memberCount(group),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: onBanner ? Colors.white70 : mutedText, fontSize: 12),
            ),
          ],
        ),
      ),
      if (onMembers != null)
        IconButton(tooltip: 'Members', icon: const Icon(Icons.people_alt_outlined), onPressed: onMembers),
      GroupMenu(state, group),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          if (group.banner case final banner?)
            // With a banner: the name over its bottom edge, on a shade so it stays readable.
            Container(
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.black26)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: AspectRatio(
                  aspectRatio: bannerAspect,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ServerBanner(groupId: group.id, version: banner),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x33000000), Color(0x00000000), Color(0xB3000000)],
                            stops: [0, .4, 1],
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: SizedBox(
                          height: 56,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 16),
                            child: _header(context, onBanner: true),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            Container(
              height: 56,
              padding: const EdgeInsets.only(left: 16),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.black26)),
              ),
              child: _header(context),
            ),
        Expanded(
          // Right-click anywhere in the list (not on a row) to add a channel, voice room or category.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapUp: group.can(ServerPermission.manageChannels)
                ? (d) => _settingsMenu(context, state, group, d.globalPosition)
                : null,
            child: RefreshIndicator(
              onRefresh: () => state.reloadGroup(),
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                children: [
                  // Channels and rooms in no category first, then each category with its own (see _ChannelTree).
                  _HeldTree(state, group),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The channel list ([_ChannelTree]), kept as it is while everything in it is the same: someone's status or game isn't
/// in it. It has the call you're in, so what happens there builds it again.
class _HeldTree extends StatefulWidget {
  const _HeldTree(this.state, this.group);
  final AppState state;
  final Group group;

  @override
  State<_HeldTree> createState() => _HeldTreeState();
}

class _HeldTreeState extends State<_HeldTree> {
  final _settled = GroupTurn((a, b) => a.sameInList(b));

  // Someone you just moved, and a room you just left, show as they will be for a few seconds. Then the server's word
  // counts again, also when nothing else happens.
  Timer? _again;
  int _turn = 0;

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    _again?.cancel();
    final ends = [?state.moveEnds, ?state.voice.leftEnds]..sort();
    _again = ends.isEmpty
        ? null
        : Timer(ends.first.difference(DateTime.now()), () => setState(() => _turn++));
    return _Held([
      state.rev,
      state.voice.rev,
      namesTurn,
      _settled.of(widget.group),
      _turn,
    ], () => _ChannelTree(state, widget.group));
  }
}

/// One row of the channel list: a category's header, a text channel or a voice room.
sealed class _Entry {
  String get key;
}

class _Header extends _Entry {
  _Header(this.category);
  final ChannelCategory category;
  @override
  String get key => 'category:${category.id}';
}

class _Channel extends _Entry {
  _Channel(this.channel);
  final TextChannel channel;
  @override
  String get key => 'channel:${channel.id}';
}

class _Room extends _Entry {
  _Room(this.room);
  final VoiceRoom room;
  @override
  String get key => 'room:${room.id}';
}

/// The server's channels and voice rooms: those in no category at the top, then each category (its header, then its
/// channels and rooms, mixed, in their order). A category's header folds it away. Those who can manage channels drag
/// anything anywhere (a channel into another category, a room above a channel, a whole category up or down, with
/// everything in it under its header while it's dragged), with the mouse straight away or on a phone by holding it
/// first; the new order shows at once and is then saved.
class _ChannelTree extends StatefulWidget {
  const _ChannelTree(this.state, this.group);
  final AppState state;
  final Group group;

  @override
  State<_ChannelTree> createState() => _ChannelTreeState();
}

class _ChannelTreeState extends State<_ChannelTree> {
  /// Folded categories (for as long as the app is open).
  static final _folded = <String>{};

  /// The order just chosen by dragging, until the server has it.
  List<_Entry>? moved;

  // On a phone, holding a row picks it up to move it; letting go without moving it opens its menu instead (see
  // _settingsMenu). The finger being followed, where it went down, whether it went far from there, and the row it
  // picked up.
  int? _pointer;
  Offset _downAt = Offset.zero;
  bool _strayed = false;
  _Entry? _held;

  /// The category being dragged (its id): what's in it leaves the list and goes along under its header (see _list).
  String? _carried;

  void _down(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _downAt = e.position;
    _strayed = false;
    _held = null;
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final held = _held;
    final stayed = !_strayed;
    final at = _downAt;
    _pointer = null;
    _held = null;
    // After the list has put the row back down.
    if (_touchFirst && held != null && stayed) {
      Future<void>.delayed(Duration.zero, () {
        if (mounted) {
          unawaited(
            _settingsMenu(
              context,
              widget.state,
              group,
              at,
              edit: _editLabel(held),
              open: () => _openSettings(held),
              categoryId: _categoryOf(held),
            ),
          );
        }
      });
    }
  }

  /// The options of a channel, room or category (what its … button opens).
  Future<void> _openSettings(_Entry entry) => switch (entry) {
    _Header(:final category) =>
      _CategoryHeader(widget.state, group, category, folded: false, onFold: () {})._menu(context),
    _Channel(:final channel) => channelMenu(context, widget.state, group, channel),
    _Room(:final room) => roomMenu(context, widget.state, group, room),
  };

  /// "Edit channel", "Edit voice room" or "Edit category", for the right-click menu.
  String _editLabel(_Entry entry) => switch (entry) {
    _Header() => 'Edit category',
    _Channel() => 'Edit channel',
    _Room() => 'Edit voice room',
  };

  /// The category of a channel, room or category header, so what's added from its menu goes there too.
  String? _categoryOf(_Entry entry) => switch (entry) {
    _Header(:final category) => category.id,
    _Channel(:final channel) => _inCategory(group, channel.categoryId),
    _Room(:final room) => _inCategory(group, room.categoryId),
  };

  Group get group => widget.group;
  bool get _managing => group.can(ServerPermission.manageChannels);

  /// Everything in order, from the server.
  List<_Entry> _fromGroup() {
    final known = {for (final c in group.categories) c.id};
    final com = group.channels.any((c) => c.isCom);
    List<_Entry> inCategory(String? id) {
      final items = <(_Entry, int, int)>[
        for (final c in group.channels)
          if (!c.isComChat && c.kind != 'com-party' && (known.contains(c.categoryId) ? c.categoryId : null) == id)
            (_Channel(c), c.position, 0),
        for (final r in group.rooms)
          if (!(com && r.id.startsWith('com-')) && (known.contains(r.categoryId) ? r.categoryId : null) == id)
            (_Room(r), r.position, 1),
      ];
      // In their shared order; the channels first where two share a place (servers from before categories).
      items.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3));
      return [for (final (entry, _, _) in items) entry];
    }

    return [
      ...inCategory(null),
      for (final c in group.categories) ...[_Header(c), ...inCategory(c.id)],
    ];
  }

  /// [all] as shown: without what's in folded categories, and without empty categories for those who can't add to
  /// them.
  List<_Entry> _shown(List<_Entry> all) {
    final shown = <_Entry>[];
    String? folded;
    for (var i = 0; i < all.length; i++) {
      final entry = all[i];
      if (entry is _Header) {
        final empty = i + 1 >= all.length || all[i + 1] is _Header;
        if (empty && !_managing) {
          folded = entry.category.id;
          continue;
        }
        folded = _folded.contains(entry.category.id) ? entry.category.id : null;
        shown.add(entry);
      } else if (folded == null) {
        shown.add(entry);
      }
    }
    return shown;
  }

  Future<void> _move(int from, int to) async {
    final all = moved ?? _fromGroup();
    final shown = _shown(all);
    if (from == to || from >= shown.length) return;
    final dragged = shown[from];
    // What each header holds, folded or not, so a folded category's channels go where it goes.
    final held = <String, List<_Entry>>{};
    final loose = <_Entry>[];
    String? current;
    for (final entry in all) {
      if (entry is _Header) {
        current = entry.category.id;
        held[current] = [];
      } else if (current == null) {
        loose.add(entry);
      } else {
        held[current]!.add(entry);
      }
    }
    final List<_Entry> next;
    if (dragged is _Header) {
      // A whole category moves: it goes after as many other headers as are above where it was dropped.
      final rest = shown.toList()..removeAt(from);
      final above = rest.take(to).whereType<_Header>().length;
      final headers = all.whereType<_Header>().toList();
      // Put down where it was (among its own channels, say): nothing to save.
      if (headers.indexOf(dragged) == above) return;
      headers
        ..remove(dragged)
        ..insert(above, dragged);
      next = [
        ...loose,
        for (final h in headers) ...[h, ...held[h.category.id]!],
      ];
    } else {
      // A channel or room goes where it was dropped, into the category whose header is above it (or none). What's
      // in folded categories (not shown) stays right after its header.
      final order = shown.toList();
      order.insert(to, order.removeAt(from));
      final shownNow = shown.toSet();
      next = [
        for (final entry in order) ...[
          entry,
          if (entry is _Header) ...held[entry.category.id]!.where((e) => !shownNow.contains(e)),
        ],
      ];
    }
    setState(() => moved = next);
    try {
      String? under;
      final items = <({bool room, String id, String? categoryId})>[];
      for (final entry in next) {
        switch (entry) {
          case _Header(:final category):
            under = category.id;
          case _Channel(:final channel):
            items.add((room: false, id: channel.id, categoryId: under));
          case _Room(:final room):
            items.add((room: true, id: room.id, categoryId: under));
        }
      }
      final saved = await widget.state.api.saveLayout(
        group.id,
        categories: [for (final h in next.whereType<_Header>()) h.category.id],
        items: items,
      );
      // Something else moved meanwhile: that order shows, and the next move starts from it, until it's saved too.
      if (identical(moved, next)) widget.state.setGroup(saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted && identical(moved, next)) setState(() => moved = null);
    }
  }

  Widget _row(_Entry entry, Widget Function(Widget) grip) => switch (entry) {
    _Header(:final category) => grip(
      _CategoryHeader(
        widget.state,
        group,
        category,
        folded: _folded.contains(category.id),
        onFold: () => setState(() {
          if (!_folded.remove(category.id)) _folded.add(category.id);
        }),
      ),
    ),
    _Channel(:final channel) => grip(_ChannelTile(widget.state, group, channel)),
    // Only a room's own row picks it up: the people under it can be dragged to another room instead.
    _Room(:final room) => _RoomTile(
      widget.state,
      group,
      room,
      current: widget.state.voice.roomId == room.id,
      grip: grip,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final shown = _shown(moved ?? _fromGroup());
    if (!_managing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // (each painted by itself: the mouse moving down the list lights up one after the other)
        children: [
          for (final entry in shown)
            RepaintBoundary(key: ValueKey(entry.key), child: _row(entry, (child) => child)),
        ],
      );
    }
    return Listener(
      onPointerDown: _down,
      onPointerMove: (e) {
        if (e.pointer == _pointer && (e.position - _downAt).distance > 18) _strayed = true;
      },
      onPointerUp: _up,
      onPointerCancel: (e) {
        if (e.pointer != _pointer) return;
        _pointer = null;
        _held = null;
      },
      child: _list(shown),
    );
  }

  /// The channels and rooms of [shown] under the category being dragged.
  List<_Entry> _carriedRows(List<_Entry> shown) {
    final rows = <_Entry>[];
    String? under;
    for (final entry in shown) {
      if (entry is _Header) {
        under = entry.category.id;
      } else if (under != null && under == _carried) {
        rows.add(entry);
      }
    }
    return rows;
  }

  /// The dragged category is down again: its channels and rooms are back in the list.
  void _putDown() {
    if (mounted && _carried != null) setState(() => _carried = null);
  }

  Widget _list(List<_Entry> shown) {
    // The rows of the category being dragged are under its header, in the card that follows the pointer: in the list
    // they have no height meanwhile (they stay in it: the list drops a drag when its length changes).
    final carried = _carried == null ? const <_Entry>{} : _carriedRows(shown).toSet();
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderStart: (index) {
        final held = index < shown.length ? shown[index] : null;
        _held = held;
        if (held is _Header) setState(() => _carried = held.category.id);
      },
      onReorderItem: _move,
      proxyDecorator: (child, index, animation) {
        // As they are now (who's in a room can change during the drag).
        final header = index < shown.length ? shown[index] : null;
        final rows = header is _Header && header.category.id == _carried
            ? _carriedRows(_shown(moved ?? _fromGroup()))
            : const <_Entry>[];
        return _Dragged(
          animation: animation,
          onDown: _putDown,
          child: Material(
            color: cardColor,
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: rows.isEmpty
                ? child
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [child, for (final entry in rows) _row(entry, (row) => row)],
                  ),
          ),
        );
      },
      children: [
        for (final (index, entry) in shown.indexed)
          KeyedSubtree(
            key: ValueKey(entry.key),
            child: carried.contains(entry)
                ? const SizedBox.shrink()
                : _row(
                    entry,
                    (child) => _touchFirst
                        ? ReorderableDelayedDragStartListener(index: index, child: child)
                        : _HeldDragStartListener(index: index, child: child),
                  ),
          ),
      ],
    );
  }
}

/// Picks a row of the channel list up with the mouse once the button has been down for a moment. Flutter's own listener
/// does it from the second pixel on, however short the press: a click while the mouse was going on to the next thing
/// moved the channel for the whole server, and one with an unsteady hand didn't open it.
class _HeldDragStartListener extends ReorderableDragStartListener {
  const _HeldDragStartListener({required super.index, required super.child});

  @override
  MultiDragGestureRecognizer createRecognizer() => _HeldDragRecognizer(debugOwner: this);
}

class _HeldDragRecognizer extends MultiDragGestureRecognizer {
  _HeldDragRecognizer({super.debugOwner});

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _HeldDrag(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'held drag';
}

class _HeldDrag extends MultiDragPointerState {
  _HeldDrag(super.initialPosition, super.kind, super.gestureSettings) {
    // Longer than a click takes, and over before a row that's being dragged gets anywhere.
    _click = Timer(const Duration(milliseconds: 150), () {
      _click = null;
      if (_start case final start?) {
        _start = null;
        start(initialPosition);
      } else {
        checkForResolutionAfterMove();
      }
    });
  }

  /// Runs while it can still be a click.
  Timer? _click;
  GestureMultiDragStartCallback? _start;

  /// (Where the mouse went meanwhile is kept: the row is under it as soon as it's picked up.)
  @override
  void checkForResolutionAfterMove() {
    if (_click == null && pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.accepted);
    }
  }

  /// Nothing else wants this press any more (it went too far for a click): still not before its time.
  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_click == null) {
      starter(initialPosition);
    } else {
      _start = starter;
    }
  }

  @override
  void dispose() {
    _click?.cancel();
    super.dispose();
  }
}

/// The card that follows the pointer while a row of the channel list is dragged. [onDown] runs once it's put down: as
/// its drop ends (before the list hears of the new order, so both show together), or when the drag ends some other
/// way.
class _Dragged extends StatefulWidget {
  const _Dragged({required this.animation, required this.onDown, required this.child});
  final Animation<double> animation;
  final VoidCallback onDown;
  final Widget child;

  @override
  State<_Dragged> createState() => _DraggedState();
}

class _DraggedState extends State<_Dragged> {
  bool _down = false;

  @override
  void initState() {
    super.initState();
    widget.animation.addListener(_tick);
  }

  @override
  void didUpdateWidget(_Dragged old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      old.animation.removeListener(_tick);
      widget.animation.addListener(_tick);
    }
  }

  // The list lifts the card (forward) and lets it settle where it's dropped (back to the start).
  void _tick() {
    if (!widget.animation.isDismissed || _down) return;
    _down = true;
    widget.onDown();
  }

  @override
  void dispose() {
    widget.animation.removeListener(_tick);
    if (!_down) {
      final onDown = widget.onDown;
      WidgetsBinding.instance.addPostFrameCallback((_) => onDown());
    }
    super.dispose();
  }

  // Nothing in the card answers the pointer (no hover on the rows it passes over).
  @override
  Widget build(BuildContext context) => IgnorePointer(child: widget.child);
}

/// A category's name above its channels and rooms. Tapping it folds them away; those who can manage channels add a
/// channel or room to it with +, and rename or delete it from its menu (deleting keeps what's in it).
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader(this.state, this.group, this.category, {required this.folded, required this.onFold});
  final AppState state;
  final Group group;
  final ChannelCategory category;
  final bool folded;
  final VoidCallback onFold;

  Future<void> _menu(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tag),
              title: const Text('Add a text channel here'),
              onTap: () => Navigator.pop(context, 'channel'),
            ),
            ListTile(
              leading: const Icon(Icons.volume_up_outlined),
              title: const Text('Add a voice room here'),
              onTap: () => Navigator.pop(context, 'room'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename category'),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Who can see it'),
              subtitle: Text(
                category.viewRoles == null ? 'Everyone' : 'Private',
                style: const TextStyle(color: mutedText),
              ),
              onTap: () => Navigator.pop(context, 'private'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: danger),
              title: const Text('Delete category', style: TextStyle(color: danger)),
              subtitle: const Text('Its channels and rooms stay, outside any category.'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    try {
      switch (choice) {
        case 'channel':
          await addChannel(context, state, group, categoryId: category.id);
        case 'room':
          await addRoom(context, state, group, categoryId: category.id);
        case 'rename':
          final name = await askText(
            context,
            title: 'Rename category',
            label: 'Category name',
            initial: category.name,
            action: 'Save',
          );
          if (name != null) state.setGroup(await state.api.renameCategory(category.id, name));
        case 'private':
          final chosen = await showAppDialog<({List<String>? roles, List<String>? join})>(
            context: context,
            builder: (_) => PrivacyDialog(group: group, title: category.name, category: true, roles: category.viewRoles),
          );
          if (chosen != null) state.setGroup(await state.api.setCategoryAccess(category.id, chosen.roles));
        case 'delete':
          if (await confirm(
            context,
            title: 'Delete ${category.name}?',
            message: 'Its channels and rooms aren’t deleted: they move above the categories.',
            action: 'Delete',
          )) {
            state.setGroup(await state.api.deleteCategory(category.id));
          }
      }
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final managing = group.can(ServerPermission.manageChannels);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onFold,
        // Right-click: a menu with its settings (on a phone, holding it does the same; see _ChannelTreeState).
        onSecondaryTapUp: managing
            ? (d) => _settingsMenu(
                context,
                state,
                group,
                d.globalPosition,
                edit: 'Edit category',
                open: () => _menu(context),
                categoryId: category.id,
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 0, 2),
          child: Row(
            children: [
              AnimatedRotation(
                turns: folded ? 0 : .25,
                duration: Motion.time(context, 160),
                curve: Motion.enter,
                child: const Icon(Icons.chevron_right, size: 16, color: mutedText),
              ),
              const SizedBox(width: 2),
              if (category.viewRoles != null) ...[
                const Icon(Icons.lock_outline, size: 12, color: mutedText),
                const SizedBox(width: 3),
              ],
              Expanded(
                child: Text(
                  category.name.toUpperCase(),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8),
                ),
              ),
              if (managing) ...[
                IconButton(
                  tooltip: 'Add to ${category.name}',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.add, size: 18, color: mutedText),
                  onPressed: () => _add(context),
                ),
                IconButton(
                  tooltip: 'Category options',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.more_horiz, size: 18, color: mutedText),
                  onPressed: () => _menu(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// + on the header: a text channel or a voice room, in this category.
  Future<void> _add(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tag),
              title: const Text('Text channel'),
              onTap: () => Navigator.pop(context, 'channel'),
            ),
            ListTile(
              leading: const Icon(Icons.volume_up_outlined),
              title: const Text('Voice room'),
              onTap: () => Navigator.pop(context, 'room'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'channel') {
      await addChannel(context, state, group, categoryId: category.id);
    } else if (choice == 'room') {
      await addRoom(context, state, group, categoryId: category.id);
    }
  }
}

/// Makes a category (at the bottom of the list).
Future<void> addCategory(BuildContext context, AppState state, Group group) async {
  final name = await askText(context, title: 'New category', label: 'Category name', action: 'Create');
  if (name == null) return;
  try {
    state.setGroup(await state.api.addCategory(group.id, name));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// A text channel: # and its name, in bold with a count while it has messages you haven't seen.
class _ChannelTile extends StatelessWidget {
  const _ChannelTile(this.state, this.group, this.channel);
  final AppState state;
  final Group group;
  final TextChannel channel;

  @override
  Widget build(BuildContext context) {
    final open = state.chat?.channelId == channel.id;
    final unread = open ? 0 : channel.unread;
    // Like Discord: a new message just puts a dot beside the channel; one for you (an @mention or a reply) is counted.
    final mentions = open ? 0 : channel.mentions;
    // On a phone, going back to the list closes the channel: it stays marked as the one you're in.
    final here = open ||
        (state.chat == null && MediaQuery.sizeOf(context).width < 820 && state.lastChannelId == channel.id);
    final bright = here || unread > 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (unread > 0)
            Positioned(
              left: -7,
              top: 0,
              bottom: 0,
              child: Center(
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                ),
              ),
            ),
          _tile(context, here, unread, mentions, bright),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, bool open, int unread, int mentions, bool bright) {
    // COM opens and closes a report's channel itself: there's nothing to change about it.
    final manage = group.can(ServerPermission.manageChannels) && !channel.isComReport;
    return MotionSurface(
      color: open ? cardColor : Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => openChannel(context, state, channel),
        // On a phone, holding a channel picks it up to move it, and letting go without moving it opens its menu (see
        // _ChannelTreeState); its options are also on the … button.
        onLongPress: manage && !_touchFirst
            ? () => channelMenu(context, state, group, channel)
            : null,
        onSecondaryTapUp: manage
            ? (d) => _settingsMenu(
                context,
                state,
                group,
                d.globalPosition,
                edit: 'Edit channel',
                open: () => channelMenu(context, state, group, channel),
                categoryId: _inCategory(group, channel.categoryId),
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              // A lock on channels only some roles can see (shown to those who manage channels).
              Icon(channelIcon(channel), size: 20, color: bright ? Colors.white : mutedText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  channelLabel(context, channel),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600,
                    color: bright ? Colors.white : mutedText,
                  ),
                ),
              ),
              if (mentions > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: danger, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    mentions > 99 ? '99+' : '$mentions',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              if (manage)
                InkWell(
                  onTap: () => channelMenu(context, state, group, channel),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(Icons.more_horiz, size: 18, color: mutedText),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Right-click in the channel list (or hold a row on a phone), for those who manage channels: a small menu at [at] to
/// add a channel, voice room or category, and, on a channel, room or category, [edit] to open its options ([open]).
/// What's added from a row goes into its category ([categoryId]).
Future<void> _settingsMenu(
  BuildContext context,
  AppState state,
  Group group,
  Offset at, {
  String? edit,
  Future<void> Function()? open,
  String? categoryId,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem(
    value: value,
    child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 10), Text(label)]),
  );
  final picked = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      if (edit != null && open != null) ...[item('edit', Icons.edit_outlined, edit), const PopupMenuDivider()],
      item('channel', Icons.tag, 'Add channel'),
      item('room', Icons.volume_up_outlined, 'Add voice room'),
      item('category', Icons.create_new_folder_outlined, 'Add category'),
    ],
  );
  if (picked == null || !context.mounted) return;
  switch (picked) {
    case 'edit':
      await open?.call();
    case 'channel':
      await addChannel(context, state, group, categoryId: categoryId);
    case 'room':
      await addRoom(context, state, group, categoryId: categoryId);
    case 'category':
      await addCategory(context, state, group);
  }
}

/// [id] if the server still has that category (else null: outside any category).
String? _inCategory(Group group, String? id) => group.categories.any((c) => c.id == id) ? id : null;

/// Phones and tablets (also in a browser there): moving things starts with holding them, so the list still scrolls.
bool get _touchFirst => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// On a phone's channel list: opens the channel marked as the one you're in (the server's last channel), if any.
/// On Home's list it's the DM or group chat last opened on this device.
bool _openMarkedChannel(BuildContext context, AppState state) {
  if (state.showFriends) {
    final id = state.lastOpenedDmId;
    final dm = id == null ? null : state.dms.where((d) => d.id == id).firstOrNull;
    if (dm == null) return false;
    openDm(context, state, dm);
    return true;
  }
  final group = state.group;
  if (group == null) return false;
  final id = state.chat?.channelId ?? state.lastChannelId;
  final channel = group.channels.where((c) => c.id == id).firstOrNull;
  if (channel == null) return false;
  openChannel(context, state, channel);
  return true;
}

/// Opens a channel: beside the list on a PC or tablet, as its own page on a phone.
void openChannel(BuildContext context, AppState state, TextChannel channel) {
  state.openChannel(channel);
  if (MediaQuery.sizeOf(context).width < 820) {
    final groupId = state.group?.id;
    rememberChat(
      (c) => openChannel(c, state, channel),
      () => !state.showFriends && state.group?.id == groupId && state.group!.channels.any((x) => x.id == channel.id),
    );
    final chat = state.chat!; // taken now: the page's builder runs again later, when this may be another or none
    Navigator.push(context, SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)));
  }
}

/// The kinds of text channel a server can have, as (id, name, what it's for, icon).
const channelKinds = [
  ('text', 'Text channel', 'Everyone can chat.', Icons.tag),
  (
    'announcement',
    'Announcements',
    'Everyone reads; only people who can manage messages post.',
    Icons.campaign_outlined,
  ),
  ('rules', 'Rules', 'Everyone reads; only people who can manage channels write.', Icons.gavel_rounded),
  (
    'audit',
    'Audit log',
    'Lists what moderators do (kicks, bans, mutes, deleted messages, roles, channels). Only '
        'moderators see it, and nobody can write in it.',
    Icons.shield_outlined,
  ),
  (
    'tickets',
    'Tickets',
    'Bug reports, support requests, questions: you choose the types. People add to them (and vote, if on); '
        'moderators and helper roles set their status. Can be private: each person sees only their own.',
    Icons.confirmation_number_outlined,
  ),
  (
    'updates',
    'Updates',
    'Destinova posts each update here: what\'s new and what to test. Only moderators write. '
        'Only Destinova\'s admins can make one.',
    Icons.new_releases_outlined,
  ),
  (
    'guess',
    'Guess the rank',
    'People post a gameplay clip and the rank they were; everyone else watches and guesses it. Points and a '
        'leaderboard. Only Destinova\'s admins can make one.',
    Icons.military_tech_outlined,
  ),
];

// Preserve names customized by the owner. Only translate the original COM channel labels.
String channelLabel(BuildContext context, TextChannel channel) => switch ((channel.kind, channel.name)) {
  ('com', 'play') => context.l10n.comPlay,
  ('com-history', 'history') => context.l10n.comHistory,
  ('com-ranks', 'rank-leaderboards') => context.l10n.comBoards,
  ('com-log', 'staff-log') => context.l10n.comStaffLog,
  _ => channel.name,
};

/// A channel's icon in the list: its kind's, or a lock on a normal channel only some roles can see.
IconData channelIcon(TextChannel channel) => switch (channel.kind) {
  'com-history' => Icons.history_rounded,
  'com-ranks' => Icons.leaderboard_outlined,
  'com-log' => Icons.manage_search_rounded,
  'com-ticket' => Icons.flag_outlined,
  'com-report' => Icons.forum_outlined,
  'com' => Icons.play_circle_outline,
  'text' => channel.viewRoles != null ? Icons.lock_outline : Icons.tag,
  _ => channelKinds.firstWhere((k) => k.$1 == channel.kind, orElse: () => channelKinds.first).$4,
};

Future<void> addChannel(BuildContext context, AppState state, Group group, {String? categoryId}) async {
  final field = TextEditingController();
  var kind = 'text';
  final made = await showAppDialog<(String, String)>(
    context: context,
    builder: (context) => DisposeWith(
      [field],
      child: StatefulBuilder(
        builder: (context, setState) {
          void done() {
            final name = field.text.trim();
            if (name.isNotEmpty) Navigator.pop(context, (name, kind));
          }

          return AlertDialog(
            title: const Text('New channel'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: field,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Channel name'),
                      onSubmitted: (_) => done(),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Channel type',
                      style: TextStyle(fontSize: 13, color: mutedText, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    for (final (id, name, about, icon) in channelKinds)
                      if ((id != 'updates' && id != 'guess') || state.admin)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          selected: kind == id,
                          selectedTileColor: accent.withValues(alpha: .12),
                          leading: Icon(icon),
                          title: Text(name),
                          subtitle: Text(about, style: const TextStyle(fontSize: 12)),
                          trailing: kind == id ? Icon(Icons.check_circle, color: accent) : null,
                          onTap: () => setState(() => kind = id),
                        ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: done, child: const Text('Create')),
            ],
          );
        },
      ),
    ),
  );
  if (made == null) return;
  final (name, chosen) = made;
  try {
    await state.api.addChannel(group.id, name, kind: chosen, categoryId: categoryId);
    await state.reloadGroup();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> channelMenu(BuildContext context, AppState state, Group group, TextChannel channel) async {
  final choice = await showModalBottomSheet<String>(
    sheetAnimationStyle: sheetMotion(context),
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Rename channel'),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Who can see and write'),
            onTap: () => Navigator.pop(context, 'access'),
          ),
          // Slow mode: not for the audit log (nobody writes in it) nor a tickets channel (tickets, not messages).
          if (channel.kind != 'audit' && channel.kind != 'tickets' && channel.kind != 'guess' && !channel.isCom)
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Slow mode'),
              subtitle: Text(
                channel.slowMode == 0 ? 'Off' : _SlowModeDialog.label(channel.slowMode),
                style: const TextStyle(color: mutedText),
              ),
              onTap: () => Navigator.pop(context, 'slow'),
            ),
          // Links only: every message has to have a link (moderators can still write anything).
          if (channel.kind != 'audit' && channel.kind != 'tickets' && channel.kind != 'guess' && !channel.isCom)
            SwitchListTile(
              secondary: const Icon(Icons.link),
              title: const Text('Links only'),
              subtitle: const Text('Every message needs a link', style: TextStyle(color: mutedText)),
              value: channel.linksOnly,
              onChanged: (_) => Navigator.pop(context, 'links'),
            ),
          if (!channel.isCom) ListTile(
            leading: const Icon(Icons.delete_outline, color: danger),
            title: const Text('Delete channel', style: TextStyle(color: danger)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    if (choice == 'access') {
      final access = await showAppDialog<(List<String>?, List<String>?)>(
        context: context,
        builder: (_) => _ChannelAccessDialog(group, channel),
      );
      if (access == null) return;
      await state.api.setChannelAccess(channel.id, viewRoles: access.$1, sendRoles: access.$2);
    } else if (choice == 'slow') {
      final seconds = await showAppDialog<int>(context: context, builder: (_) => _SlowModeDialog(channel));
      if (seconds == null || seconds == channel.slowMode) return;
      await state.api.setSlowMode(channel.id, seconds);
    } else if (choice == 'links') {
      await state.api.setLinksOnly(channel.id, !channel.linksOnly);
    } else if (choice == 'rename') {
      final name = await askText(
        context,
        title: 'Rename channel',
        label: 'Channel name',
        initial: channel.name,
        action: 'Save',
      );
      if (name != null) await state.api.renameChannel(channel.id, name);
    } else if (await confirm(
      context,
      title: 'Delete #${channel.name}?',
      message: 'Its messages are deleted for everyone.',
      action: 'Delete',
    )) {
      await state.api.deleteChannel(channel.id);
    }
    await state.reloadGroup();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Slow mode for a channel: how long everyone has to wait between their messages. Gives the seconds (0: off).
class _SlowModeDialog extends StatelessWidget {
  const _SlowModeDialog(this.channel);
  final TextChannel channel;

  /// The waits the server takes, in seconds.
  static const choices = [0, 5, 10, 30, 60, 300, 900, 3600];

  static String label(int seconds) => switch (seconds) {
    0 => 'Off',
    < 60 => '$seconds seconds',
    60 => '1 minute',
    < 3600 => '${seconds ~/ 60} minutes',
    _ => '1 hour',
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Slow mode in #${channel.name}'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Everyone waits this long between their messages here. People who can manage messages or channels, '
              'and roles with “Ignore slow mode”, don’t have to.',
              style: TextStyle(color: mutedText, fontSize: 13),
            ),
            const SizedBox(height: 8),
            for (final seconds in choices)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(label(seconds)),
                trailing: seconds == channel.slowMode ? Icon(Icons.check, color: accent) : null,
                onTap: () => Navigator.pop(context, seconds),
              ),
          ],
        ),
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
  );
}

/// Who can see a channel, and who can send messages in it: everyone, or only some roles. The owner, admins and people
/// who can manage channels always can. Gives (see, send): role ids, or null for everyone.
class _ChannelAccessDialog extends StatefulWidget {
  const _ChannelAccessDialog(this.group, this.channel);
  final Group group;
  final TextChannel channel;

  @override
  State<_ChannelAccessDialog> createState() => _ChannelAccessDialogState();
}

class _ChannelAccessDialogState extends State<_ChannelAccessDialog> {
  late Set<String>? see = widget.channel.viewRoles?.toSet();
  late Set<String>? send = widget.channel.sendRoles?.toSet();

  /// Roles that always see and write here: admin, or allowed to manage channels.
  bool _manages(Role role) => role.permissions.contains('admin') || role.permissions.contains('manage_channels');

  /// One of the two choices of a part (everyone, or only some roles), as a big row you tap.
  Widget _choice(IconData icon, String title, String detail, bool selected, VoidCallback onTap) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? accent.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? accent : lineColor, width: selected ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, color: selected ? accent : mutedText),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(detail, style: const TextStyle(color: mutedText, fontSize: 12.5)),
                    ],
                  ),
                ),
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: selected ? accent : mutedText),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A role you can tick, with what's special about it underneath.
  Widget _roleRow(Role role, Set<String> chosen, void Function(Set<String>?) change, {required bool seeing}) {
    final manager = _manages(role);
    final blind = !seeing && see != null && !see!.contains(role.id) && !manager;
    final ticked = manager || chosen.contains(role.id);
    final String? note = manager
        ? 'Always can: it can manage channels'
        : blind
        ? 'Can’t see this channel, so can’t write in it'
        : (seeing && ticked && role.auto)
        ? 'Given to everyone who joins, so everyone will see it'
        : null;
    final warn = seeing && ticked && role.auto && !manager;
    return CheckboxListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      controlAffinity: ListTileControlAffinity.leading,
      value: ticked,
      onChanged: manager || blind ? null : (on) => change({...chosen.where((id) => id != role.id), if (on == true) role.id}),
      title: Row(
        children: [
          CircleAvatar(backgroundColor: roleColor(role.color), radius: 6),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              role.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, color: blind ? mutedText : null),
            ),
          ),
        ],
      ),
      subtitle: note == null
          ? null
          : Text(note, style: TextStyle(fontSize: 12, color: warn ? Colors.orangeAccent : mutedText)),
    );
  }

  Widget _part({
    required IconData icon,
    required String title,
    required String everyone,
    required String everyoneDetail,
    required String someDetail,
    required Set<String>? chosen,
    required void Function(Set<String>?) change,
    required bool seeing,
  }) {
    final roles = widget.group.roles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ],
        ),
        const SizedBox(height: 10),
        _choice(Icons.public, everyone, everyoneDetail, chosen == null, () => change(null)),
        _choice(Icons.lock_outline, 'Only some roles', someDetail, chosen != null, () => change(chosen ?? <String>{})),
        if (chosen != null) ...[
          const SizedBox(height: 4),
          if (roles.isEmpty)
            const Text(
              'This server has no roles yet. Make them in Server settings → Roles.',
              style: TextStyle(color: mutedText),
            )
          else ...[
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 2),
              child: Text('Tick the roles that can:', style: TextStyle(color: mutedText, fontSize: 13)),
            ),
            for (final role in roles) _roleRow(role, chosen, change, seeing: seeing),
            if (chosen.isEmpty)
              const Padding(
                padding: EdgeInsets.only(left: 4, top: 4),
                child: Text(
                  'No role ticked: only the owner, admins and people who can manage channels can.',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                ),
              ),
          ],
        ],
      ],
    );
  }

  String _names(Set<String>? ids) {
    if (ids == null) return 'everyone';
    final names = [
      for (final role in widget.group.roles)
        if (ids.contains(role.id) && !_manages(role)) role.name,
    ];
    final managers = [
      for (final role in widget.group.roles)
        if (_manages(role)) role.name,
    ];
    final always = managers.isEmpty
        ? ''
        : ' (and ${managers.join(', ')}: ${managers.length == 1 ? 'it manages' : 'they manage'} channels)';
    return (names.isEmpty ? 'only the owner and admins' : names.join(', ')) + always;
  }

  @override
  Widget build(BuildContext context) {
    final category = categoryIn(widget.group, widget.channel.categoryId);
    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('#${widget.channel.name}'),
          const SizedBox(height: 4),
          const Text('Who can see and write here', style: TextStyle(color: mutedText, fontSize: 14)),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _part(
                icon: Icons.visibility_outlined,
                title: 'Who can see this channel',
                everyone: 'Everyone in the server',
                everyoneDetail: 'Anyone who joins can see it and read its messages.',
                someDetail: 'Hidden from everyone else: they won’t see it in the list.',
                chosen: see,
                change: (v) => setState(() => see = v),
                seeing: true,
              ),
              const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Divider(height: 1)),
              _part(
                icon: Icons.edit_outlined,
                title: 'Who can send messages',
                everyone: 'Everyone who can see it',
                everyoneDetail: 'Anyone who sees the channel can write in it.',
                someDetail: 'Others can read it but can’t write.',
                chosen: send,
                change: (v) => setState(() => send = v),
                seeing: false,
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: lineColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('In short', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text('Sees it: ${_names(see)}'),
                    const SizedBox(height: 2),
                    Text('Writes in it: ${send == null ? (see == null ? 'everyone' : 'everyone who sees it') : _names(send)}'),
                    if (category?.viewRoles != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'It’s in ${category!.name}, which is private: only people who can see that category see it.',
                        style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 6),
                    const Text(
                      'The owner, admins and people who can manage channels can always see and write here.',
                      style: TextStyle(color: mutedText, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, (see?.toList(), send?.toList())), child: const Text('Save')),
      ],
    );
  }
}

/// Someone being dragged from one voice room to another (on a PC, by people who can move them).
class _DraggedPerson {
  const _DraggedPerson(this.id, this.name, this.fromRoomId);
  final String id, name, fromRoomId;
}

class _RoomTile extends StatelessWidget {
  const _RoomTile(this.state, this.group, this.room, {required this.current, required this.grip});
  final AppState state;
  final Group group;
  final VoiceRoom room;
  final bool current;

  /// Wraps the room's own row, which picks the room up to put the rooms in order.
  final Widget Function(Widget) grip;

  @override
  Widget build(BuildContext context) {
    final voice = state.voice;
    // Your own room shows live (who's talking right now); others come from the server every few seconds.
    final members = current && voice.connected ? voice.members : const <VoiceMember>[];
    final people = current && voice.connected
        ? [
            for (final m in members)
              // Someone you just moved out of it is shown in their new room already.
              if (m.id == state.user?.id || (state.movedTo(m.id) ?? room.id) == room.id)
                (id: m.id, name: m.name, speaking: m.speaking, muted: m.muted, deafened: m.deafened, sharing: m.sharing),
            // Someone you just moved into it, before their app has joined.
            for (final u in room.inVoice)
              if (state.movedTo(u.id) == room.id && !members.any((m) => m.id == u.id))
                (id: u.id, name: u.username, speaking: false, muted: false, deafened: false, sharing: false),
          ]
        : [
            for (final u in room.inVoice)
              // You just left this room: drop your name now instead of when the server next updates.
              if (!(u.id == state.user?.id && voice.justLeft(room.id)))
                (
                  id: u.id,
                  name: u.username,
                  speaking: false,
                  // Muted, deafened and sharing as the server last saw (every few seconds).
                  muted: room.states[u.id]?.muted ?? false,
                  deafened: room.states[u.id]?.deafened ?? false,
                  sharing: room.states[u.id]?.sharing ?? false,
                ),
            // Joining it: you show in the room at once (with a small spinner until the sound is through), as on
            // Discord, instead of after the connection is made.
            if (current && voice.connecting && state.user != null && !room.inVoice.any((u) => u.id == state.user!.id))
              (
                id: state.user!.id,
                name: state.user!.username,
                speaking: false,
                muted: !voice.micOn,
                deafened: voice.deafened,
                sharing: false,
              ),
          ];
    final me = state.user?.id ?? '';
    // On a PC, people who can move someone drag them onto another room (see canMoveIn), and anyone can drag
    // themselves out of the room they're in to join another.
    final canDrag = !_touchFirst;
    final canMoveOthers = canDrag && group.can(ServerPermission.move);
    final mineHere = current && voice.connected;
    // What right-click (or hold) on someone in this room opens, if anything, where it was pressed: see the rows below.
    void Function(Offset)? voicePersonMenu(String id, String name) {
      if (id == me) return null;
      if (current && voice.connected) {
        return (at) => showVoicePersonMenu(context, state, at, id: id, name: name);
      }
      if (!memberActions(group, me, id).any((a) => a.action == 'move' || a.action == 'disconnect')) return null;
      return (at) => showMemberMenu(context, state, group, User(id, name), at);
    }
    Widget person(({String id, String name, bool speaking, bool muted, bool deafened, bool sharing}) p, Widget row) {
      final tappable = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => personMenu(context, state, User(p.id, p.name), server: group),
          child: row,
        ),
      );
      final draggable = p.id == me ? canDrag && mineHere : canMoveOthers && canMoveIn(group, me, p.id);
      if (!draggable) return tappable;
      return Draggable<_DraggedPerson>(
        data: _DraggedPerson(p.id, p.name, room.id),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Material(
          color: cardColor,
          elevation: 6,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Avatar(p.name, size: 22),
                const SizedBox(width: 8),
                Text(group.nameOf(p.name), style: const TextStyle(fontSize: 14, color: Colors.white)),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: .4, child: row),
        child: tappable,
      );
    }

    final tile = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        grip(MotionSurface(
          color: current ? cardColor : Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            // A narrow layout has no call panel behind the channel list.
            // Reopen the current room there without starting another join.
            onTap: current
                ? () {
                    if (MediaQuery.sizeOf(context).width < wideLayoutWidth) {
                      openCurrentCall(context, state);
                    } else {
                      state.closeChannel();
                    }
                  }
                : () async {
                    // Only some roles can join it: say so instead of trying.
                    if (!room.canJoin) {
                      showError(context, 'You can’t join ${room.name}: only some roles can.');
                      return;
                    }
                    // A full room: say so straight away instead of asking "Join …?" first (people who can move
                    // members may still go in, as on the server).
                    if (room.userLimit > 0 &&
                        people.length >= room.userLimit &&
                        !group.can(ServerPermission.move)) {
                      showError(
                        context,
                        '${room.name} is full (${room.userLimit}/${room.userLimit}). Try again when someone leaves.',
                      );
                      return;
                    }
                    if (state.askBeforeJoining && !await confirmJoinVoice(context, state, room.name)) return;
                    await state.joinVoice(room);
                    if (context.mounted && voice.error != null) showError(context, voice.error!);
                  },
            onLongPress: group.can(ServerPermission.manageChannels) && !_touchFirst
                ? () => roomMenu(context, state, group, room)
                : null,
            onSecondaryTapUp: group.can(ServerPermission.manageChannels)
                ? (d) => _settingsMenu(
                    context,
                    state,
                    group,
                    d.globalPosition,
                    edit: 'Edit voice room',
                    open: () => roomMenu(context, state, group, room),
                    categoryId: _inCategory(group, room.categoryId),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.volume_up_rounded, size: 20, color: current ? Colors.white : mutedText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      room.name,
                      style: TextStyle(fontWeight: FontWeight.w600, color: current ? Colors.white : mutedText),
                    ),
                  ),
                  if (room.viewRoles != null || room.joinRoles != null || !room.canJoin)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(Icons.lock_outline, size: 14, color: mutedText),
                    ),
                  // A room with a people limit: how many are in it of how many can be ("3/5"), red when full.
                  if (room.userLimit > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 4),
                      child: Text(
                        '${people.length}/${room.userLimit}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: people.length >= room.userLimit ? danger : mutedText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  if (current && voice.connecting)
                    const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  if (group.can(ServerPermission.manageChannels))
                    InkWell(
                      onTap: () => roomMenu(context, state, group, room),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.more_horiz, size: 18, color: mutedText),
                      ),
                    ),
                ],
              ),
            ),
          ),
        )),
        for (final p in people)
          person(p, GestureDetector(
            // Someone in the room you're in: right-click (or hold) to mute them for you or set their volume (and, as
            // your roles allow, move or disconnect them). Someone in another room: their member menu, when your roles
            // let you move or disconnect them. Opaque so it works across the whole row, like the left click.
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: voicePersonMenu(p.id, p.name) == null
                ? null
                : (d) => voicePersonMenu(p.id, p.name)!(d.globalPosition),
            onLongPressStart: voicePersonMenu(p.id, p.name) == null
                ? null
                : (d) => voicePersonMenu(p.id, p.name)!(d.globalPosition),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, 2, 8, 2),
              child: Row(
                children: [
                  if (mineHere)
                    // Painted on its own: the ring fades as they talk, and the whole room is one item of the list.
                    SpeakerBuilder(
                      voice,
                      p.id,
                      (speaking) => RepaintBoundary(child: Avatar(p.name, size: 26, speaking: speaking)),
                    )
                  else
                    Avatar(p.name, size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: state.isBlocked(p.id)
                        ? Text(
                            group.nameOf(p.name),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              color: mutedText,
                              decoration: TextDecoration.lineThrough,
                            ),
                          )
                        // In their role's colours, with its icon.
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: MemberName(
                              p.name,
                              group: group,
                              userId: p.id,
                              fallback: Colors.white70,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                  ),
                  if (p.sharing) ...[const LiveBadge(small: true), const SizedBox(width: 4)],
                  // You, still connecting (see people above).
                  if (current && voice.connecting && p.id == me) ...[
                    const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5)),
                    const SizedBox(width: 4),
                  ],
                  // You muted them for yourself.
                  if (current && voice.isMutedForMe(p.id)) ...[
                    const Icon(Icons.volume_off_rounded, size: 15, color: danger),
                    const SizedBox(width: 4),
                  ],
                  if (p.deafened)
                    const Icon(Icons.headset_off, size: 15, color: mutedText)
                  else if (p.muted)
                    const Icon(Icons.mic_off, size: 15, color: mutedText),
                ],
              ),
            ),
          )),
        const SizedBox(height: 4),
      ],
    );
    if (!canDrag) return tile;
    return DragTarget<_DraggedPerson>(
      onWillAcceptWithDetails: (d) =>
          d.data.fromRoomId != room.id && ((d.data.id == me && room.canJoin) || (d.data.id != me && canMoveOthers)),
      onAcceptWithDetails: (d) async {
        try {
          if (d.data.id == me) {
            // Yourself: you join that room (as clicking it does).
            await state.joinVoice(room);
            if (context.mounted && voice.error != null) showError(context, voice.error!);
          } else {
            await moveToRoom(context, state, group, User(d.data.id, d.data.name), room);
          }
        } catch (e) {
          if (context.mounted) showError(context, e);
        }
      },
      builder: (context, hovering, _) => hovering.isEmpty
          ? tile
          : DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .12),
                border: Border.all(color: accent.withValues(alpha: .6)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: tile,
            ),
    );
  }
}

/// The group's menu: invite, add a room, rename, leave or delete.
class GroupMenu extends StatelessWidget {
  const GroupMenu(this.state, this.group, {super.key});
  final AppState state;
  final Group group;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      popUpAnimationStyle: popupMotion(context),
      tooltip: 'Server options',
      icon: const Icon(Icons.expand_more),
      onSelected: (choice) async {
        try {
          switch (choice) {
            case 'invite':
              await showInvite(context, state, group);
            case 'mute':
              final mute = !state.alerts.isMuted(group.id);
              state.alerts.setMuted(group.id, mute);
              if (context.mounted) {
                showMessage(
                  context,
                  mute ? '${group.name} muted: no sounds or notifications from it' : '${group.name} unmuted',
                );
              }
            case 'settings':
              openServerSettings(context);
            case 'dashboard':
              openServerDashboard(context);
            case 'levels':
              await showLeaderboard(context, state, group);
            case 'onboarding':
              await showOnboarding(context, state, group);
            case final String updates when updates.startsWith('updates:'):
              final channel = group.channels.firstWhere((c) => c.id == updates.substring(8));
              final follow = channel.follow != true;
              await state.api.followUpdates(channel.id, follow);
              await state.reloadGroup(quiet: true);
              if (context.mounted) {
                showMessage(
                  context,
                  follow ? 'You\'ll get a notification for each new update' : 'Update notifications off',
                );
              }
            case 'nickname':
              final me = state.user;
              if (me != null) await changeNickname(context, state, group, me);
            case 'channel':
              await addChannel(context, state, group);
            case 'room':
              await addRoom(context, state, group);
            case 'category':
              await addCategory(context, state, group);
            case 'rename':
              final name = await askText(
                context,
                title: 'Rename server',
                label: 'Server name',
                initial: group.name,
                action: 'Save',
              );
              if (name != null) {
                await state.api.renameGroup(group.id, name);
                await state.refreshGroups();
                await state.reloadGroup();
              }
            case 'leave':
              final sure = await confirm(
                context,
                title: group.isOwner ? 'Delete ${group.name}?' : 'Leave ${group.name}?',
                message: group.isOwner
                    ? 'The server, its channels and its rooms are deleted for everyone.'
                    : 'You can come back with an invite code.',
                action: group.isOwner ? 'Delete' : 'Leave',
              );
              if (sure) await state.leaveOrDeleteGroup(group);
          }
        } catch (e) {
          if (context.mounted) showError(context, e);
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'invite',
          child: ListTile(leading: Icon(Icons.person_add_alt), title: Text('Invite people')),
        ),
        PopupMenuItem(
          value: 'mute',
          child: state.alerts.isMuted(group.id)
              ? const ListTile(leading: Icon(Icons.notifications_active_outlined), title: Text('Unmute server'))
              : const ListTile(leading: Icon(Icons.notifications_off_outlined), title: Text('Mute server')),
        ),
        if (group.hasOnboarding)
          PopupMenuItem(
            value: 'onboarding',
            child: ListTile(
              leading: const Icon(Icons.how_to_reg_outlined),
              title: Text(group.onboardingPending ? 'Finish joining' : 'Onboarding'),
              subtitle: group.onboardingPending ? null : const Text('See the rules, change your answers'),
            ),
          ),
        if (group.levels)
          const PopupMenuItem(
            value: 'levels',
            child: ListTile(leading: Icon(Icons.military_tech_outlined), title: Text('Leaderboard')),
          ),
        for (final c in group.channels.where((c) => c.kind == 'updates'))
          PopupMenuItem(
            value: 'updates:${c.id}',
            child: ListTile(
              leading: Icon(c.follow == true ? Icons.notifications_off_outlined : Icons.new_releases_outlined),
              title: Text(c.follow == true ? 'Stop update notifications' : 'Notify me about updates'),
              subtitle: group.channels.where((c) => c.kind == 'updates').length > 1 ? Text('#${c.name}') : null,
            ),
          ),
        // The name you go by in this server only.
        const PopupMenuItem(
          value: 'nickname',
          child: ListTile(leading: Icon(Icons.badge_outlined), title: Text('Change nickname')),
        ),
        if (canSeeDashboard(group))
          const PopupMenuItem(
            value: 'dashboard',
            child: ListTile(leading: Icon(Icons.insights_outlined), title: Text('Server dashboard')),
          ),
        if (group.canManage)
          const PopupMenuItem(
            value: 'settings',
            child: ListTile(leading: Icon(Icons.settings_outlined), title: Text('Server settings')),
          ),
        if (group.can(ServerPermission.manageChannels))
          const PopupMenuItem(
            value: 'channel',
            child: ListTile(leading: Icon(Icons.tag), title: Text('Add a channel')),
          ),
        if (group.can(ServerPermission.manageChannels))
          const PopupMenuItem(
            value: 'room',
            child: ListTile(leading: Icon(Icons.add), title: Text('Add a voice room')),
          ),
        if (group.can(ServerPermission.manageChannels))
          const PopupMenuItem(
            value: 'category',
            child: ListTile(leading: Icon(Icons.create_new_folder_outlined), title: Text('Add a category')),
          ),
        if (group.can(ServerPermission.manageServer))
          const PopupMenuItem(
            value: 'rename',
            child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Rename server')),
          ),
        PopupMenuItem(
          value: 'leave',
          child: ListTile(
            leading: Icon(group.isOwner ? Icons.delete_outline : Icons.logout, color: danger),
            title: Text(group.isOwner ? 'Delete server' : 'Leave server', style: const TextStyle(color: danger)),
          ),
        ),
      ],
    );
  }
}

Future<void> addRoom(BuildContext context, AppState state, Group group, {String? categoryId}) async {
  final name = await askText(context, title: 'New voice room', label: 'Room name', action: 'Create');
  if (name == null) return;
  try {
    await state.api.addRoom(group.id, name, categoryId: categoryId);
    await state.reloadGroup();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> roomMenu(BuildContext context, AppState state, Group group, VoiceRoom room) async {
  final choice = await showModalBottomSheet<String>(
    sheetAnimationStyle: sheetMotion(context),
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Rename room'),
            onTap: () => Navigator.pop(context, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Who can see and join'),
            subtitle: Text(
              [
                room.viewRoles == null ? 'Everyone sees it' : 'Private',
                if (room.joinRoles != null) 'only some roles join',
              ].join(', '),
              style: const TextStyle(color: mutedText),
            ),
            onTap: () => Navigator.pop(context, 'private'),
          ),
          ListTile(
            leading: const Icon(Icons.group_outlined),
            title: const Text('People limit'),
            subtitle: Text(room.userLimit > 0 ? 'At most ${room.userLimit} at once' : 'No limit'),
            onTap: () => Navigator.pop(context, 'limit'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: danger),
            title: const Text('Delete room', style: TextStyle(color: danger)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    if (choice == 'rename') {
      final name = await askText(context, title: 'Rename room', label: 'Room name', initial: room.name, action: 'Save');
      if (name != null) await state.api.renameRoom(room.id, name);
    } else if (choice == 'private') {
      final chosen = await showAppDialog<({List<String>? roles, List<String>? join})>(
        context: context,
        builder: (_) => PrivacyDialog(
          group: group,
          title: room.name,
          category: false,
          roles: room.viewRoles,
          join: room.joinRoles,
          inside: categoryIn(group, room.categoryId),
        ),
      );
      if (chosen == null) return;
      await state.api.setRoomAccess(room.id, chosen.roles, chosen.join);
    } else if (choice == 'limit') {
      final value = await askText(
        context,
        title: 'People limit for ${room.name}',
        label: 'Most people at once (1 to 99, empty for no limit)',
        initial: room.userLimit > 0 ? '${room.userLimit}' : '',
        action: 'Save',
        allowEmpty: true,
      );
      if (value == null) return;
      final limit = value.isEmpty ? 0 : int.tryParse(value);
      if (limit == null || limit < 0 || limit > 99) {
        if (context.mounted) showError(context, 'Enter a number from 1 to 99, or leave it empty for no limit.');
        return;
      }
      await state.api.setRoomLimit(room.id, limit);
    } else if (await confirm(
      context,
      title: 'Delete ${room.name}?',
      message: 'Anyone in it is disconnected.',
      action: 'Delete',
    )) {
      await state.api.deleteRoom(room.id);
    }
    await state.reloadGroup();
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> showInvite(BuildContext context, AppState state, Group group) async {
  var code = group.inviteCode;
  var pending = group.pendingInvite;
  final canManage = group.can(ServerPermission.manageServer);
  final canRequestLink = group.members.length >= 100 || state.hasSupporter;
  final me = state.user?.id ?? '';
  final inServer = {for (final m in group.members) m.id};
  // Your recent DMs and group chats (newest first), less 1:1 DMs with someone already in the server.
  final recent = [
    for (final dm in state.dms)
      if (dm.isGroup || !inServer.contains(dm.other(me)?.id)) dm,
  ].take(20).toList();
  final sent = <String>{};
  final sending = <String>{};
  // Where people joining with the link land: a channel everyone sees (not private, not in a private category, not
  // the audit log), picked by those who manage the server.
  var landing = group.settings?.inviteChannelId;
  final public = [
    for (final c in group.channels)
      if (c.viewRoles == null && c.kind != 'audit' && categoryIn(group, c.categoryId)?.viewRoles == null) c,
  ];
  final picksLanding = group.can(ServerPermission.manageServer) && group.settings != null && public.isNotEmpty;
  await showAppDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) => AlertDialog(
        title: Text('Invite people to ${group.name}'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Send friends this link. Opening it asks them to join (they sign up first if they’re new).',
                style: TextStyle(color: mutedText),
              ),
              const SizedBox(height: 16),
              CopyLinkBox(link: inviteLinkOf(state.api, code)),
              if (picksLanding) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  key: ValueKey(landing), // shows the saved one again if saving fails
                  initialValue: public.any((c) => c.id == landing) ? landing : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Opens in',
                    helperText: 'The channel people see first after joining. Only channels everyone can see.',
                    helperMaxLines: 2,
                  ),
                  items: [
                    const DropdownMenuItem<String?>(child: Text('The first channel')),
                    for (final c in public)
                      DropdownMenuItem<String?>(value: c.id, child: Text('# ${c.name}', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (id) async {
                    final before = landing;
                    setLocal(() => landing = id);
                    try {
                      state.setGroup(await state.api.saveServerSettings(group.id, {'inviteChannelId': id}));
                    } catch (e) {
                      if (context.mounted) {
                        setLocal(() => landing = before);
                        showError(context, e);
                      }
                    }
                  },
                ),
              ],
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text(
                  'SEND IN A DM',
                  style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .5),
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final dm in recent)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: DmAvatar(dm, myId: me, size: 34),
                            title: Text(dm.title, overflow: TextOverflow.ellipsis),
                            trailing: sent.contains(dm.id)
                                ? const TextButton(onPressed: null, child: Text('Sent'))
                                : OutlinedButton(
                                    onPressed: sending.contains(dm.id)
                                        ? null
                                        : () async {
                                            setLocal(() => sending.add(dm.id));
                                            try {
                                              await state.api.sendMessage(dm.channelId, inviteLinkOf(state.api, code));
                                              if (context.mounted) setLocal(() => sent.add(dm.id));
                                            } catch (e) {
                                              if (context.mounted) showError(context, e);
                                            } finally {
                                              if (context.mounted) setLocal(() => sending.remove(dm.id));
                                            }
                                          },
                                    child: const Text('Send'),
                                  ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (group.can(ServerPermission.manageServer))
            TextButton(
              onPressed: () async {
                try {
                  final fresh = await state.api.newInviteCode(group.id);
                  if (context.mounted) {
                    setLocal(() {
                      code = fresh;
                      sent.clear();
                    });
                  }
                  await state.reloadGroup();
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: const Text('New link (old one stops working)'),
            ),
          if (canManage || state.admin)
            TextButton(
              onPressed: !state.admin && (!canRequestLink || pending != null) ? null : () async {
                final direct = state.admin;
                final typed = await askText(
                  context,
                  title: direct ? 'Custom invite link' : 'Request a custom link',
                  label: '${inviteLinkOf(state.api, '')}…',
                  action: direct ? 'Save' : 'Send for review',
                  initial: direct ? code : '',
                );
                if (typed == null || !context.mounted) return;
                try {
                  if (direct) {
                    final fresh = await state.api.customInviteCode(group.id, typed);
                    if (context.mounted) {
                      setLocal(() {
                        code = fresh;
                        pending = null;
                        sent.clear();
                      });
                    }
                  } else {
                    final requested = await state.api.requestInviteCode(group.id, typed);
                    if (context.mounted) setLocal(() => pending = requested);
                  }
                  await state.reloadGroup();
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: Text(
                state.admin ? 'Custom link'
                    : pending != null ? 'Custom link · $pending pending review'
                    : canRequestLink ? 'Request custom link'
                    : 'Custom link · ${group.members.length}/100 members${state.shop?.supporterPrice == null ? '' : ' or Supporter'}',
              ),
            ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ],
      ),
    ),
  );
}

Future<void> showAddGroup(BuildContext context, AppState state) async {
  final choice = await showAppDialog<String>(context: context, builder: (context) => const _AddServerDialog());
  if (!context.mounted || choice == null) return;
  try {
    if (choice == 'join') {
      final code = await askText(context, title: context.l10n.joinServer, label: context.l10n.inviteCode, action: context.l10n.join);
      if (code != null) {
        // A pasted link asks first ("Join …?"); a code on its own joins straight away.
        final link = appLinkOf(code, state.api);
        if (!context.mounted) return;
        if (link?.invite == true) {
          await openAppLink(context, state, link!);
        } else if (RegExp(r'^[A-Za-z0-9 -]+$').hasMatch(code)) {
          await joinFromInvite(context, state, code);
        } else {
          showError(context, 'Enter a server invite link or code.');
        }
      }
    } else if (choice == 'discord') {
      final link = await showAppDialog<String>(context: context, builder: (context) => const _DiscordImportDialog());
      if (link == null || !context.mounted) return;
      showMessage(context, 'Importing your Discord server…');
      final done = await state.importDiscordServer(link);
      if (context.mounted) showMessage(context, done);
    } else {
      final name = await askText(context, title: context.l10n.createServer, label: context.l10n.serverName, action: context.l10n.create);
      if (name != null) await state.createGroup(name);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Join a server with an invite, create one or import a template.
class _AddServerDialog extends StatelessWidget {
  const _AddServerDialog();

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(context.l10n.addServer, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                ),
                IconButton(
                  tooltip: context.l10n.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: mutedText),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, bottom: 20),
              child: Text(
                context.l10n.serverIntro,
                style: TextStyle(color: mutedText, height: 1.35),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                children: [
                  _AddServerChoice(
                    icon: Icons.add_rounded,
                    title: context.l10n.createOwn,
                    text: context.l10n.startServer,
                    onTap: () => Navigator.pop(context, 'create'),
                  ),
                  const SizedBox(height: 10),
                  _AddServerChoice(
                    icon: Icons.link_rounded,
                    title: context.l10n.joinServer,
                    text: context.l10n.useInvite,
                    onTap: () => Navigator.pop(context, 'join'),
                  ),
                  const SizedBox(height: 10),
                  _AddServerChoice(
                    icon: Icons.download_rounded,
                    title: context.l10n.importDiscord,
                    text: context.l10n.copyTemplate,
                    onTap: () => Navigator.pop(context, 'discord'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// "Import from Discord": how to get a server template link in Discord, and a box to paste it in. Gives the link.
class _DiscordImportDialog extends StatefulWidget {
  const _DiscordImportDialog();

  @override
  State<_DiscordImportDialog> createState() => _DiscordImportDialogState();
}

class _DiscordImportDialogState extends State<_DiscordImportDialog> {
  final link = TextEditingController();

  @override
  void dispose() {
    link.dispose();
    super.dispose();
  }

  void _done() {
    final value = link.text.trim();
    if (value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    Widget step(int n, String words) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: accent.withValues(alpha: .18),
            child: Text('$n', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(words, style: const TextStyle(height: 1.35))),
        ],
      ),
    );
    return AlertDialog(
      title: const Text('Import from Discord'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              step(1, 'In Discord, open the server\u2019s menu (its name at the top) \u2192 Server Settings \u2192 Server Template.'),
              step(2, 'Give the template a name and press Generate Template (you need Manage Server there).'),
              step(3, 'Press Copy, and paste the link below.'),
              const SizedBox(height: 6),
              TextField(
                controller: link,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Template link', hintText: 'https://discord.new/\u2026'),
                onSubmitted: (_) => _done(),
              ),
              const SizedBox(height: 12),
              const Text(
                'Your new server gets the Discord server\u2019s name, text channels (announcement and rules channels '
                'too), voice rooms and roles with their colours and permissions, and who can see each channel. '
                'Messages and members aren\u2019t in a template, so invite your friends once it\u2019s made.',
                style: TextStyle(fontSize: 12, color: mutedText, height: 1.4),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _done, child: const Text('Import')),
      ],
    );
  }
}

class _AddServerChoice extends StatelessWidget {
  const _AddServerChoice({required this.icon, required this.title, required this.text, required this.onTap});
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: railColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: lineColor),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      hoverColor: Colors.white.withValues(alpha: .04),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: accent.withValues(alpha: .14), shape: BoxShape.circle),
              child: Icon(icon, color: accent),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(text, style: const TextStyle(color: mutedText, fontSize: 13)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: mutedText),
          ],
        ),
      ),
    ),
  );
}

/// The group's members; tap someone to block, report or (for owners) remove them.
class MembersView extends StatefulWidget {
  const MembersView(this.state, this.group, {super.key, this.showHeader = true, this.compact = false});

  /// Fades everyone offline as a whole row, to compare with.
  @visibleForTesting
  static bool wholeRows = false;

  final AppState state;
  final Group group;
  final bool showHeader;

  /// The list beside the chat: smaller rows and pictures, no menu button (tap or right-click a member for it).
  final bool compact;

  @override
  State<MembersView> createState() => _MembersViewState();
}

class _MembersViewState extends State<MembersView> {
  AppState get state => widget.state;
  Group get group => widget.group;
  bool get showHeader => widget.showHeader;
  bool get compact => widget.compact;

  // The rows as last built, by member, with what they showed of what comes and goes: someone's status changing in a
  // big server builds their row again, not every row on screen. They start over when something in [_from] is another
  // one: everything else a row shows, but for what it listens to itself (its picture, the language, the colours, the
  // size). Something new a row reads has to be added there or in [_row].
  final _rows = <String, (String, Widget)>{};
  List<Object?> _from = const [];
  final _settled = GroupTurn();

  // Someone's own words can end at a time: the list is built again when the next ones do, so they go away by themselves.
  Timer? _ends;

  @override
  void dispose() {
    _ends?.cancel();
    super.dispose();
  }

  /// A member's custom status (yours as you just set it), if they have one now.
  CustomStatus? _customStatus(User m) {
    final custom = m.id == state.user?.id ? state.customStatusOf(m) : m.customStatus;
    return custom == null || custom.expired ? null : custom;
  }

  Widget _row(User m) {
    final custom = _customStatus(m);
    final shows = jsonEncode([
      m.status, custom, m.activity, m.streaming, m.live, m.listening, //
      if (_mayLack(m, custom)) state.rev,
    ]);
    final kept = _rows[m.id];
    if (kept != null && kept.$1 == shows) {
      Avatars.instance.of(m.username); // as building it does: asks whether they have another picture, now and then
      return kept.$2;
    }
    final away = m.status == 'offline', parts = away && _fadesInParts(m, custom);
    final tile = _MemberTile(this, m, faded: parts);
    final row = away && !parts ? Opacity(opacity: _awayStrength, child: tile) : tile;
    _rows[m.id] = (shows, row);
    return row;
  }

  /// Whether a picture in [m]'s row may still have to be fetched, besides their still profile picture: a program's icon,
  /// an emoji, a role's icon, a profile picture that always moves. One that couldn't be had is only asked for again when
  /// the row is built, so those rows are built whenever something changed in the app.
  bool _mayLack(User m, CustomStatus? custom) =>
      m.activity?.iconId != null ||
      (custom?.label.contains('<:') ?? false) ||
      group.iconRoleOf(m.id)?.iconPicture != null ||
      Appearance.picturesAlwaysMove.value && Avatars.instance.moves(m.username);

  /// Whether the parts of an offline person's row can each be see-through, instead of the row as a whole. A whole row is
  /// drawn on a surface of its own first, in every frame in which the list moves, and in a big server most rows are
  /// those. In parts only the picture is (its ring and dot lie over it), and it looks the same, but not everywhere:
  /// a name in two colours or with a picture beside it stays whole, and so do letters that touch, which would be
  /// darker there. Which ones do was measured in the app's own font, not bold and not small ([_sharp]).
  bool _fadesInParts(User m, CustomStatus? custom) {
    if (!_sharp || MembersView.wholeRows || nameFontOf(m.username) != null) return false;
    if (group.topRoleOf(m.id)?.color2 != null || group.iconRoleOf(m.id) != null) return false;
    if (ActivityLine.has(m.activity, m.streaming != null, m.live.firstOrNull, m.listening)) return false;
    final words = '${group.nameOf(m.username)}\n${custom?.label ?? ''}';
    return _apart.hasMatch(words) && !_touching.hasMatch(words) && !words.contains('<:');
  }

  // Letters of which only the pairs in [_touching] touch (not î or _, say, and none that aren't in the app's font).
  static final _apart = RegExp(r'^[\n -"$-[\]^`-~ÀÁÂÃÄÅÇÈÉÊËÑÒÓÔÕÖÙÚÛÜàáâãäåçèéêëñòóôõöùúûüğĞıİşŞ’…]*$');
  static final _touching = RegExp(r'[ft]{2}|T[t7]|’7');

  /// Whether it's the app's own font, not bold, with the smallest letters in a row (12) at least 24 pixels of the screen
  /// high, as on every phone.
  bool _sharp = false;

  @override
  Widget build(BuildContext context) {
    _sharp =
        (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) && // (there, [StillPanel] keeps the whole list)
        appFontFamily == 'Inter' &&
        !MediaQuery.boldTextOf(context) &&
        MediaQuery.textScalerOf(context).scale(12) * MediaQuery.devicePixelRatioOf(context) >= 24;
    final from = [state.user?.id, state.blocked, namesTurn, _settled.of(group), compact, _sharp, MembersView.wholeRows];
    if (!listEquals(from, _from)) {
      _from = from;
      _rows.clear();
    }
    // On Android the last members scroll clear of the navigation buttons or a tablet's taskbar (drawn over the app).
    final under = defaultTargetPlatform == TargetPlatform.android ? MediaQuery.paddingOf(context).bottom : 0.0;
    final header = <Widget>[
      if (showHeader) ...[
        Text(group.name, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text(
          'Pick a text channel to chat, or a voice room to join. Your game audio keeps playing.',
          style: TextStyle(color: mutedText),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => showInvite(context, state, group),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Invite people'),
            ),
            if (group.canManage)
              FilledButton.tonalIcon(
                onPressed: () => openServerSettings(context),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Server settings'),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
      Text(
        memberCount(group),
        style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600, fontSize: 13),
      ),
    ];
    _endWords();
    // The ordering belongs to this server snapshot. Keep only the data so
    // theme, status expiry and menu actions still reflect the current view.
    final rows = _ordered[group] ??= [
      for (final (title, color, people, role) in _sections())
        if (people.isNotEmpty) ...[(title, color, people.length, role), ...people],
    ];
    return RowsAhead(
      builder: (_, ahead) => ListView.builder(
        padding: EdgeInsets.all(compact ? 10 : 16).add(EdgeInsets.only(bottom: under)),
        scrollCacheExtent: ahead,
        itemCount: header.length + rows.length,
        itemBuilder: (_, index) {
          if (index < header.length) return header[index];
          final row = rows[index - header.length];
          if (row is (String, Color?, int, Role?)) return _heading(row);
          return _row(row as User);
        },
      ),
    );
  }

  static final _ordered = Expando<List<Object>>();
  static final _ending = Expando<List<User>>(); // (who has a custom status with an end)

  /// Sets [_ends] for the next custom status that ends, if any does.
  void _endWords() {
    _ends?.cancel();
    final ending = _ending[group] ??= [for (final m in group.members) if (m.customStatus?.until != null) m];
    final ends = [for (final m in [?group.memberById(state.user?.id ?? ''), ...ending]) ?_customStatus(m)?.until]..sort();
    final left = ends.firstOrNull?.difference(DateTime.now());
    // (Looked at again after a day: a browser can't wait for more than 24 of them, its timer would go off at once.)
    const day = Duration(days: 1);
    _ends = left == null ? null : Timer(left > day ? day : left, () => setState(() {}));
  }

  Widget _heading((String, Color?, int, Role?) section) {
    final (title, color, count, role) = section;
    final owner = title == 'Owner' && role == null;
    return Padding(
      padding: EdgeInsets.fromLTRB(4, compact ? 12 : 16, 0, 4),
      child: Row(
        children: [
          if (role != null && role.hasIcon)
            RoleIcon(role, size: 14)
          else if (owner)
            Icon(Icons.workspace_premium_rounded, size: 15, color: accent)
          else if (color != null)
            Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          if (role?.hasIcon == true || color != null || owner) const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$title — $count',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// The member list's parts: (title, its colour, who is in it, the role it's for).
  ///
  /// The owner is above every role, so they come first: under their highest role when that's the server's highest
  /// role anyway, else under "Owner".
  List<(String, Color?, List<User>, Role?)> _sections() {
    // Platform roles (Windows, Android, iPhone, browser) say which app someone uses, not who they are: not a section. Nor are
    // roles kept off profiles (hidden).
    final roles = group.roles.where((r) => r.platform == null && !r.hidden).toList();
    Color? colorOf(Role role) => role.plain || role.color == 0 ? null : Color(0xFF000000 | role.color);
    final ranks = {for (final (i, role) in roles.indexed) role.id: i};
    final buckets = [for (final _ in roles) <User>[]];
    final online = <User>[], offline = <User>[];
    User? owner;
    for (final member in group.members) {
      if (member.status == 'offline') {
        offline.add(member);
      } else if (member.id == group.ownerId) {
        owner = member;
      } else {
        var best = roles.length;
        for (final id in member.roleIds) {
          final rank = ranks[id];
          if (rank != null && rank < best) best = rank;
        }
        (best == roles.length ? online : buckets[best]).add(member);
      }
    }
    if (owner != null && roles.isNotEmpty && owner.roleIds.contains(roles.first.id)) {
      buckets.first.insert(0, owner);
      owner = null;
    }
    return [
      if (owner != null) ('Owner', null, [owner], null),
      for (final (i, role) in roles.indexed)
        if (buckets[i].isNotEmpty) (role.name, colorOf(role), buckets[i], role),
      ('Online', null, online, null),
      ('Offline', null, offline, null),
    ];
  }
}

/// How strongly someone offline shows in the member list.
const _awayStrength = .45;

/// One person in the member list, kept while nothing it shows has changed (see [_MembersViewState._row]).
class _MemberTile extends StatelessWidget {
  const _MemberTile(this.list, this.m, {this.faded = false});
  final _MembersViewState list;
  final User m;

  /// Each part of it see-through by itself, for someone offline ([_MembersViewState._fadesInParts]).
  final bool faded;

  // The server and the member as they are when the row is pressed: it may have been built a while ago.
  User get _now => list.group.memberById(m.id) ?? m;
  void _open() => personMenu(list.context, list.state, _now, server: list.group);

  @override
  Widget build(BuildContext context) {
    final state = list.state;
    final group = list.group;
    final compact = list.compact;
    final custom = list._customStatus(m);
    Color seen(Color color) => faded ? color.withValues(alpha: _awayStrength) : color;
    final picture = Avatar(m.username, size: compact ? 30 : 36, status: m.status, statusRing: surfaceColor);
    return GestureDetector(
            onSecondaryTapDown: (d) => showMemberMenu(list.context, state, list.group, _now, d.globalPosition),
            child: PlayGifsOnHover(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                dense: compact,
                visualDensity: compact ? const VisualDensity(vertical: -4) : null,
                minLeadingWidth: compact ? 0 : null,
                horizontalTitleGap: compact ? 10 : null,
                leading: SnowLedge(
                  radius: compact ? 15 : 18,
                  inset: compact ? 3.75 : 4.5,
                  child: faded ? Opacity(opacity: _awayStrength, child: picture) : picture,
                ),
                title: Row(
                  children: [
                    Flexible(
                      // In their highest role's colours.
                      child: MemberName(
                        m.username,
                        suffix: m.id == state.user?.id ? ' (you)' : '',
                        group: group,
                        userId: m.id,
                        overflow: TextOverflow.ellipsis,
                        strength: faded ? _awayStrength : 1,
                      ),
                    ),
                    if (m.id == group.ownerId)
                      Padding(
                        padding: EdgeInsets.only(left: 6),
                        child: Tooltip(
                          message: 'Server owner',
                          child: Icon(Icons.star_rounded, color: seen(accent), size: 18),
                        ),
                      ),
                  ],
                ),
                // Their roles show on their profile card (tap them), not here. What they're doing now does (streaming,
                // a game, an app they added), as under their name in a DM; else their custom status.
                subtitle: state.isBlocked(m.id)
                    ? Text('Blocked', style: TextStyle(color: seen(danger)))
                    : ActivityLine.has(m.activity, m.streaming != null, m.live.firstOrNull, m.listening)
                    ? ActivityLine(
                        activity: m.activity,
                        streaming: m.streaming != null,
                        live: m.live.firstOrNull,
                        listening: m.listening,
                        userId: m.id,
                        api: state.api,
                      )
                    : custom == null
                    ? null
                    : CustomStatusLine(
                        custom,
                        style: faded ? TextStyle(color: seen(mutedText), fontSize: 12, height: 1.2) : null,
                      ),
                trailing: m.id == state.user?.id || compact ? null : Icon(Icons.more_vert, color: seen(mutedText)),
                onTap: _open,
                onLongPress: _open,
              ),
            ),
          );
  }
}

/// "12 members · 5 online".
String memberCount(Group group) {
  final n = group.members.length;
  final online = group.onlineCount;
  return '$n member${n == 1 ? '' : 's'} · $online online';
}

class NoGroupView extends StatelessWidget {
  const NoGroupView({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final hasServers = state.groups.isNotEmpty;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 390),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_2_outlined, size: 64, color: mutedText),
            const SizedBox(height: 16),
            Text(
              state.reconnecting ? context.l10n.waiting : hasServers ? context.l10n.chooseServer : context.l10n.noServers,
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              state.reconnecting
                  ? context.l10n.onlineAgain
                  : hasServers
                  ? context.l10n.pickServer
                  : context.l10n.createHint,
              textAlign: TextAlign.center,
              style: const TextStyle(color: mutedText, height: 1.4),
            ),
            const SizedBox(height: 20),
            if (!state.reconnecting)
              FilledButton.icon(
                onPressed: () => showAddGroup(context, state),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.all(12)),
                icon: const Icon(Icons.add),
                label: Text(context.l10n.createJoinServer, textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Your picture in [UserBar] (Windows app): the green ring while you talk. It listens to who's talking and redraws
/// only when you start or stop.
class _MyPicture extends StatefulWidget {
  const _MyPicture(this.voice, {required this.name, required this.status});
  final VoiceController voice;
  final String name;
  final String status;

  @override
  State<_MyPicture> createState() => _MyPictureState();
}

class _MyPictureState extends State<_MyPicture> {
  late bool _speaking = widget.voice.youSpeaking;

  @override
  void initState() {
    super.initState();
    widget.voice.speakers.addListener(_check);
  }

  @override
  void didUpdateWidget(_MyPicture old) {
    super.didUpdateWidget(old);
    if (old.voice != widget.voice) {
      old.voice.speakers.removeListener(_check);
      widget.voice.speakers.addListener(_check);
    }
    _speaking = widget.voice.youSpeaking;
  }

  @override
  void dispose() {
    widget.voice.speakers.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final speaking = widget.voice.youSpeaking;
    if (speaking != _speaking) setState(() => _speaking = speaking);
  }

  @override
  Widget build(BuildContext context) =>
      Avatar(widget.name, size: 44, status: widget.status, statusRing: railColor, speaking: _speaking);
}

/// You, at the bottom: mute, deafen, settings.
class UserBar extends StatelessWidget {
  const UserBar(this.state, {super.key});
  final AppState state;

  /// Where the bar is on the screen, for your profile card to open up out of it.
  static Rect? _barBox(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final voice = state.voice;
    final name = state.user?.username ?? '';
    // Idle while you're away (with online chosen), else the status you chose.
    final status = state.myStatus;
    final custom = state.user == null ? null : state.customStatusOf(state.user!);
    // Your own moving picture plays while the mouse is over this bar.
    // On a phone the bar runs down to the bottom edge, its buttons low, just clear of the home indicator (the whole
    // safe-area gap under them would leave an empty band); on Android, above the navigation buttons or the taskbar.
    final inset = MediaQuery.paddingOf(context);
    final below = bottomBarInset(context);
    return PlayGifsOnHover(
      child: SnowLedge(
        child: Container(
          height: 60 + below,
          padding: EdgeInsets.fromLTRB(8 + inset.left, 0, 8 + inset.right, below),
          color: railColor,
          child: Row(
            children: [
              // Press your picture or name for your profile card, where you choose your status.
              Expanded(
                child: Tooltip(
                  message: context.l10n.yourProfile,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTapDown: state.user == null
                        ? null
                        : (_) {
                            final id = state.user?.id;
                            if (id != null) state.profileCards.prepare(id, state.showFriends ? null : state.group?.id);
                          },
                    // Your roles only while you're in a server (Home keeps the last server open behind it).
                    onTap: state.user == null
                        ? null
                        : () => personMenu(
                            context,
                            state,
                            state.user!,
                            server: state.showFriends ? null : state.group,
                            above: _barBox(context),
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          // On Windows, the green ring while you talk in voice.
                          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
                            _MyPicture(voice, name: name, status: status)
                          else
                            Avatar(name, size: 44, status: status, statusRing: railColor),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // In the font you picked for your name, as everyone sees it.
                                Text(
                                  shownName(name),
                                  overflow: TextOverflow.ellipsis,
                                  style: nameStyleOf(name, const TextStyle(fontWeight: FontWeight.w700)),
                                ),
                                if (!voice.connected && custom != null && !custom.expired)
                                  CustomStatusLine(custom, style: const TextStyle(fontSize: 11, color: mutedText))
                                else
                                  Text(
                                    voice.connected
                                        ? context.l10n.inVoice
                                        : isPhone && state.gameAudio
                                        ? context.l10n.inGame
                                        : statusLook(status).$2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: mutedText),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Holding mute (or right-clicking it) chooses the microphone; deafen, the speakers or headphones.
              DeviceMenu(
                input: true,
                builder: (context, toggle) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onSecondaryTap: toggle,
                      child: IconButton(
                        tooltip: voice.serverMuted
                            ? context.l10n.modMute
                            : voice.micLive
                            ? context.l10n.mute
                            : context.l10n.unmute,
                        onPressed: voice.toggleMic,
                        onLongPress: toggle,
                        icon: MotionIcon(voice.micLive ? Icons.mic : Icons.mic_off, color: voice.micLive ? null : danger),
                      ),
                    ),
                    // Phones choose their microphone and speaker in a sheet, by holding the button.
                    if (!onPhone) DeviceMenu.arrow(context, input: true, toggle: toggle),
                  ],
                ),
              ),
              DeviceMenu(
                input: false,
                builder: (context, toggle) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onSecondaryTap: toggle,
                      child: IconButton(
                        tooltip: voice.deafened ? context.l10n.undeafen : context.l10n.deafen,
                        onPressed: voice.toggleDeafen,
                        onLongPress: toggle,
                        icon: MotionIcon(
                          voice.deafened ? Icons.headset_off : Icons.headset,
                          color: voice.deafened ? danger : null,
                        ),
                      ),
                    ),
                    if (!onPhone) DeviceMenu.arrow(context, input: false, toggle: toggle),
                  ],
                ),
              ),
              IconButton(
                tooltip: context.l10n.settings,
                onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                icon: const Icon(Icons.settings),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The red count on a server's picture: messages there that @mention you or reply to you.
/// A picture in the left bar with its red number in the bottom-right corner, like the servers have. Kept low so it
/// stays inside the bar and isn't cut off at the top (the unread DMs grow in, which cuts off what sticks out above).
class _WithCount extends StatelessWidget {
  const _WithCount(this.count, {required this.child});
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (count > 0) Positioned(right: -4, bottom: -4, child: _MentionCount(count)),
    ],
  );
}

class _MentionCount extends StatelessWidget {
  const _MentionCount(this.count);
  final int count;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 20),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: danger,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: railColor, width: 3),
    ),
    child: Text(
      count > 99 ? '99+' : '$count',
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
    ),
  );
}
