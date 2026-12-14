// Stand-ins shown while the app, opened signed in, is still loading: grey shapes where the channels, messages and
// servers will be, gently pulsing, so the app is there at once and fills in as things arrive.
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'window_active.dart';

/// Fades its child in and out.
class Pulse extends StatelessWidget {
  const Pulse({super.key, required this.child});
  final Widget child;

  // In and out every 1.8 seconds on a slow clock shared by all of them, not one frame per screen refresh.
  static final _clock = SlowClock(const Duration(milliseconds: 1800));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: whileShown(context, _clock),
    builder: (context, child) {
      final v = _clock.value;
      final t = Curves.easeInOut.transform(v < .5 ? v * 2 : (1 - v) * 2);
      return Opacity(opacity: .35 + .45 * t, child: child);
    },
    child: child,
  );
}

Color get _shape => Colors.white.withValues(alpha: .08);

Widget _bar(double width, {double height = 12}) => Container(
  width: width,
  height: height,
  decoration: BoxDecoration(color: _shape, borderRadius: BorderRadius.circular(height / 2)),
);

Widget _circle(double size) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(color: _shape, shape: BoxShape.circle),
);

/// Where a server's channels and rooms (or your DMs) will be.
class LoadingChannels extends StatelessWidget {
  const LoadingChannels({super.key, this.layout});
  final (int, int)? layout;

  Iterable<double> _widths(List<double> sample, int? count) sync* {
    for (var i = 0; i < (count ?? sample.length); i++) {
      yield sample[i % sample.length];
    }
  }

  @override
  Widget build(BuildContext context) => Pulse(
    child: ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      children: [
        _bar(140, height: 16),
        const SizedBox(height: 26),
        for (final w in _widths(const [110.0, 150.0, 90.0, 130.0], layout?.$1))
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(children: [_bar(14, height: 14), const SizedBox(width: 10), Flexible(child: _bar(w))]),
          ),
        if (layout?.$2 != 0) ...[
          const SizedBox(height: 12),
          _bar(80, height: 10),
          const SizedBox(height: 18),
        ],
        for (final w in _widths(const [120.0, 100.0], layout?.$2))
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(children: [_bar(14, height: 14), const SizedBox(width: 10), Flexible(child: _bar(w))]),
          ),
      ],
    ),
  );
}

/// Where the open chat's messages will be.
class LoadingMessages extends StatelessWidget {
  const LoadingMessages({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: surfaceColor,
    child: Pulse(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        children: [
          _bar(180, height: 18),
          const SizedBox(height: 32),
          for (final (name, lines) in const [
            (90.0, [420.0, 260.0]),
            (120.0, [320.0]),
            (70.0, [380.0, 300.0, 180.0]),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 26),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _circle(40),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _bar(name),
                        // (a bar wider than the space is cut to fit)
                        for (final w in lines) ...[const SizedBox(height: 10), _bar(w)],
                      ],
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

/// Where your servers will be in the list down the left.
class LoadingServers extends StatelessWidget {
  const LoadingServers({super.key});

  @override
  Widget build(BuildContext context) => Pulse(
    child: Column(
      children: [for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(bottom: 8), child: _circle(48))],
    ),
  );
}
