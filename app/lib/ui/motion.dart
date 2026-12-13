import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Use the same path in both directions so an interrupted entrance can
/// reverse from its current position. CurveTween needs no status listener.
const surfaceCurve = Cubic(.2, .7, .25, 1);

AnimationStyle popupMotion(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 170),
        curve: Curves.easeOutQuad,
        reverseCurve: Curves.easeInQuad,
      );

AnimationStyle sheetMotion(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 180),
        curve: surfaceCurve,
        reverseCurve: Curves.easeInQuad,
      );

/// Animate paint only. The dialog keeps its final dimensions and hit testing
/// follows the transform. Material dialogs already supply their own fade.
Widget surfaceMotion(
  Animation<double> animation,
  Widget child, {
  double rise = 10,
  Alignment alignment = Alignment.center,
  bool fade = true,
}) {
  final panel = MatrixTransition(
    animation: animation.drive(CurveTween(curve: surfaceCurve)),
    alignment: alignment,
    onTransform: (progress) {
      final remaining = 1 - progress;
      final scale = 1 - .035 * remaining;
      return Matrix4.translationValues(0, rise * remaining, 0)..scaleByDouble(scale, scale, 1, 1);
    },
    child: child,
  );
  if (!fade) return panel;
  return FadeTransition(
    opacity: animation.drive(CurveTween(curve: const Interval(0, .8, curve: Curves.easeOut))),
    child: panel,
  );
}

/// One entrance per mounted panel. Keep its child mounted during updates.
/// In a channel only the incoming timeline gets this effect. No outgoing
/// history, composer, focus node or video controller is kept for a crossfade.
class PanelEntrance extends StatelessWidget {
  const PanelEntrance({super.key, required this.child, this.history = false});
  final Widget child;
  final bool history;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      duration: still ? Duration.zero : const Duration(milliseconds: 150),
      curve: surfaceCurve,
      tween: Tween(begin: still ? 1.0 : 0.0, end: 1.0),
      child: child,
      builder: (context, progress, child) {
        final t = still ? 1.0 : progress;
        if (history) return Opacity(opacity: .72 + .28 * t, child: child);
        return Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: Opacity(opacity: t, child: child),
        );
      },
    );
  }
}

/// Fast cache hits shouldn't flash a spinner for a frame.
class ChannelLoading extends StatefulWidget {
  const ChannelLoading({super.key});

  @override
  State<ChannelLoading> createState() => _ChannelLoadingState();
}

class _ChannelLoadingState extends State<ChannelLoading> {
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 140), () => setState(() => _delay = null));
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _delay == null ? const Center(child: CircularProgressIndicator()) : const SizedBox.shrink();
}

/// Only show persistent interruptions. This overlay never moves the composer.
class ReconnectNotice extends StatefulWidget {
  const ReconnectNotice({super.key});

  @override
  State<ReconnectNotice> createState() => _ReconnectNoticeState();
}

class _ReconnectNoticeState extends State<ReconnectNotice> {
  late final Timer _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 500), () => setState(() {}));
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _delay.isActive
      ? const SizedBox.shrink()
      : Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            liveRegion: true,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Color(0xEC25272B), borderRadius: BorderRadius.all(Radius.circular(12))),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('Reconnecting…', style: TextStyle(fontSize: 13, color: Colors.white)),
              ),
            ),
          ),
        );
}
