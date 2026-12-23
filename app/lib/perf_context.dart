// What the app was doing around each performance reading, so a report says why the processor or memory went up, not
// only that it did: where you were in the app, what you were doing (mouse, wheel, typing), how long frames took and
// where (the app's own work or drawing), what's on screen that costs (blurs, pictures), the pictures held in memory
// and what came from the server. Collected only while the performance page shows or a recording runs.
import 'dart:math';
import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One reading's worth of context.
class PerfContext {
  const PerfContext({
    this.place,
    this.onScreen = const [],
    this.elements = 0,
    this.blurs = 0,
    this.pictures = 0,
    this.walkMs = 0,
    this.moves = 0,
    this.wheel = 0,
    this.clicks = 0,
    this.keys = 0,
    this.frameMs,
    this.worstFrameMs,
    this.buildMs,
    this.rasterMs,
    this.slowFrames = 0,
    this.pictureCacheMb,
    this.livePictures,
    this.requests = 0,
    this.receivedKb = 0,
    this.slowestRequest,
    this.biggestRequest,
    this.stall,
  });

  /// Where you were (from the app's state: "server Foo, #general") and the screens, dialogs and pickers showing.
  final String? place;
  final List<String> onScreen;

  /// Widgets on screen, blurs among them (each redrawn with what's behind it every frame), and pictures.
  final int elements;
  final int blurs;
  final int pictures;

  /// How long looking through the screen took (this report's own cost).
  final double walkMs;

  /// Input since the reading before: mouse moves (or finger drags), wheel or trackpad scrolls, clicks or taps, keys.
  final int moves;
  final int wheel;
  final int clicks;
  final int keys;

  /// Frames since the reading before: average and worst time from start to on screen, the average time of the app's
  /// own work (build, layout, paint: the UI thread) and of drawing (the raster thread), and how many missed the
  /// screen's refresh.
  final double? frameMs;
  final double? worstFrameMs;
  final double? buildMs;
  final double? rasterMs;
  final int slowFrames;

  /// Decoded pictures held for reuse, and pictures in use on screen.
  final double? pictureCacheMb;
  final int? livePictures;

  /// Requests to the server since the reading before, what came back, and the slowest and biggest (path, ms, KB).
  final int requests;
  final int receivedKb;
  final ({String path, int ms, int kb})? slowestRequest;
  final ({String path, int ms, int kb})? biggestRequest;

  /// The worst stall since the reading before (see [PerfContextCollector.stallMs]), described.
  final String? stall;

  bool get hadInput => moves + wheel + clicks + keys > 0;
}

/// Collects [PerfContext] between readings.
class PerfContextCollector {
  PerfContextCollector._();
  static final instance = PerfContextCollector._();

  /// Says where you are in the app ("server Foo, #general"), set by the home screen.
  static String Function()? where;

  /// A frame that took this long from start to on screen is a stall you'd notice: the worst of each reading goes in
  /// the report's "What happened", with where it was.
  static const stallMs = 100.0;
  String? _stall;
  double _stallMs = 0;

  bool _running = false;

  int _moves = 0, _wheel = 0, _clicks = 0, _keys = 0;
  int _frames = 0, _slow = 0;
  double _total = 0, _build = 0, _raster = 0, _worst = 0;
  int _requests = 0, _bytes = 0;
  ({String path, int ms, int kb})? _slowest, _biggest;

  void start() {
    if (_running) return;
    _running = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _reset();
  }

  void stop() {
    if (!_running) return;
    _running = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    HardwareKeyboard.instance.removeHandler(_key);
    SchedulerBinding.instance.removeTimingsCallback(_timings);
  }

  void _reset() {
    _moves = _wheel = _clicks = _keys = 0;
    _frames = _slow = 0;
    _total = _build = _raster = _worst = 0;
    _requests = _bytes = 0;
    _slowest = _biggest = null;
    _stall = null;
    _stallMs = 0;
  }

  void _pointer(PointerEvent e) {
    if (e is PointerMoveEvent || e is PointerHoverEvent) {
      _moves++;
    } else if (e is PointerScrollEvent || e is PointerPanZoomUpdateEvent) {
      _wheel++;
    } else if (e is PointerDownEvent) {
      _clicks++;
    }
  }

  bool _key(KeyEvent e) {
    if (e is KeyDownEvent || e is KeyRepeatEvent) _keys++;
    return false; // only counting: every key still goes where it was going
  }

  void _timings(List<FrameTiming> timings) {
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    final hz = display == null || display.refreshRate < 20 ? 60.0 : display.refreshRate;
    final budget = 1000 / hz;
    for (final t in timings) {
      final total = t.totalSpan.inMicroseconds / 1000;
      final build = t.buildDuration.inMicroseconds / 1000;
      final raster = t.rasterDuration.inMicroseconds / 1000;
      _frames++;
      _total += total;
      _build += build;
      _raster += raster;
      _worst = max(_worst, total);
      if (build > budget || raster > budget) _slow++;
      if (total >= stallMs && total > _stallMs) {
        _stallMs = total;
        final where = _placeLine();
        _stall =
            'Slow frame: ${total.round()} ms (app ${build.round()} ms, drawing ${raster.round()} ms)'
            '${where == null || where.isEmpty ? '' : ' on $where'}';
      }
    }
  }

  /// A request to the server ended: [path] (its query is left out of the report), how long it took and how much
  /// came back. One the server holds on purpose ([waits]) is counted, but never as the slowest: it took its 25
  /// seconds in every reading, and hid the request that really was slow.
  void request(String path, int ms, int bytes) {
    if (!_running) return;
    _requests++;
    _bytes += bytes;
    final kb = (bytes / 1024).round();
    final entry = (path: _tidy(path), ms: ms, kb: kb);
    if (!waits(path) && (_slowest == null || ms > _slowest!.ms)) _slowest = entry;
    if (_biggest == null || bytes > _biggest!.kb * 1024) _biggest = entry;
  }

  /// Whether the server holds the answer to [path] until there's news (up to 25 seconds; see api.dart): the wait for
  /// anything new (/api/live), and the ones for a change since a mark (a server, calls ringing, a room's sounds).
  /// With an empty mark those answer at once.
  static bool waits(String path) => path.startsWith('/api/live?') || _marked.hasMatch(path);
  static final _marked = RegExp(r'[?&]mark=[^&]');

  /// A path without its query (search words stay out of the report) and with long ids shortened.
  static String _tidy(String path) {
    final bare = path.split('?').first;
    return bare.replaceAllMapped(RegExp(r'[0-9a-fA-F-]{16,}'), (_) => '…');
  }

  String? _lastScreens;
  String? _placeLine() {
    final place = _safeWhere();
    final screens = _lastScreens;
    if (place == null) return screens;
    return screens == null || screens.isEmpty ? place : '$place ($screens)';
  }

  static String? _safeWhere() {
    try {
      return where?.call();
    } catch (_) {
      return null;
    }
  }

  /// The context since the reading before, and starts counting again.
  PerfContext take() {
    final walk = Stopwatch()..start();
    final screens = <String>[];
    var elements = 0, blurs = 0, pictures = 0;
    void visit(Element e) {
      elements++;
      final w = e.widget;
      if (w is Offstage && w.offstage) return;
      if (w is Visibility && !w.visible) return;
      if (w is BackdropFilter) blurs++;
      if (w is RawImage) pictures++;
      final name = _names.putIfAbsent(w.runtimeType, () => _screenName(w.runtimeType.toString()));
      if (name != null && !screens.contains(name)) screens.add(name);
      e.debugVisitOnstageChildren(visit);
    }

    try {
      final root = WidgetsBinding.instance.rootElement;
      if (root != null) visit(root);
    } catch (_) {}
    walk.stop();
    final shown = screens.take(10).join(', ');
    _lastScreens = shown;

    final cache = PaintingBinding.instance.imageCache;
    final c = PerfContext(
      place: _safeWhere(),
      onScreen: screens.take(10).toList(),
      elements: elements,
      blurs: blurs,
      pictures: pictures,
      walkMs: walk.elapsedMicroseconds / 1000,
      moves: _moves,
      wheel: _wheel,
      clicks: _clicks,
      keys: _keys,
      frameMs: _frames == 0 ? null : _total / _frames,
      worstFrameMs: _frames == 0 ? null : _worst,
      buildMs: _frames == 0 ? null : _build / _frames,
      rasterMs: _frames == 0 ? null : _raster / _frames,
      slowFrames: _slow,
      pictureCacheMb: cache.currentSizeBytes / (1024 * 1024),
      livePictures: cache.liveImageCount,
      requests: _requests,
      receivedKb: (_bytes / 1024).round(),
      slowestRequest: _slowest,
      biggestRequest: _biggest,
      stall: _stall,
    );
    _reset();
    return c;
  }

  // Screens, dialogs, pickers and panels by their widget's name (the app's own and Flutter's menus and sheets),
  // not every small widget.
  static const _endings = [
    'Screen',
    'View',
    'Picker',
    'Dialog',
    'Sheet',
    'Search',
    'Settings',
    'Page',
    'Panel',
    'Menu',
    'Player',
    'Framer',
    'Popup',
  ];
  static const _flutters = {
    'ListView',
    'GridView',
    'PageView',
    'ScrollView',
    'CustomScrollView',
    'SingleChildScrollView',
    'NestedScrollView',
    'TabBarView',
    'ReorderableListView',
    'TwoDimensionalScrollView',
    'Dialog',
    'AlertDialog',
    'SimpleDialog',
    'BottomSheet',
    'AnimatedSwitcherView',
    'SliverView',
    'View',
    'RawView',
    'RawGestureDetectorView',
  };

  // Each widget type's screen name (null for most). There are thousands of widgets on screen but far fewer types, and
  // a type's name never changes.
  static final _names = <Type, String?>{};

  static String? _screenName(String type) {
    final generic = type.indexOf('<');
    final name = (generic < 0 ? type : type.substring(0, generic)).replaceFirst(RegExp('^_+'), '');
    if (name.isEmpty || _flutters.contains(name)) return null;
    for (final end in _endings) {
      if (name.endsWith(end) && name.length > end.length) return name;
    }
    return null;
  }
}
