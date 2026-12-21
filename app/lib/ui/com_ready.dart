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
                            for (final m in offer.maps) ...[
                              if (m != offer.maps.first) const SizedBox(width: 14, height: 9),
                              if (wide)
                                Expanded(child: _map(m.name, m.votes, wide, disabled))
                              else
                                _map(m.name, m.votes, wide, disabled),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(s.comMapHint, textAlign: TextAlign.center, style: _ComViewState._hint),
                      ] else if (offer.ready) ...[
                        Icon(Icons.check_circle_rounded, color: accent, size: 38),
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
    final art = switch (name) {
      'Warehouse' => Icons.warehouse_outlined,
      'Impasse' => Icons.alt_route_rounded,
      'Overhaul' => Icons.precision_manufacturing_rounded,
      'Bureau' => Icons.business_rounded,
      'Canals' => Icons.waves_rounded,
      'Castello' => Icons.castle_outlined,
      'Grounded' => Icons.flight_land_rounded,
      'Legacy' => Icons.temple_buddhist_outlined,
      'Plaza' => Icons.location_city_rounded,
      'Port' => Icons.anchor_rounded,
      'Raid' => Icons.radar_rounded,
      'Soar' => Icons.flight_takeoff_rounded,
      'Village' => Icons.holiday_village_outlined,
      _ => Icons.map_outlined,
    };
    final tone = chosen ? accent : mutedText;
    final radius = BorderRadius.circular(16);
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
    return Semantics(
      selected: chosen,
      button: true,
      child: MotionSurface(
        color: chosen ? cardColor : panelColor,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: chosen ? accent : lineColor, width: 1.5),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: disabled || chosen ? null : () => widget.act('pickMap', name),
          child: Padding(
            padding: EdgeInsets.all(wide ? 18 : 12),
            child: Flex(
              direction: wide ? Axis.vertical : Axis.horizontal,
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: tone.withValues(alpha: .1)),
                  child: Padding(
                    padding: EdgeInsets.all(wide ? 16 : 9),
                    child: Icon(art, size: wide ? 46 : 24, color: tone),
                  ),
                ),
                const SizedBox(height: 16, width: 12),
                if (wide) text else Expanded(child: text),
                const SizedBox(height: 16, width: 8),
                Icon(chosen ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: tone, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
