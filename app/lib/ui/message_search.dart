// The search, like Spotlight: Ctrl+F (Settings → Shortcuts), two thumbs dragged down on both sides of the screen (Android and iPhone) or the magnifier in a chat's header opens a bar near the
// top in the middle. What's typed is looked up at once among your people, chats, the server's channels, your servers
// and Settings, with the best match ("Top hit") filled in grey after the words (Tab takes it) and picked by Enter;
// the arrow keys move through the rest. With a chat open, messages are searched too as you type: by words, in this
// channel or the whole server, from someone, and since or before a day; picking one opens its channel and scrolls
// to it. A sign in front looks among one kind only: "@" people (picking one opens your DM with them), "#" the
// server's channels, "*" your servers.
// End-to-end encrypted DMs and group chats: the server can't read those messages, so it can't search them. They're
// searched here instead, among the ones this chat has loaded (and so opened) on this device, with a note saying so.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox, ClipRRectLayer, BoxHitTestResult, LayerHandle;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../chat.dart';
import '../e2ee.dart';
import '../graphics_cache.dart' show LargeBlur;
import '../message_matches.dart';
import '../state.dart';
import '../voice.dart' show ToggleKey;
import 'chat_view.dart' show ChatScreen, showNotReached;
import 'custom_emoji.dart' show ServerAvatar;
import 'dms_view.dart' show DmAvatar;
import 'notification_settings.dart' show NotificationSettings;
import 'settings_screen.dart'
    show SettingsScreen, AccountSettings, VoiceSettings, ShortcutSettings, SafetySettings, AppearanceSettings;
import '../desktop.dart';
import 'recorder_stub.dart' if (dart.library.io) 'recorder_screen.dart';
import 'theme.dart';
import 'swipe_back.dart';

/// Opens the search, for [chat] if one is open (then its messages are searched too; in a server, the whole server's
/// as well). A bar like Spotlight's, near the top in the middle; on a phone, on top of the keyboard.
///
/// With [from] (the search bar in Home's header, in global coordinates), it opens where that bar is instead: the
/// panel grows out of the bar, down and to the right, and stays at the top left.
Future<void> showMessageSearch(BuildContext context, AppState state, ChannelChat? chat, {Rect? from}) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close search',
      barrierColor: MediaQuery.sizeOf(context).width < 820 ? Colors.black45 : Colors.black12,
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: from == null ? 220 : 260),
      pageBuilder: (_, _, _) => _Search(state: state, chat: chat, outer: context, from: from),
      // It glides down from just above where it sits while fading in and growing a little, like Spotlight. Only
      // transforms and opacity, so it stays smooth; the keyboard waits for it on phones (see [_SearchState]).
      // From the bar: the panel's own growth is in [_Grow]; here it only fades in, quickly, and out as it shrinks back.
      transitionBuilder: (context, animation, _, child) {
        if (from == null) return surfaceMotion(animation, child, rise: -12, alignment: Alignment.topCenter);
        return EasedMotion(
          animation: animation,
          curve: const Interval(0, .5, curve: Curves.easeOut),
          reverseCurve: Curves.easeInQuad,
          builder: (context, eased, child) => FadeTransition(opacity: eased, child: child),
          child: child,
        );
      },
    );

/// The search panel growing out of the bar it was opened from: the panel is laid out at its full size (so nothing in
/// it moves or wraps while it grows) and shown clipped, from the bar's size at [t] 0 to its own at 1, from the top
/// left.
class _Grow extends SingleChildRenderObjectWidget {
  const _Grow({required this.t, required this.from, required this.radius, super.child});
  final double t;
  final Size from;
  final double radius;

  @override
  _RenderGrow createRenderObject(BuildContext context) => _RenderGrow(t, from, radius);

  @override
  void updateRenderObject(BuildContext context, _RenderGrow render) => render
    ..t = t
    ..from = from
    ..radius = radius;
}

class _RenderGrow extends RenderProxyBox {
  _RenderGrow(this._t, this._from, this._radius);
  double _t;
  Size _from;
  double _radius;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsLayout();
  }

  set from(Size v) {
    if (v == _from) return;
    _from = v;
    markNeedsLayout();
  }

  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  @override
  void performLayout() {
    final child = this.child!;
    child.layout(constraints.loosen(), parentUsesSize: true);
    final full = child.size;
    size = constraints.constrain(
      Size(lerpDouble(math.min(_from.width, full.width), full.width, _t)!, lerpDouble(math.min(_from.height, full.height), full.height, _t)!),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      (Offset.zero & size).contains(position) && super.hitTestChildren(result, position: position);

  final _clip = LayerHandle<ClipRRectLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_t >= 1) {
      _clip.layer = null;
      return super.paint(context, offset);
    }
    _clip.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(_radius)),
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}

/// How many results the search shows on a phone under All (Settings → Appearance → Search): 3, 4 or 5.
class SearchResults {
  static const choices = [3, 4, 5];
  static final count = ValueNotifier<int>(5);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final saved = (await SharedPreferences.getInstance()).getInt('searchPhoneResults');
      if (saved != null && choices.contains(saved)) count.value = saved;
    } catch (e) {
      debugPrint('Search results: $e');
    }
  }

  static Future<void> set(int to) async {
    count.value = to;
    try {
      await (await SharedPreferences.getInstance()).setInt('searchPhoneResults', to);
    } catch (e) {
      debugPrint('Saving the search results: $e');
    }
  }
}

/// The search's shortcut (Settings → Shortcuts): Ctrl+F unless changed, none once removed. It works while the app
/// is in front (Flutter's key id, with Ctrl 1, Shift 2, Alt 4 held); on a Mac, Cmd counts as Ctrl.
class SearchShortcut {
  static final standard = ToggleKey(LogicalKeyboardKey.keyF.keyId, ToggleKey.ctrl, 'F');
  static final key = ValueNotifier<ToggleKey?>(standard);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getInt('searchKey');
      if (code == null) return; // never changed: Ctrl+F
      key.value = code == 0
          ? null
          : ToggleKey(code, prefs.getInt('searchKeyMods') ?? 0, prefs.getString('searchKeyName') ?? 'Key $code');
    } catch (e) {
      debugPrint('Search shortcut: $e');
    }
  }

  /// Sets it ([to] null: no shortcut).
  static Future<void> set(ToggleKey? to) async {
    key.value = to;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('searchKey', to?.code ?? 0);
      await prefs.setInt('searchKeyMods', to?.mods ?? 0);
      await prefs.setString('searchKeyName', to?.name ?? '');
    } catch (e) {
      debugPrint('Saving the search shortcut: $e');
    }
  }
}

/// Double-clicking (PC) or double-tapping (phone) a message replies to it (Settings → Shortcuts): on unless turned
/// off there. Off, a double click on a message does nothing.
class DoubleTapReply {
  DoubleTapReply._();
  static const _key = 'doubleTapReply';
  static SharedPreferences? _prefs;
  static final on = ValueNotifier(true);

  /// Reads the saved choice; once, at start.
  static void init(SharedPreferences prefs) {
    _prefs = prefs;
    on.value = prefs.getBool(_key) ?? true;
  }

  static void set(bool value) {
    on.value = value;
    unawaited(_prefs?.setBool(_key, value));
  }
}

/// The search's shortcut ([SearchShortcut], Ctrl+F unless changed) was pressed.
bool isFindKey(KeyEvent event) {
  final key = SearchShortcut.key.value;
  if (key == null || event is! KeyDownEvent || event.logicalKey.keyId != key.code) return false;
  final keys = HardwareKeyboard.instance;
  final mods =
      (keys.isControlPressed || keys.isMetaPressed ? ToggleKey.ctrl : 0) |
      (keys.isShiftPressed ? ToggleKey.shift : 0) |
      (keys.isAltPressed ? ToggleKey.alt : 0);
  return mods == key.mods;
}

/// Two thumbs, one on each side of the screen, dragged down together on Android or an iPhone/iPad: the search, as
/// Ctrl+F does with a keyboard. It watches every touch in the app (so it works over chats, lists and pages alike)
/// without taking any of them, so scrolling and tapping go on as before. [onSwipe] is called once per swipe.
class TwoThumbSwipeDown {
  TwoThumbSwipeDown(this.onSwipe);
  final VoidCallback onSwipe;

  static const _distance = 60.0; // logical pixels down, on average across the two thumbs

  final _start = <int, Offset>{};
  final _now = <int, Offset>{};
  bool _fired = false;

  /// A third finger came down: nothing counts until all are lifted (so pinches and the like don't open it).
  bool _spoilt = false;

  /// Only on Android and iPhone (the apps and the website there): Windows and computers have Ctrl+F.
  static bool get _phone =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  void start() {
    if (_phone) GestureBinding.instance.pointerRouter.addGlobalRoute(_route);
  }

  void stop() {
    if (_phone) GestureBinding.instance.pointerRouter.removeGlobalRoute(_route);
  }

  /// The screen's width in logical pixels, to tell the left side from the right.
  static double _width(PointerEvent event) {
    final view = WidgetsBinding.instance.platformDispatcher.view(id: event.viewId) ??
        WidgetsBinding.instance.platformDispatcher.implicitView;
    return view == null ? 0 : view.physicalSize.width / view.devicePixelRatio;
  }

  /// One thumb on each side: one in the left part of the screen, the other in the right part.
  bool _bothSides(double width) {
    if (_start.length != 2 || width <= 0) return false;
    final xs = _start.values.map((o) => o.dx).toList()..sort();
    return xs.first < width * .45 && xs.last > width * .55 && xs.last - xs.first > width * .3;
  }

  void _route(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    if (event is PointerDownEvent) {
      _start[event.pointer] = event.position;
      _now[event.pointer] = event.position;
      if (_start.length > 2) _spoilt = true;
      // The second thumb restarts the count from where both are now.
      if (_start.length == 2) _start.addAll(_now);
    } else if (event is PointerMoveEvent) {
      if (!_now.containsKey(event.pointer)) return;
      _now[event.pointer] = event.position;
      if (_fired || _spoilt || !_bothSides(_width(event))) return;
      var dx = 0.0, dy = 0.0;
      for (final id in _start.keys) {
        final d = _now[id]! - _start[id]!;
        if (d.dy < _distance * .5) return; // both thumbs go down, not just one
        dx += d.dx;
        dy += d.dy;
      }
      dx /= 2;
      dy /= 2;
      if (dy >= _distance && dy > dx.abs() * 1.5) {
        _fired = true;
        unawaited(HapticFeedback.lightImpact());
        onSwipe();
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _start.remove(event.pointer);
      _now.remove(event.pointer);
      if (_start.isEmpty) {
        _fired = false;
        _spoilt = false;
      }
    }
  }
}

/// What the search can look among: everything, or one kind (the chips under the bar).
enum _Scope {
  all('All'),
  people('People'),
  chats('Group chats'),
  channels('Channels'),
  servers('Servers'),
  messages('Messages'),
  settings('Settings');

  const _Scope(this.label);
  final String label;
}

/// One thing the search found: what it shows, the words the grey fill-in completes to, and what picking it does.
class _Item {
  _Item({
    required this.scope,
    required this.title,
    required this.leading,
    required this.open,
    this.subtitle,
    this.action = '',
    this.score = 0,
    this.lit = const [],
  });
  final _Scope scope;
  final String title;
  final String? subtitle;
  final Widget leading;

  /// Said after the grey fill-in, like Spotlight's "– Send Message": what Enter does with it.
  final String action;
  final Future<void> Function() open;

  /// How well it matches: 3 the name starts with the words, 2 a word in it does, 1 it has them somewhere.
  final int score;

  /// Words lit up in the title (a message's).
  final List<String> lit;
}

/// A Settings page the search can open, with the words that find it besides its name.
class _Page {
  const _Page(this.title, this.icon, this.words, this.page);
  final String title;
  final IconData icon;
  final String words;
  final Widget Function() page;
}

final _pages = [
  if (Desktop.available)
    _Page('Screen recorder', Icons.videocam_outlined, 'capture gameplay record screen window mp4', () => const RecorderScreen()),
  _Page('Settings', Icons.settings_outlined, 'preferences options', () => const SettingsScreen()),
  _Page(
    'Your account',
    Icons.person_outline,
    'profile email password name picture sign out log out',
    () => const AccountSettings(),
  ),
  _Page(
    'Voice & audio',
    Icons.mic_none_outlined,
    'microphone mic speaker headphones sound volume noise echo push to talk input output',
    () => const VoiceSettings(),
  ),
  _Page(
    'Shortcuts',
    Icons.keyboard_outlined,
    'hotkeys keys keyboard keybinds mute deafen search double tap click reply',
    () => const ShortcutSettings(),
  ),
  _Page(
    'Appearance',
    Icons.palette_outlined,
    'theme colours colors glass blur see-through dark light background look',
    () => const AppearanceSettings(),
  ),
  _Page(
    'Notifications',
    Icons.notifications_outlined,
    'notify alerts sounds pings mentions',
    () => const NotificationSettings(),
  ),
  _Page(
    'Privacy & Security',
    Icons.shield_outlined,
    'block blocked privacy safety security dms friend requests 2fa two-factor authentication authenticator recovery codes',
    () => const SafetySettings(),
  ),
];

/// What the words in a name are apart by.
final _betweenWords = RegExp(r'[\s\-_#.&]');

/// How well [names] match [query] (all lower case): 3 one starts with it, 2 a word in one does, 1 one has it, 0 none.
@visibleForTesting
int nameScore(String query, Iterable<String> names) {
  var best = 0;
  for (final name in names) {
    var at = name.indexOf(query);
    if (at < 0) continue;
    if (at == 0) return 3;
    if (best == 2) continue;
    best = 1;
    if (query.contains(_betweenWords)) continue; // more than one word: no single one starts with it
    while (at > 0) {
      if (_betweenWords.matchAsPrefix(name, at - 1) != null) {
        best = 2;
        break;
      }
      at = name.indexOf(query, at + 1);
    }
  }
  return best;
}

/// The [limit] of [all] that match best, each with its [score] (3 to 1; 0 is left out). Equal ones stay in the order
/// they come in.
@visibleForTesting
List<(T, int)> bestMatches<T>(Iterable<T> all, int limit, int Function(T) score) {
  final found = [for (var i = 0; i < 3; i++) <(T, int)>[]];
  for (final one in all) {
    final s = score(one);
    if (s == 0) continue;
    final same = found[3 - s];
    if (same.length < limit) same.add((one, s));
    if (found.first.length == limit) break; // none can be better
  }
  return [for (final same in found) ...same].take(limit).toList();
}

/// What was found of each kind, with how well it matches.
typedef _Found = ({
  List<(User, int)> people,
  List<(DmChat, int)> chats,
  List<(TextChannel, int)> channels,
  List<(GroupSummary, int)> servers,
  List<(_Page, int)> pages,
});

enum _Content {
  image('Images'),
  link('Links'),
  video('Videos'),
  file('Files'),
  voice('Voice');

  const _Content(this.label);
  final String label;

  static final _link = RegExp(r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]', caseSensitive: false);

  bool matches(ChatMessage m) => switch (this) {
    image => [m, ...m.more].any((part) => part.hasPicture && !part.hasVideo),
    video => m.hasVideo || m.more.any((part) => part.hasVideo),
    link => _link.hasMatch(m.text),
    file => m.hasFile,
    voice => m.hasVoice,
  };
}

class _Search extends StatefulWidget {
  const _Search({required this.state, required this.chat, required this.outer, this.from});
  final AppState state;
  final ChannelChat? chat;

  /// The bar it was opened from, if any (see [showMessageSearch]): then it sits there, at the top left.
  final Rect? from;

  /// Where the search was opened from: its navigator opens what's picked.
  final BuildContext outer;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  final words = TextEditingController();
  final scroll = ScrollController();
  _Scope scope = _Scope.all;

  /// The row the arrow keys are on (Enter opens it).
  int selected = 0;

  // Message search.
  final _matches = MessageMatches();
  bool wholeServer = false;
  _Content? content;
  bool get _inDm => chat != null && !chat!.isServer;
  User? from;
  DateTime? since;
  DateTime? before;
  List<SearchHit>? hits;
  bool more = false;
  bool encrypted = false;
  bool loading = false;
  String? error;
  Timer? _typing;

  /// The words searched for last, to light up in the results.
  List<String> _searched = const [];

  /// Bumped by each new search, so a slow answer to an older one is dropped.
  int _ticket = 0;

  /// Set once something's picked and the search is closing, so a second Enter or click doesn't close what's under it.
  bool _closing = false;

  /// One key per row shown, so the arrow keys can scroll the row they land on into view.
  final _rowKeys = <GlobalKey>[];

  AppState get state => widget.state;
  ChannelChat? get chat => widget.chat;
  bool get _wide => MediaQuery.sizeOf(context).width >= 820;

  /// The signs that, typed in front, look among one kind only (and aren't searched for themselves).
  static const _signs = {'@': _Scope.people, '#': _Scope.channels, '*': _Scope.servers};

  /// The sign typed in front ("@", "#" or "*"), if any.
  String? get _sign {
    if (scope == _Scope.messages) return null;
    final text = words.text.trimLeft();
    return text.isNotEmpty && _signs.containsKey(text[0]) ? text[0] : null;
  }

  /// A sign in front: one kind only, without the sign.
  bool get _at => _sign != null;
  String get _query {
    final text = words.text.trim();
    return (_at ? text.substring(1) : text).trim().toLowerCase();
  }

  _Scope get _scope => _signs[_sign] ?? scope;

  List<_Scope> get _scopes => [
    if (_inDm) _Scope.messages,
    _Scope.all,
    _Scope.people,
    if (state.dms.any((d) => d.isGroup)) _Scope.chats,
    if (state.group != null) _Scope.channels,
    if (state.groups.isNotEmpty) _Scope.servers,
    if (chat != null && !_inDm) _Scope.messages,
    _Scope.settings,
  ];

  /// The words' box. On phones it gets the keyboard only once the search has slid in: the keyboard coming up
  /// resizes the screen, which made the animation stutter.
  final _field = FocusNode();
  Animation<double>? _shown;

  static bool get _phone =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_phone || _shown != null) return;
    final shown = ModalRoute.of(context)?.animation;
    if (shown == null || shown.status == AnimationStatus.completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _field.requestFocus();
      });
      return;
    }
    _shown = shown..addStatusListener(_slidIn);
  }

  void _slidIn(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _shown?.removeStatusListener(_slidIn);
    if (mounted && !_closing) _field.requestFocus();
  }

  /// Leaving the app (or the browser tab) closes the search, as Spotlight does: on an iPhone, coming back to it
  /// still open showed only a grey screen.
  late final _leave = AppLifecycleListener(onHide: _closeForGood, onPause: _closeForGood);

  @override
  void initState() {
    super.initState();
    if (_inDm && widget.from == null) scope = _Scope.messages;
    _leave; // starts listening
  }

  /// Takes the search away at once, without its closing animation (nothing is drawn while the app is away).
  void _closeForGood() {
    if (!mounted || _closing) return;
    _closing = true;
    _field.unfocus();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) Navigator.of(context).removeRoute(route);
  }

  @override
  void dispose() {
    if (_keyboardSeen > 150) _keyboardHeight = _keyboardSeen;
    _leave.dispose();
    _shown?.removeStatusListener(_slidIn);
    _field.dispose();
    _typing?.cancel();
    words.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _changed() {
    _searchSoon();
  }

  // Messages are looked up a moment after typing stops, not at every letter.
  void _searchSoon({bool immediate = false}) {
    _typing?.cancel();
    _ticket++;
    setState(() {
      selected = 0;
      hits = null;
      more = false;
      error = null;
      loading = _ready;
    });
    if (!_ready) return;
    if (immediate) {
      unawaited(_search());
    } else {
      _typing = Timer(const Duration(milliseconds: 280), _search);
    }
  }

  // ---- What's found ----

  /// What everyone's found in. These lists are replaced, never changed.
  Object get _among => (state.friends.friends, state.dms, state.group, state.user?.id, namesTurn);
  (Object, List<(User, List<String>)>)? _known;

  /// Friends first, then people in your chats, then the open server's members; each with their names in small letters.
  List<(User, List<String>)> get _everyone {
    final among = _among;
    if (_known case (final from, final people) when from == among) return people;
    final me = state.user?.id;
    final seen = <String>{};
    final people = [
      for (final u in [...state.friends.friends, for (final d in state.dms) ...d.members, ...?state.group?.members])
        if (u.id != me && seen.add(u.id)) (u, [u.name.toLowerCase(), shownName(u.username).toLowerCase()]),
    ];
    _known = (among, people);
    return people;
  }

  /// Everything that matches what's typed, best first within each kind.
  List<_Item> _found() {
    final q = _query;
    final scope = _scope;
    final me = state.user?.id ?? '';
    final items = <_Item>[];

    if (q.isEmpty) {
      // Nothing typed yet: your latest chats, like Spotlight's suggestions.
      if (scope == _Scope.all || scope == _Scope.people || scope == _Scope.chats) {
        final recent = state.dms.where((d) => scope == _Scope.all || (scope == _Scope.chats ? d.isGroup : !d.isGroup));
        for (final d in recent.take(6)) {
          items.add(
            _Item(
              scope: d.isGroup ? _Scope.chats : _Scope.people,
              title: d.title,
              // On a phone the picture says enough: just the names, to keep the list short.
              subtitle: _phone ? null : (d.isGroup ? 'Group chat' : 'Direct message'),
              leading: DmAvatar(d, myId: me, size: 30, showStatus: !d.isGroup),
              action: 'Open chat',
              open: () => _openDm(d),
            ),
          );
        }
      }
      if (scope == _Scope.channels || scope == _Scope.servers || scope == _Scope.settings) {
        // A kind picked with nothing typed: all of it.
        return _items(_matching(' ', scope), me);
      }
      return items;
    }
    return _items(_matching(q, scope), me);
  }

  (Object, _Found)? _lastFound;

  /// The best of each kind [scope] wants. Kept while nothing they come from changes: the arrow keys, the mouse passing
  /// over the rows or messages coming in don't look through everyone again. [q] ' ' matches everything (a kind picked
  /// with nothing typed).
  _Found _matching(String q, _Scope scope) {
    final from = (q, scope, _among, state.groups);
    if (_lastFound case (final last, final found) when last == from) return found;
    final all = q == ' ';
    int score(Iterable<String> names) => all ? 1 : nameScore(q, names.map((n) => n.toLowerCase()));
    final limit = scope == _Scope.all ? 4 : 50;
    List<(T, int)> best<T>(_Scope kind, Iterable<T> Function() of, int Function(T) score) =>
        scope == _Scope.all || scope == kind ? bestMatches(of(), limit, score) : const [];
    final found = (
      people: [
        for (final (p, score) in best(_Scope.people, () => _everyone, (p) => all ? 1 : nameScore(q, p.$2))) (p.$1, score),
      ],
      chats: best(
        _Scope.chats,
        () => state.dms.where((d) => d.isGroup),
        (d) => score([d.title, ...d.members.map((m) => m.name)]),
      ),
      channels: best(_Scope.channels, () => state.group?.channels ?? const <TextChannel>[], (c) => score([c.name])),
      servers: best(_Scope.servers, () => state.groups, (g) => score([g.name])),
      // The page's own name counts more than the words that also find it.
      pages: best(
        _Scope.settings,
        () => _pages,
        (p) => all ? 1 : (score([p.title]) == 0 ? (score(p.words.split(' ')) >= 2 ? 1 : 0) : 3),
      ),
    );
    _lastFound = (from, found);
    return found;
  }

  /// The rows of what was found. Made each time, so a status or a picture in them isn't an old one.
  List<_Item> _items(_Found found, String me) => [
    for (final (u, score) in found.people)
      _Item(
        scope: _Scope.people,
        title: u.name,
        subtitle: u.name == shownName(u.username) ? null : shownName(u.username),
        leading: Avatar(u.username, size: 30, status: state.statusOf(u)),
        action: 'Message',
        score: score,
        open: () => _message(u),
      ),
    for (final (d, score) in found.chats)
      _Item(
        scope: _Scope.chats,
        title: d.title,
        subtitle: d.members.map((m) => m.name).take(4).join(', '),
        leading: DmAvatar(d, myId: me, size: 30),
        action: 'Open chat',
        score: score,
        open: () => _openDm(d),
      ),
    for (final (c, score) in found.channels)
      _Item(
        scope: _Scope.channels,
        title: c.name,
        subtitle: state.group?.name,
        leading: const _Tile(Icons.tag),
        action: 'Open channel',
        score: score,
        open: () => _openChannel(c),
      ),
    for (final (g, score) in found.servers)
      _Item(
        scope: _Scope.servers,
        title: g.name,
        subtitle: 'Server',
        leading: ServerAvatar(g.id, g.name, icon: g.icon, size: 30),
        action: 'Open server',
        score: score,
        open: () => _openServer(g.id),
      ),
    for (final (p, score) in found.pages)
      _Item(
        scope: _Scope.settings,
        title: p.title,
        subtitle: p.title == 'Settings' ? null : 'Settings',
        leading: _Tile(p.icon),
        action: 'Open',
        score: score,
        open: () => _openPage(p),
      ),
  ];

  List<_Item> _messageItems() {
    final list = hits;
    if (list == null) return const [];
    final showChannel = wholeServer && (chat?.isServer ?? false);
    return [
      for (final hit in scope == _Scope.messages ? list : list.take(4))
        _Item(
          scope: _Scope.messages,
          title: hit.message.text.isNotEmpty ? hit.message.text : hit.message.attachmentPreview,
          subtitle: [
            shownName(hit.message.username),
            _when(hit.message.at),
            if (showChannel) '#${hit.channelName}',
          ].join(' · '),
          leading: Avatar(hit.message.username, size: 30),
          action: 'Jump to message',
          lit: _searched,
          open: () => _open(hit),
        ),
    ];
  }

  /// The rows in the order shown: the top hit first, then each kind's.
  List<_Item> _rows() {
    final found = _found();
    final messages = _messageItems();
    if (found.isEmpty) return messages;
    // The best match of all leads, as Spotlight's "Top hit" (the first of the best kind on a tie).
    var top = found.first;
    for (final i in found) {
      if (i.score > top.score) top = i;
    }
    return [top, ...found.where((i) => !identical(i, top)), ...messages];
  }

  // ---- Opening what's picked ----

  /// Closes the search, then [go]; on a phone, a chat it opened becomes its own page.
  Future<void> _close(Future<void> Function() go, {bool chatPage = false}) async {
    if (_closing) return;
    _closing = true;
    final navigator = Navigator.of(context);
    final wide = _wide;
    navigator.pop();
    try {
      await go();
      if (chatPage && !wide && state.chat != null) {
        final opened = state.chat!;
        navigator.popUntil((route) => route.isFirst);
        unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, opened))));
      }
    } catch (e) {
      if (widget.outer.mounted) showError(widget.outer, e);
    }
  }

  Future<void> _message(User person) => _close(() => state.messageUser(person.id), chatPage: true);
  Future<void> _openDm(DmChat dm) => _close(() async => state.openDmChat(dm), chatPage: true);
  Future<void> _openChannel(TextChannel c) => _close(() async => state.openChannel(c), chatPage: true);
  Future<void> _openServer(String id) => _close(() async {
    if (!_wide) Navigator.of(widget.outer).popUntil((route) => route.isFirst);
    await state.openGroup(id);
  });
  Future<void> _openPage(_Page p) {
    final navigator = Navigator.of(context);
    return _close(() => navigator.push(MaterialPageRoute<void>(builder: (_) => p.page())));
  }

  /// Opens the result's channel (closing the search) and scrolls to it there.
  Future<void> _open(SearchHit hit) async {
    if (_closing) return;
    _closing = true;
    final chat = this.chat!;
    final navigator = Navigator.of(context);
    final wide = _wide;
    navigator.pop();
    var target = state.chat;
    if (hit.channelId != chat.channelId) {
      final channel = state.group?.channels.where((c) => c.id == hit.channelId).firstOrNull;
      if (channel == null) return;
      // On a phone the channel is its own page: back to the server first, then into the result's channel.
      if (!wide) navigator.popUntil((route) => route.isFirst);
      state.openChannel(channel);
      target = state.chat;
      if (!wide && target != null) {
        final opened = target;
        unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, opened))));
      }
    }
    if (target == null) return;
    final reached = await target.focusOn(hit.message.id, hit.message.seq);
    if (!reached && widget.outer.mounted) showNotReached(widget.outer, target);
  }

  // ---- Messages ----

  bool get _ready =>
      chat != null &&
      (_scope == _Scope.messages
          ? _query.isNotEmpty || from != null || content != null
          : _scope == _Scope.all && _query.length >= 2);

  Future<void> _search({bool next = false}) async {
    final chat = this.chat;
    if (chat == null || !_ready || (next && loading)) return;
    _typing?.cancel();
    final ticket = ++_ticket;
    final text = words.text.trim();
    setState(() {
      loading = true;
      error = null;
      if (!next) _searched = _wordsOf(text);
    });
    try {
      if (!next && !chat.isServer && _searched.isNotEmpty) {
        unawaited(_matches.text.prepare(chat.messages, () => mounted && !_closing && ticket == _ticket));
      }
      final page = await chat.api.searchMessages(
        channelId: wholeServer ? null : chat.channelId,
        groupId: wholeServer ? state.group?.id : null,
        words: text,
        from: from?.id,
        has: content?.name,
        after: since,
        before: before,
        beforeSeq: next ? _matches.beforeSeq : null,
      );
      if (!mounted || ticket != _ticket) return;
      final existing = next ? hits ?? const <SearchHit>[] : chat.isServer ? const <SearchHit>[] : _localHits(chat);
      final found = _matches.merge(existing, page);
      setState(() {
        hits = found;
        more = page.more && _matches.beforeSeq != null;
        encrypted = encrypted && next || page.encrypted;
        loading = false;
      });
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  /// Confirmed messages are already ordered. Walk backwards so we can
  /// merge encrypted matches with the server page without sorting again.
  List<SearchHit> _localHits(ChannelChat chat) {
    final matches = _matches.text.query(_searched.map((w) => w.toLowerCase()).toList());
    return [
      for (final m in chat.messages.reversed)
        if (m.seq > 0 &&
            !m.deleted &&
            m.kind == null &&
            (content == null || content!.matches(m)) &&
            (from == null || m.userId == from!.id) &&
            (since == null || !m.at.isBefore(since!)) &&
            (before == null || m.at.isBefore(before!)) &&
            matches(m))
          SearchHit(m, channelId: chat.channelId, channelName: chat.channelName),
    ];
  }

  /// The people the results can be from: the server's members, or the DM's or group chat's.
  List<User> get _people {
    final chat = this.chat!;
    if (chat.isServer) return state.group?.members ?? const [];
    return state.dms.where((d) => d.channelId == chat.channelId).firstOrNull?.members ?? const [];
  }

  Future<void> _pickPerson() async {
    String key(User u) => shownName(u.username).toLowerCase();
    final people = [..._people]..sort((a, b) => key(a).compareTo(key(b)));
    final picked = await showAppDialog<User>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('From'),
        children: [
          SizedBox(
            width: 320,
            height: (people.length * 48.0).clamp(48, 360),
            child: ListView(
              children: [
                for (final p in people)
                  ListTile(
                    leading: Avatar(p.username, size: 28),
                    title: Text(shownName(p.username)),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return; // the app was left meanwhile, which closes the search
    setState(() => from = picked);
    _searchSoon(immediate: true);
  }

  Future<void> _pickDay({required bool isSince}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (isSince ? since : before) ?? now,
      firstDate: DateTime(2024),
      lastDate: DateTime(now.year, now.month, now.day + 1),
    );
    if (picked == null || !mounted) return;
    // The start of that day here: "since" counts it in, "before" stops just before it.
    final day = DateTime(picked.year, picked.month, picked.day);
    setState(() => isSince ? since = day : before = day);
    _searchSoon(immediate: true);
  }

  // ---- Keys ----

  /// The grey words after what's typed: the rest of the top hit's name, when it starts with what's typed.
  String? _fillIn(List<_Item> rows) {
    if (rows.isEmpty || selected != 0) return null;
    final typed = words.text;
    final sel = words.selection;
    if (typed.trim().isEmpty || !sel.isCollapsed || sel.end != typed.length || words.value.composing.isValid) {
      return null;
    }
    final name = rows.first.title;
    final q = _at ? typed.trimLeft().substring(1) : typed;
    if (q.isEmpty || q.length >= name.length || !name.toLowerCase().startsWith(q.toLowerCase())) return null;
    return name.substring(q.length);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // Enter opens the picked row (here rather than through the text box's own Enter, which not every platform
      // sends on).
      if (event is KeyDownEvent && !words.value.composing.isValid) _enter();
      return words.value.composing.isValid ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    // Ordinary typing updates the list via _changed. Avoid building a
    // second set of rows for the key event before the text changes.
    if (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.tab && key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final rows = _rows();
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      if (rows.isEmpty) return KeyEventResult.handled;
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(() => selected = (selected + step).clamp(0, rows.length - 1));
      _showSelected(atEnd: step > 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab || (key == LogicalKeyboardKey.arrowRight && _fillIn(rows) != null)) {
      // Tab: takes the grey fill-in (or the picked row's name).
      if (rows.isEmpty) return KeyEventResult.handled;
      final name = rows[selected.clamp(0, rows.length - 1)].title;
      if (rows[selected.clamp(0, rows.length - 1)].scope == _Scope.messages) return KeyEventResult.handled;
      final text = '${_sign ?? ''}$name';
      words.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _changed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Scrolls the row the arrow keys moved to into view (at the bottom going down, the top going up).
  void _showSelected({required bool atEnd}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (selected >= _rowKeys.length) return;
      final row = _rowKeys[selected].currentContext;
      if (row == null) return;
      unawaited(
        Scrollable.ensureVisible(
          row,
          duration: const Duration(milliseconds: 120),
          alignmentPolicy: atEnd
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    });
  }

  void _enter() {
    if (_bare) return;
    final rows = _rows();
    if (rows.isEmpty) {
      _typing?.cancel();
      unawaited(_search());
      return;
    }
    unawaited(rows[selected.clamp(0, rows.length - 1)].open());
  }

  // ---- Looks ----

  /// On a phone with nothing typed yet (and no kind picked): just the bar, no chips, tip or recent chats.
  bool get _bare => MediaQuery.sizeOf(context).width < 820 && words.text.isEmpty && _scope == _Scope.all;

  @override
  Widget build(BuildContext context) {
    final bare = _bare;
    // On a phone, only the best few under All, to keep it small above the keyboard (a picked kind shows them all).
    final all = bare ? <_Item>[] : _rows();
    final rows = MediaQuery.sizeOf(context).width < 820 && _scope == _Scope.all ? all.take(SearchResults.count.value).toList() : all;
    if (selected >= rows.length) selected = 0;
    // The grey fill-in after the words ("ado – Message") only on a computer: on a phone it gets in the way of typing.
    final fill = MediaQuery.sizeOf(context).width >= 820 ? _fillIn(rows) : null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final faint = dark ? Colors.white38 : Colors.black38;
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 820;
    // Opened from Home's search bar: its bar is that bar's size (height, icon, words), so it sits right in it.
    final inBar = widget.from;
    final textStyle = TextStyle(fontSize: inBar != null ? 13 : (wide ? 22 : 16), height: 1.25, color: dark ? Colors.white : Colors.black87);
    // On a phone it sits on the keyboard (see the end).
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final safe = MediaQuery.paddingOf(context);

    // The bar: the magnifier, the words, and the grey fill-in right after them.
    final barRow = Padding(
      padding: inBar != null
          ? const EdgeInsets.symmetric(horizontal: 10)
          : EdgeInsets.symmetric(horizontal: wide ? 14 : 12, vertical: wide ? 10 : 8),
      child: Row(
        children: [
          Icon(Icons.search, size: inBar != null ? 18 : (wide ? 26 : 20), color: faint),
          SizedBox(width: inBar != null ? 6 : 10),
          Expanded(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (fill != null)
                  IgnorePointer(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: words.text,
                            style: const TextStyle(color: Colors.transparent),
                          ),
                          TextSpan(text: fill),
                          TextSpan(
                            text: '  –  ${rows.first.action}',
                            style: TextStyle(color: faint.withValues(alpha: .25)),
                          ),
                        ],
                      ),
                      style: textStyle.copyWith(color: faint),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                    ),
                  ),
                Focus(
                  onKeyEvent: _key,
                  child: TextField(
                    controller: words,
                    focusNode: _field,
                    autofocus: !_phone,
                    style: textStyle,
                    cursorWidth: 2,
                    textInputAction: TextInputAction.search,
                    // Names and channels, not sentences: no autocorrect or word suggestions.
                    autocorrect: false,
                    enableSuggestions: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    textCapitalization: TextCapitalization.none,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      floatingLabelBehavior: FloatingLabelBehavior.never,
                      hintText: chat == null
                          ? (wide ? 'Search people, chats, servers and settings' : 'Search')
                          : _scope == _Scope.messages && _inDm
                          ? 'Search this chat'
                          : wide
                          ? 'Search ${chat!.isServer ? '#' : ''}${chat!.channelName}, people and more'
                          : 'Search ${chat!.isServer ? '#' : ''}${chat!.channelName}',
                      hintStyle: textStyle.copyWith(color: faint),
                    ),
                    onChanged: (_) => _changed(),
                    // Enter is taken in [_key]; a phone's search key still comes here.
                    onSubmitted: (_) => _enter(),
                  ),
                ),
              ],
            ),
          ),
          if (loading)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: faint)),
            ),
        ],
      ),
    );
    final bar = inBar != null ? SizedBox(height: inBar.height, child: barRow) : barRow;

    final scopes = _scopes;
    final chips = SizedBox(
      height: wide ? 30 : 28,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final s in scopes)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _Pill(
                label: s == _Scope.messages && _inDm ? 'This chat' : s.label,
                on: _scope == s,
                onTap: () {
                  if (_at && s != _signs[_sign]) words.text = words.text.trimLeft().substring(1).trimLeft();
                  setState(() {
                    if (s != _Scope.messages) {
                      content = null;
                      from = null;
                      since = before = null;
                      wholeServer = false;
                    }
                    scope = s;
                    selected = 0;
                  });
                  _searchSoon();
                },
              ),
            ),
        ],
      ),
    );

    // The same key for a row's place from one build to the next: a new one would make a new row each time, which
    // loses a click that's under way and, under a resting mouse, keeps redrawing.
    while (_rowKeys.length < rows.length) {
      _rowKeys.add(GlobalKey());
    }
    final showMessages = _scope == _Scope.messages && chat != null;
    final headings = [
      for (final (i, item) in rows.indexed)
        i == 0 && _query.isNotEmpty && rows.length > 1 ? 'Top hit' : _headingOf(item),
    ];
    final nothing = rows.isEmpty && !loading && (_query.isNotEmpty || _scope != _Scope.all) && error == null;

    final list = <Widget>[
      if (showMessages) _filters(),
      if (error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(error!, style: const TextStyle(color: danger)),
        ),
      for (final (i, item) in rows.indexed) ...[
        if (i == 0 || headings[i] != headings[i - 1]) _Heading(headings[i]),
        _Row(
          key: _rowKeys[i],
          item: item,
          compact: !wide,
          on: i == selected,
          onTap: () => unawaited(item.open()),
          onHover: () {
            if (selected != i) setState(() => selected = i);
          },
        ),
      ],
      if (showMessages && more && hits != null)
        Center(
          child: TextButton(onPressed: () => _search(next: true), child: const Text('Show older results')),
        ),
      if (showMessages &&
          chat != null &&
          !chat!.isServer &&
          (encrypted || chat!.api.e2ee.security[chat!.chatId] == ChatSecurity.encrypted))
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Text(
            'Encrypted messages can only be searched on your device, among the ones loaded in this chat. '
            'Scroll up in the chat to load older ones.',
            style: TextStyle(fontSize: 12, color: mutedText),
          ),
        ),
      if (nothing)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            !_ready && _scope == _Scope.messages ? 'Type a word or choose a filter.' : 'Nothing found.',
            style: TextStyle(color: faint),
          ),
        ),
    ];

    // How the signs work: shown before anything is typed, and which kind a sign typed in front picks.
    final sign = _sign;
    final tip = sign != null
        ? 'Only ${_signs[sign]!.label.toLowerCase()}. Delete the $sign to search everything.'
        : words.text.trim().isEmpty && wide && !showMessages
        ? 'Tip: start with @ to find people, # for channels, * for servers.'
        : null;

    // Phones do without the blur: it had to be drawn for every letter typed and every frame the results scroll.
    final blur = !_phone;
    final tint = dark ? const Color(0xC8262629) : const Color(0xD0F4F4F7);
    final radius = BorderRadius.circular(inBar != null ? 10 : (wide ? 16 : 14));
    final box = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // Soft: a light close shadow and a wide faint one, so there's no hard edge under it.
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .16), blurRadius: 18, offset: const Offset(0, 4)),
          BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 60, spreadRadius: -6, offset: const Offset(0, 14)),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: LargeBlur(child: BackdropFilter(
          enabled: blur,
          filter: popupBlur(context, mobileSigma: 40),
          child: Material(
            color: blur ? tint : tint.withAlpha(255),
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: dark ? Colors.white24 : Colors.black12, width: .5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                bar,
                if (!bare) ...[
                  chips,
                  if (tip != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text(tip, style: TextStyle(fontSize: 12, color: faint)),
                    ),
                  const SizedBox(height: 6),
                ],
                // Grows and shrinks smoothly as results come and go.
                Flexible(
                  child: MotionSize(
                    milliseconds: 160,
                    curve: Curves.easeOutCubic,
                    child: bare || list.isEmpty
                        ? const SizedBox(width: double.infinity)
                        : ListView(
                            controller: scroll,
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                            children: list,
                          ),
                  ),
                ),
              ],
            ),
          ),
        )),
      ),
    );
    if (inBar != null) return _fromBar(box, inBar, radius.topLeft.x, keyboard, safe, screen, wide);
    if (wide) {
      return SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: screen.height * .16, left: 12, right: 12, bottom: 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 680, maxHeight: screen.height * .66),
              child: box,
            ),
          ),
        ),
      );
    }
    // A phone: the bar stays in one place, typed in or not: as high as the tallest list needs, so the results grow
    // down from it to the keyboard (or the bottom of the screen before it's up), never past it.
    // The keyboard comes up only after the opening animation: until then, where it was last time, so the bar doesn't
    // jump when it arrives.
    // It passes through smaller heights while sliding up, so only the tallest seen this time counts; kept for next
    // time when the search closes (see [dispose]).
    _keyboardSeen = math.max(_keyboardSeen, keyboard);
    const gap = 6.0;
    final bottom = math.max(math.max(_keyboardSeen, _keyboardHeight), safe.bottom) + gap;
    // Room for the bar, the chips and the results (Settings → Appearance → Search) with a heading or two.
    final fits = 96.0 + SearchResults.count.value * 50 + 2 * 28;
    final height = math.min(math.max(160.0, screen.height - safe.top - gap - bottom), fits);
    final top = math.max(safe.top + gap, screen.height - bottom - height);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: top, left: 8, right: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 680, maxHeight: height),
          child: box,
        ),
      ),
    );
  }

  /// Opened from the search bar in Home's header: at that bar's top left, growing out of it, wider than it to the
  /// right and down to the keyboard (phone) or two thirds of the way down (computer).
  Widget _fromBar(Widget box, Rect from, double radius, double keyboard, EdgeInsets safe, Size screen, bool wide) {
    const gap = 8.0;
    final left = from.left.clamp(gap, math.max(gap, screen.width - 200)).toDouble();
    // Right on the bar: its own bar covers that one exactly.
    final top = math.max(safe.top, from.top);
    final width = math.max(from.width, math.min(wide ? 560.0 : double.infinity, screen.width - left - gap));
    double height;
    if (wide) {
      height = screen.height * .66;
    } else {
      // As in the middle: the keyboard comes up only after the animation, so until then where it was last time.
      _keyboardSeen = math.max(_keyboardSeen, keyboard);
      final bottom = math.max(math.max(_keyboardSeen, _keyboardHeight), safe.bottom) + gap;
      height = math.max(120.0, screen.height - top - bottom);
    }
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: EasedMotion(
              animation: ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation,
              builder: (context, grow, box) => AnimatedBuilder(
                animation: grow,
                builder: (context, child) => _Grow(t: grow.value, from: from.size, radius: radius, child: child),
                child: box,
              ),
              child: box,
            ),
          ),
        ),
      ],
    );
  }

  /// The phone keyboard's height when last seen (a typical iPhone's until then).
  static double _keyboardHeight = 336;
  double _keyboardSeen = 0;

  String _headingOf(_Item item) {
    if (_query.isEmpty && _scope == _Scope.all) return 'Recent';
    return item.scope.label;
  }

  /// The message filters (Messages picked): where, from whom, since and before.
  Widget _filters() {
    final chat = this.chat!;
    void again() {
      _searchSoon(immediate: true);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          if (!chat.isServer)
            for (final type in _Content.values)
              _Pill(
                label: type.label,
                on: content == type,
                onTap: () {
                  setState(() => content = content == type ? null : type);
                  again();
                },
              ),
          if (chat.isServer && state.group != null) ...[
            _Pill(
              label: 'This channel',
              on: !wholeServer,
              onTap: () {
                setState(() => wholeServer = false);
                again();
              },
            ),
            _Pill(
              label: 'Whole server',
              on: wholeServer,
              onTap: () {
                setState(() => wholeServer = true);
                again();
              },
            ),
          ],
          _FilterChip(
            icon: Icons.person_outline,
            label: from == null ? 'From anyone' : 'From ${shownName(from!.username)}',
            set: from != null,
            onPressed: _pickPerson,
            onClear: () {
              setState(() => from = null);
              again();
            },
          ),
          _FilterChip(
            icon: Icons.event_outlined,
            label: since == null ? 'Since…' : 'Since ${_day(since!)}',
            set: since != null,
            onPressed: () => _pickDay(isSince: true),
            onClear: () {
              setState(() => since = null);
              again();
            },
          ),
          _FilterChip(
            icon: Icons.event_busy_outlined,
            label: before == null ? 'Before…' : 'Before ${_day(before!)}',
            set: before != null,
            onPressed: () => _pickDay(isSince: false),
            onClear: () {
              setState(() => before = null);
              again();
            },
          ),
        ],
      ),
    );
  }
}

/// A small heading over a kind of results ("Top hit", "People", …).
class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 3),
    child: Text(
      text,
      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: mutedText, letterSpacing: .3),
    ),
  );
}

/// One result: its picture, name and line under it; lit up while the arrow keys or the mouse are on it.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.item,
    required this.on,
    required this.onTap,
    required this.onHover,
    this.compact = false,
  });
  final _Item item;

  /// On a phone: a little less space around it, and no "Open chat" at the end (there's no mouse to point at it).
  final bool compact;
  final bool on;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final message = item.scope == _Scope.messages;
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.time(context, 90),
          curve: Motion.enter,
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: compact ? 6 : 7),
          decoration: BoxDecoration(
            color: on ? (dark ? Colors.white.withValues(alpha: .12) : Colors.black.withValues(alpha: .07)) : null,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              SizedBox(width: 30, height: 30, child: Center(child: item.leading)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(children: message ? _lit(item.title, item.lit) : [TextSpan(text: item.title)]),
                      maxLines: message ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5),
                    ),
                    if (item.subtitle != null && item.subtitle!.isNotEmpty)
                      Text(
                        item.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: mutedText),
                      ),
                  ],
                ),
              ),
              if (on && !compact)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(item.action, style: const TextStyle(fontSize: 12, color: mutedText)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A Settings page's or a channel's icon, in a rounded square like an app icon.
class _Tile extends StatelessWidget {
  const _Tile(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(color: accent.withValues(alpha: .22), borderRadius: BorderRadius.circular(8)),
    child: Icon(icon, size: 18),
  );
}

/// A small rounded chip like Spotlight's: one kind of results, or a message filter.
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: Motion.time(context, 140),
          curve: Motion.enter,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: on
                ? accent.withValues(alpha: .55)
                : (dark ? Colors.white.withValues(alpha: .08) : Colors.black.withValues(alpha: .06)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: on ? FontWeight.w600 : FontWeight.w500)),
        ),
      ),
    );
  }
}

/// A filter's chip: tap to choose, × to clear once set.
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.icon,
    required this.label,
    required this.set,
    required this.onPressed,
    required this.onClear,
  });
  final IconData icon;
  final String label;
  final bool set;
  final VoidCallback onPressed;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => InputChip(
    avatar: Icon(icon, size: 18),
    label: Text(label),
    selected: set,
    showCheckmark: false,
    onPressed: onPressed,
    onDeleted: set ? onClear : null,
  );
}

List<String> _wordsOf(String text) => text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// [text] with every place one of [words] is (any case) lit up.
List<TextSpan> _lit(String text, List<String> words) {
  final lower = text.toLowerCase();
  final marked = List<bool>.filled(text.length, false);
  for (final word in words) {
    final w = word.toLowerCase();
    // Lower-casing can change a string's length in rare scripts; then nothing is lit rather than the wrong letters.
    if (w.isEmpty || lower.length != text.length) continue;
    for (var at = lower.indexOf(w); at >= 0; at = lower.indexOf(w, at + w.length)) {
      for (var i = at; i < at + w.length; i++) {
        marked[i] = true;
      }
    }
  }
  final spans = <TextSpan>[];
  var start = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || marked[i] != marked[start]) {
      final part = text.substring(start, i);
      spans.add(
        marked[start]
            ? TextSpan(
                text: part,
                style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: accent.withValues(alpha: .3)),
              )
            : TextSpan(text: part),
      );
      start = i;
    }
  }
  return spans;
}

String _two(int n) => n.toString().padLeft(2, '0');
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _day(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';

/// When a result was sent: the time today, else the day and time.
String _when(DateTime t) {
  final now = DateTime.now();
  final clock = '${_two(t.hour)}:${_two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return 'Today $clock';
  return '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}, $clock';
}
