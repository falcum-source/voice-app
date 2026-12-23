// Swiping in and out of chats on a phone from anywhere on the screen, not just from its very edge.

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

bool get _touch => defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;

/// A page (a chat, the members) that slides in from the right on a phone and goes back with a swipe to the right
/// that starts anywhere on it. Elsewhere it's an ordinary page.
class SwipeBackRoute<T> extends PhonePageRoute<T> {
  SwipeBackRoute({required super.builder});

  CurvedAnimation? _slide;

  /// The navigator, from the finger going down until the page has settled: it ignores every touch until it's told.
  NavigatorState? _swiping;

  void _swipeOver() {
    final nav = _swiping;
    _swiping = null;
    if (nav != null && nav.mounted) nav.didStopUserGesture();
  }

  @override
  void dispose() {
    // Taken away in the middle of a swipe (the window made wide, the chat gone): nothing in the app could be tapped
    // any more. After the frame, as the navigator can be in the middle of building.
    if (_swiping != null) WidgetsBinding.instance.addPostFrameCallback((_) => _swipeOver());
    _slide?.dispose();
    super.dispose();
  }

  @override
  Duration get transitionDuration => _touch ? const Duration(milliseconds: 265) : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _touch ? const Duration(milliseconds: 220) : super.reverseTransitionDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!_touch) return super.buildTransitions(context, animation, secondaryAnimation, child);
    // Follows the finger as it is while swiping; eased when it opens or closes by itself.
    final dragging = navigator?.userGestureInProgress ?? false;
    final still = !dragging && MediaQuery.disableAnimationsOf(context);
    _slide ??= CurvedAnimation(parent: animation, curve: surfaceCurve, reverseCurve: Curves.easeInCubic);
    final moving = dragging ? animation : (still ? kAlwaysCompleteAnimation : _slide!);
    final page = SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(moving),
      // The shadow along its edge is only seen while it moves. In the solid look an open page covers all of it, and
      // it would be drawn under the page again every frame. In glass it shows through the page and darkens it: it stays.
      child: DecoratedBox(
        decoration: !Appearance.instance.glassy && animation.isCompleted
            ? const BoxDecoration()
            : const BoxDecoration(boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 16)]),
        child: _SwipeBackDetector(route: this, child: child),
      ),
    );
    if (!Appearance.instance.glassy) return page;
    // With the glass look the page is see-through: the page under it would show through it as it slides. So the
    // page under it is covered by the app's own background as this one comes in, and only clears near the end as you
    // swipe it away (it stays mostly hidden for the first half of the swipe, so it doesn't look cheap). Under a finger,
    // which can hold it halfway, what is still to be seen of that page is blurred too. A page that opens or closes by
    // itself covers it in a moment: blurring as well there had the graphics chip draw the whole screen some four times
    // over for each frame, the first ones of a movement that's to start at once.
    final cover = animation.drive(CurveTween(curve: const Interval(0, .55, curve: Curves.easeOut)));
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                // Fully in: the page under it isn't drawn any more, so the app's own background, just like this one,
                // is right behind. On the website that one can be taller (the bar that offers the apps).
                if (!kIsWeb && animation.isCompleted) return const SizedBox.shrink();
                final shown = still ? 1.0 : cover.value;
                if (shown <= .001) return const SizedBox.shrink();
                final background = Opacity(opacity: shown, child: const AppBackground(grain: false, child: SizedBox.expand()));
                // The background covers it all: no blur needed (and none to pay for).
                if (shown >= .999) return background;
                // (A swipe let go is still one until the page is in its place, so it's blurred until then.)
                if (!(navigator?.userGestureInProgress ?? false)) return background;
                final sigma = 18 * Curves.easeOut.transform(animation.value.clamp(0, 1).toDouble());
                return ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                    child: Opacity(opacity: shown, child: background),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned.fill(child: page),
      ],
    );
  }

  bool get _canSwipe => isCurrent && !(navigator?.userGestureInProgress ?? true) && !(controller?.isAnimating ?? true);

  void _dragStart() => (_swiping = navigator!).didStartUserGesture();

  /// [delta]: how far the finger moved, as a share of the screen's width (right is positive).
  void _dragUpdate(double delta) => controller!.value -= delta;

  /// [velocity]: screen widths a second (right is positive). Goes back on a flick to the right, or once dragged
  /// over 40% of the way.
  void _dragEnd(double velocity) {
    final nav = navigator, anim = controller;
    if (nav == null || anim == null || _swiping == null) return; // the page is gone already
    const curve = Motion.enter;
    // Closed, or covered by another page, meanwhile: that one isn't to be closed instead.
    final back = isCurrent ? (velocity.abs() >= 1 ? velocity > 0 : anim.value < .6) : !isActive;
    if (back) {
      if (isCurrent) nav.pop();
      if (anim.isAnimating) {
        anim.animateBack(0, duration: Duration(milliseconds: (300 * anim.value).round().clamp(60, 300)), curve: curve);
      }
    } else {
      anim.animateTo(1, duration: Duration(milliseconds: (300 * (1 - anim.value)).round().clamp(60, 300)), curve: curve);
    }
    if (anim.isAnimating) {
      late AnimationStatusListener done;
      done = (_) {
        _swipeOver();
        anim.removeStatusListener(done);
      };
      anim.addStatusListener(done);
    } else {
      _swipeOver();
    }
  }
}

class _SwipeBackDetector extends StatefulWidget {
  const _SwipeBackDetector({required this.route, required this.child});
  final SwipeBackRoute<dynamic> route;
  final Widget child;

  @override
  State<_SwipeBackDetector> createState() => _SwipeBackDetectorState();
}

class _SwipeBackDetectorState extends State<_SwipeBackDetector> {
  bool dragging = false;

  void _end(double velocity) {
    if (!dragging) return;
    dragging = false;
    widget.route._dragEnd(velocity);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // Anything inside that scrolls or drags sideways itself (a seek bar, a row of pictures) still gets its own drags.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) {
        if (!widget.route._canSwipe) return;
        dragging = true;
        widget.route._dragStart();
      },
      onHorizontalDragUpdate: (d) {
        if (dragging) widget.route._dragUpdate((d.primaryDelta ?? 0) / width);
      },
      onHorizontalDragEnd: (d) => _end(d.velocity.pixelsPerSecond.dx / width),
      onHorizontalDragCancel: () => _end(0),
      child: widget.child,
    );
  }
}

/// Wide enough for the PC layout (home_screen.dart's breakpoint): a chat, the members and the call show beside the
/// lists there, not as pages of their own.
const wideLayoutWidth = 820.0;

/// A page only the phone layout opens (a chat, the members, Friends, the call), which the PC layout shows in its main
/// area instead. A Windows window made narrow uses the phone layout; made wide again, such pages close by themselves
/// (without closing their chat, which then shows beside the lists), or they'd stay over the PC layout with the same
/// chat open twice. [onWide] runs as the page closes that way (e.g. to show the call in the main area).
class PhonePageRoute<T> extends MaterialPageRoute<T> {
  PhonePageRoute({required super.builder, this.onWide});
  final VoidCallback? onWide;
  bool _closingForWide = false;

  bool _arrived = false;
  Timer? _resting;

  @override
  void install() {
    super.install();
    // (Not [animation]: where Flutter looks for heroes, that one says the page is there already in its first frame.)
    controller!
      ..addListener(_stepped)
      ..addStatusListener((_) => _stepped());
  }

  /// Every step of its slide, by itself or under a finger.
  void _stepped() {
    final status = controller!.status;
    if (status.isCompleted) _arrived = true;
    _resting?.cancel();
    _resting = status.isAnimating && (navigator?.userGestureInProgress ?? false)
        ? Timer(const Duration(milliseconds: 200), () => phonePages._set(this, false))
        : null;
    phonePages._set(this, status.isAnimating);
  }

  @override
  void dispose() {
    _resting?.cancel();
    phonePages._pages.remove(this);
    phonePages._set(this, false); // taken away in the middle of its slide
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final page = super.buildContent(context);
    if (!_closingForWide && MediaQuery.sizeOf(context).width >= wideLayoutWidth) {
      _closingForWide = true;
      // After the frame: not in the middle of building, and the page may be under another one (Settings).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = navigator;
        if (nav == null || !isActive) return;
        onWide?.call();
        nav.removeRoute(this);
      });
    }
    return page;
  }
}

/// Whether one of the phone layout's pages ([PhonePageRoute]) is on the move: sliding in or away by itself, or under a
/// finger (one that holds it still doesn't move it). A frame that takes long shows as a jump then, so what is a lot of
/// work and can wait does: listen to it, and look at [moving] before doing it.
final phonePages = PhonePages._();

class PhonePages extends ChangeNotifier {
  PhonePages._();
  final _on = <PhonePageRoute<dynamic>>{};

  bool get moving => _moving;
  bool _moving = false;

  /// There is one that slides (in the glass look some just appear), whether it moves now or not.
  bool get open => _pages.isNotEmpty;
  final _pages = <PhonePageRoute<dynamic>>{};

  /// One of them is sliding in, over what is there.
  bool get covering => _on.any((page) => !page._arrived && page.isActive);

  void _set(PhonePageRoute<dynamic> page, bool moves) {
    if (!(moves ? _on.add(page) : _on.remove(page))) return;
    if (moves) {
      _pages.add(page);
      if (_moving) return;
      _moving = true;
      notifyListeners();
      return;
    }
    // Said after the frame that shows the page in its place, so what waited for it doesn't hold up that one.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_on.isNotEmpty || !_moving) return;
        _moving = false;
        notifyListeners();
      })
      ..ensureVisualUpdate();
  }
}

/// Around a list in one of the phone layout's pages. The rows past the edge of the screen, which a list makes ahead,
/// wait here until the page has slid in: what you wait for after a tap is only what there is to see. A finger that
/// scrolls before that finds every row all the same, as a list always makes one before it comes into sight.
class RowsAhead extends StatefulWidget {
  const RowsAhead({super.key, required this.builder});

  /// A list of [children]: those on screen stay as they are when the others are made.
  RowsAhead.list({super.key, EdgeInsetsGeometry? padding, required List<Widget> children})
    : builder = ((_, ahead) => ListView(padding: padding, scrollCacheExtent: ahead, children: children));

  /// `ahead`: for the list's `scrollCacheExtent`.
  final Widget Function(BuildContext context, ScrollCacheExtent? ahead) builder;

  @override
  State<RowsAhead> createState() => _RowsAheadState();
}

class _RowsAheadState extends State<RowsAhead> {
  // Where a page only appears (with the glass look some do, and without animations) they come in its second frame.
  // (Not with a screen reader, which can go on past the edge at once.)
  late bool _wait = (phonePages.moving || _phone) && !(_media?.accessibleNavigation ?? false);

  MediaQueryData? get _media => context.getInheritedWidgetOfExactType<MediaQuery>()?.data;
  bool get _phone => _touch && (_media?.size.width ?? wideLayoutWidth) < wideLayoutWidth;

  @override
  void initState() {
    super.initState();
    if (!_wait) return;
    phonePages.addListener(_stands);
    if (!phonePages.moving) WidgetsBinding.instance.addPostFrameCallback((_) => _stands());
  }

  void _stands() {
    if (!mounted || !_wait || phonePages.moving) return;
    phonePages.removeListener(_stands);
    setState(() => _wait = false);
  }

  @override
  void dispose() {
    phonePages.removeListener(_stands);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _wait ? const ScrollCacheExtent.pixels(0) : null);
}

/// The chat last closed on a phone, so a swipe to the left on the list opens it again (as swiping right closed it).
void Function(BuildContext context)? _reopen;
bool Function()? _reopenable;

/// Remembers the chat just opened on a phone: [open] opens it again, while [stillThere] says it's still in the list
/// on screen (the same server, or Home for a DM).
void rememberChat(void Function(BuildContext context) open, bool Function() stillThere) {
  _reopen = open;
  _reopenable = stillThere;
}

/// Around the phone's list of channels or DMs: a swipe to the left opens the chat you last left.
/// [marked] opens the chat the list shows as the one you're in (e.g. a server's last channel, kept from an earlier
/// visit or app start) and says whether there was one; without one, the chat last opened in this app run is opened.
class SwipeIntoChat extends StatefulWidget {
  const SwipeIntoChat({super.key, this.marked, required this.child});
  final bool Function(BuildContext context)? marked;
  final Widget child;

  @override
  State<SwipeIntoChat> createState() => _SwipeIntoChatState();
}

class _SwipeIntoChatState extends State<SwipeIntoChat> {
  double moved = 0;

  @override
  Widget build(BuildContext context) {
    if (!_touch) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => moved = 0,
      onHorizontalDragUpdate: (d) => moved += d.primaryDelta ?? 0,
      onHorizontalDragEnd: (d) {
        final width = MediaQuery.sizeOf(context).width;
        final flick = d.velocity.pixelsPerSecond.dx < -400;
        if (!flick && moved >= -width * .25) return;
        if (widget.marked?.call(context) ?? false) return;
        if (_reopen != null && (_reopenable?.call() ?? false)) _reopen!(context);
      },
      child: widget.child,
    );
  }
}
