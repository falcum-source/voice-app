part of 'com_view.dart';

/// Turns streamer mode on or off: on the Play page, so it can be on before a match, and beside the room itself.
class _StreamerSwitch extends StatelessWidget {
  const _StreamerSwitch(this.state);
  final AppState state;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: state.streamerMode,
    builder: (context, on, _) => Semantics(
      toggled: on,
      child: Tooltip(
        message: context.l10n.comStreamerHint,
        child: TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: on ? accent : mutedText),
          icon: Icon(on ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 17),
          label: Text(
            on ? context.l10n.comStreamerOn : context.l10n.comStreamer,
            style: const TextStyle(fontSize: 13),
          ),
          onPressed: () {
            state.setStreamerMode(!on);
            // Nothing else changes on the Play page, so say what it does.
            if (!on) showMessage(context, context.l10n.comStreamerHint);
          },
        ),
      ),
    ),
  );
}

/// A Critical Ops room's name or password. In streamer mode it's covered, so viewers can't join the game: the eye
/// shows it for a moment, and copying works without showing it.
class _RoomDetail extends StatefulWidget {
  const _RoomDetail(this.state, this.value, this.text, {this.password = false, this.canCopy = true, this.style});
  final AppState state;
  final String value;

  /// The line around the value, or around the dots that cover it.
  final String Function(String value) text;
  final bool password, canCopy;
  final TextStyle? style;

  /// Always as many, so they don't give away how long it is.
  static const dots = '••••••••';
  static const peek = Duration(seconds: 10);

  @override
  State<_RoomDetail> createState() => _RoomDetailState();
}

class _RoomDetailState extends State<_RoomDetail> {
  bool peeking = false;
  Timer? _cover;

  @override
  void initState() {
    super.initState();
    widget.state.streamerMode.addListener(_modeChanged);
  }

  @override
  void didUpdateWidget(_RoomDetail old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      old.state.streamerMode.removeListener(_modeChanged);
      widget.state.streamerMode.addListener(_modeChanged);
    }
    // Another room starts covered.
    if (old.value != widget.value) _stopPeeking();
  }

  @override
  void dispose() {
    widget.state.streamerMode.removeListener(_modeChanged);
    _cover?.cancel();
    super.dispose();
  }

  void _stopPeeking() {
    _cover?.cancel();
    peeking = false;
  }

  void _modeChanged() => setState(_stopPeeking);

  void _togglePeek() => setState(() {
    final show = !peeking;
    _stopPeeking();
    if (!show) return;
    peeking = true;
    _cover = Timer(_RoomDetail.peek, () => setState(_stopPeeking));
  });

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final streamer = widget.state.streamerMode.value;
    final password = widget.password;
    return Row(
      children: [
        Expanded(
          child: streamer && !peeking
              ? Text(
                  widget.text(_RoomDetail.dots),
                  semanticsLabel: widget.text(s.comStreamerCovered),
                  style: widget.style,
                )
              : SelectableText(widget.text(widget.value), style: widget.style),
        ),
        if (streamer)
          IconButton(
            tooltip: peeking
                ? (password ? s.hidePassword : s.comHideRoom)
                : (password ? s.showPassword : s.comShowRoom),
            icon: Icon(peeking ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
            onPressed: _togglePeek,
          ),
        if (widget.canCopy)
          IconButton(
            tooltip: password ? s.comCopyPass : s.comCopyRoom,
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: widget.value));
              if (context.mounted) showMessage(context, password ? s.comPassCopied : s.comRoomCopied);
            },
          ),
      ],
    );
  }
}
