part of 'com_view.dart';

/// The server owns the deadlines, ballot and outcome. This clock only displays
/// the remaining time and stops late taps if connectivity drops.
class _ReadyScreen extends StatefulWidget {
  const _ReadyScreen(this.offer, this.busy, this.error, this.act, {super.key});
  final ComOffer offer;
  final bool busy;
  final String? error;
  final void Function(String action, String? vote) act;
  @override
  State<_ReadyScreen> createState() => _ReadyScreenState();
}

class _ReadyScreenState extends State<_ReadyScreen> {
  late DateTime end;
  late final VisibleTimer clock;

  @override
  void initState() {
    super.initState();
    end = DateTime.now().add(Duration(seconds: widget.offer.seconds));
    clock = VisibleTimer(windowShown, const Duration(seconds: 1), () => setState(() {}));
  }

  @override
  void didUpdateWidget(_ReadyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.offer != oldWidget.offer) end = DateTime.now().add(Duration(seconds: widget.offer.seconds));
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final offer = widget.offer;
    final voting = offer.voting;
    final seconds = math.max(0, (end.difference(DateTime.now()).inMilliseconds / 1000).ceil());
    final disabled = widget.busy || seconds == 0;
    final tone = seconds <= 5 ? danger : accent;
    final count = voting
        ? s.comVoted('${offer.count}', '${offer.total}')
        : s.comAccepted('${offer.count}', '${offer.total}');
    return LayoutBuilder(
      builder: (_, space) {
        final wide = space.maxWidth >= 740;
        final size = wide ? 108.0 : 78.0;
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 28 : 14),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: voting ? 1020 : 580),
              child: MotionIn(
                child: Container(
                  padding: EdgeInsets.all(wide ? 34 : 18),
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -.85),
                      radius: 1.15,
                      colors: [Color.alphaBlend(accent.withValues(alpha: .115), panelColor), surfaceColor],
                    ),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: accent.withValues(alpha: .4)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: size,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: (seconds / (voting ? 15 : 20)).clamp(0, 1),
                              color: tone,
                              strokeCap: StrokeCap.round,
                              strokeWidth: 5,
                              backgroundColor: lineColor,
                            ),
                            Center(
                              child: Text(
                                '$seconds',
                                style: TextStyle(
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  fontSize: wide ? 40 : 30,
                                  color: tone,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: wide ? 24 : 16),
                      Text(
                        offer.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        voting ? s.comPickMap : s.comFound,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: wide ? 36 : 24, height: 1.2, fontWeight: FontWeight.w900),
                      ),
                      SizedBox(height: wide ? 24 : 14),
                      Semantics(
                        liveRegion: true,
                        label: count,
                        child: ExcludeSemantics(
                          child: Column(
                            children: [
                              Wrap(
                                spacing: wide ? 7 : 4,
                                runSpacing: 4,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (int i = 0; i < offer.total; i++)
                                    AnimatedContainer(
                                      duration: Motion.time(context, 220),
                                      curve: Motion.resize,
                                      width: wide ? 31 : 18,
                                      height: wide ? 7 : 5,
                                      decoration: BoxDecoration(
                                        color: i < offer.count ? accent : Colors.white24,
                                        borderRadius: BorderRadius.circular(9),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              Text(count, style: const TextStyle(fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(height: wide ? 28 : 14),
                      if (voting) ...[
                        Flex(
                          direction: wide ? Axis.horizontal : Axis.vertical,
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: wide ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
                          children: [
                            for (final (index, m) in offer.maps.indexed) ...[
                              if (index != 0) const SizedBox(width: 14, height: 9),
                              if (wide)
                                Expanded(
                                  child: _ComReveal(
                                    index,
                                    _map(m.name, m.votes, wide, disabled),
                                    key: ValueKey(m.name),
                                  ),
                                )
                              else
                                _ComReveal(index, _map(m.name, m.votes, wide, disabled), key: ValueKey(m.name)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(s.comMapHint, textAlign: TextAlign.center, style: _ComViewState._hint),
                      ] else if (offer.ready) ...[
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: Motion.time(context, 260),
                          curve: Motion.resize,
                          child: Icon(Icons.check_circle_rounded, color: accent, size: 38),
                          builder: (_, t, child) =>
                              Transform.scale(scale: .95 + .05 * t + .1 * math.sin(t * math.pi), child: child),
                        ),
                        const SizedBox(height: 10),
                        Text(s.comReadyWait, textAlign: TextAlign.center, style: _ComViewState._hint),
                      ] else ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: Size(0, wide ? 60 : 48),
                              shape: wide
                                  ? const BeveledRectangleBorder(
                                      borderRadius: BorderRadius.only(
                                        topRight: Radius.circular(15),
                                        bottomLeft: Radius.circular(15),
                                      ),
                                    )
                                  : null,
                            ),
                            onPressed: disabled ? null : () => widget.act('acceptMatch', null),
                            icon: const Icon(Icons.check_rounded),
                            label: Text(
                              s.comAcceptMatch,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: disabled ? null : () => widget.act('declineMatch', null),
                          child: Text(s.decline),
                        ),
                        const SizedBox(height: 4),
                        Text(s.comAcceptRule, textAlign: TextAlign.center, style: _ComViewState._hint),
                      ],
                      if (widget.error != null) Text(widget.error!, style: const TextStyle(color: danger)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _map(String name, int votes, bool wide, bool disabled) {
    final chosen = widget.offer.picked == name;
    final tone = chosen ? accent : mutedText;
    final inset = wide ? 12.0 : 9.0;
    final radius = BorderRadius.circular(9 + inset);
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name,
            style: TextStyle(fontSize: wide ? 24 : 18, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.l10n.comMapVotes('$votes'),
          style: TextStyle(color: tone, fontWeight: FontWeight.w600),
        ),
      ],
    );
    return _ComChoice(
      selected: chosen,
      background: panelColor,
      radius: radius,
      onTap: disabled || chosen ? null : () => widget.act('pickMap', name),
      child: Padding(
        padding: EdgeInsets.all(inset),
        child: Flex(
          direction: wide ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          children: [
            _mapPreview(name, width: wide ? double.infinity : 96),
            const SizedBox(height: 16, width: 12),
            if (wide) text else Expanded(child: text),
            const SizedBox(height: 16, width: 8),
            MotionIcon(chosen ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: tone, size: 20),
          ],
        ),
      ),
    );
  }
}

// Keep the full in-game view visible in the ballot and the selected room. A small one is decoded at half its 864x486, a
// quarter of the memory: exactly half stays as sharp up to about 350 pixels, and every size shown shares it.
Widget _mapPreview(String name, {required double width}) => SizedBox(
  width: width,
  child: AspectRatio(
    aspectRatio: 16 / 9,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: ColoredBox(
        color: panelColor,
        child: Builder(
          builder: (context) => Image.asset(
            'assets/com_maps/${name.toLowerCase()}.webp',
            cacheWidth: width * MediaQuery.devicePixelRatioOf(context) <= 350 ? 432 : null,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const Icon(Icons.map_outlined),
          ),
        ),
      ),
    ),
  ),
);
