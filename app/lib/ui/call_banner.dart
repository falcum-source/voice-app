// "… is calling": shown on top of every screen while someone calls you in a DM or group chat, with Answer and Decline.
// Also "Match found", with Accept and Decline, when COM finds you a game while you're elsewhere in the app: until Play
// has opened, or as long as something unsaved keeps it from opening.
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../api.dart';
import '../com.dart' show ComOffer;
import '../state.dart';
import 'theme.dart';

class IncomingCallBanner extends StatefulWidget {
  const IncomingCallBanner(this.state, {super.key});
  final AppState state;

  @override
  State<IncomingCallBanner> createState() => _IncomingCallBannerState();
}

// Keeps a call that stopped ringing on screen until its card has slid back up.
class _IncomingCallBannerState extends State<IncomingCallBanner> {
  final _shown = <IncomingCall>[];
  final _leaving = <String>{};

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    widget.state.removeListener(_sync);
    super.dispose();
  }

  void _sync() {
    final ringing = widget.state.signedIn ? widget.state.incomingCalls : const <IncomingCall>[];
    final ids = {for (final c in ringing) c.chatId};
    final next = <IncomingCall>[];
    for (final c in _shown) {
      if (ids.contains(c.chatId)) {
        next.add(ringing.firstWhere((r) => r.chatId == c.chatId));
        _leaving.remove(c.chatId);
      } else {
        next.add(c);
        _leaving.add(c.chatId);
      }
    }
    for (final c in ringing) {
      if (!_shown.any((s) => s.chatId == c.chatId)) next.add(c);
    }
    if (!mounted) return;
    setState(
      () => _shown
        ..clear()
        ..addAll(next),
    );
  }

  void _gone(String chatId) {
    if (!mounted || !_leaving.contains(chatId)) return;
    setState(() {
      _leaving.remove(chatId);
      _shown.removeWhere((c) => c.chatId == chatId);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final call in _shown)
                _SlideDown(
                  key: ValueKey(call.chatId),
                  leaving: _leaving.contains(call.chatId),
                  onGone: () => _gone(call.chatId),
                  child: _CallCard(widget.state, call, onError: (e) {
                    if (mounted) showError(context, e);
                  }),
                ),
              _FoundMatch(widget.state),
            ],
          ),
        ),
      ),
    );
  }
}

// Slides a call card down from the top of the screen as it starts ringing, and back up when it stops.
class _SlideDown extends StatefulWidget {
  const _SlideDown({super.key, required this.leaving, required this.onGone, required this.child});
  final bool leaving;
  final VoidCallback onGone;
  final Widget child;

  @override
  State<_SlideDown> createState() => _SlideDownState();
}

class _SlideDownState extends State<_SlideDown> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 260),
  );
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.leaving) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onGone());
    } else {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(_SlideDown old) {
    super.didUpdateWidget(old);
    if (widget.leaving && !old.leaving) {
      _controller.reverse().whenCompleteOrCancel(() {
        if (mounted && widget.leaving) widget.onGone();
      });
    } else if (!widget.leaving && old.leaving) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // The card grows in from its bottom edge without clipping, so it comes down from above rather than unrolling.
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _curve,
    builder: (context, child) => Align(
      alignment: Alignment.bottomCenter,
      heightFactor: _curve.value,
      child: Opacity(opacity: _curve.value.clamp(0.0, 1.0), child: child),
    ),
    child: widget.child,
  );
}

class _CallCard extends StatelessWidget {
  const _CallCard(this.state, this.call, {required this.onError});
  final AppState state;
  final IncomingCall call;

  /// Why answering failed: the card itself has gone by then.
  final void Function(Object error) onError;

  @override
  Widget build(BuildContext context) => _Card(
    leading: Avatar(call.fromName, size: 42),
    title: context.l10n.incoming(shownName(call.fromName)),
    detail: call.isGroup ? call.title : context.l10n.directCall,
    actions: [
      _RoundAction(
        icon: Icons.call_end,
        color: danger,
        label: context.l10n.decline,
        onTap: () => state.declineCall(call),
      ),
      _RoundAction(
        icon: Icons.call,
        color: speakingGreen,
        iconColor: Colors.black,
        label: context.l10n.answer,
        onTap: () => state.answerCall(call).then((_) {
          if (state.voice.error case final error?) onError(error);
        }, onError: onError),
      ),
    ],
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.leading, required this.title, required this.detail, required this.actions});
  final Widget leading;
  final String title, detail;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: cardColor,
          elevation: 12,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      Text(
                        detail,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: mutedText, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                for (final action in actions) ...[const SizedBox(width: 8), action],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FoundMatch extends StatefulWidget {
  const _FoundMatch(this.state);
  final AppState state;

  @override
  State<_FoundMatch> createState() => _FoundMatchState();
}

class _FoundMatchState extends State<_FoundMatch> {
  late final _watch = widget.state.comWatch;
  ComOffer? _shown; // stays until its card has slid back up

  @override
  void initState() {
    super.initState();
    _shown = _watch.offer;
    _watch.addListener(_sync);
  }

  @override
  void dispose() {
    _watch.removeListener(_sync);
    super.dispose();
  }

  bool _leaving = false;
  void _sync() {
    final offer = _watch.offer;
    if (offer == null ? _shown == null || _leaving : offer.id == _shown?.id && !_leaving) return;
    setState(() {
      _leaving = offer == null;
      _shown = offer ?? _shown;
    });
  }

  Future<void> _answer(ComOffer offer, {required bool accept}) async {
    final target = _watch.target;
    await _watch.answer(offer, accept: accept);
    // The others still accepting and the vote for the map are in Play.
    if (accept && target != null) widget.state.showFromNotification?.call(target);
  }

  @override
  Widget build(BuildContext context) {
    final offer = _shown;
    if (offer == null) return const SizedBox.shrink();
    return _SlideDown(
      key: ValueKey(offer.id),
      leaving: _leaving,
      onGone: () {
        if (mounted && _leaving) setState(() => _shown = null);
      },
      child: _Card(
        leading: Icon(Icons.sports_esports_rounded, size: 34, color: accent),
        title: context.l10n.comFound,
        detail: offer.label,
        actions: [
          _RoundAction(
            icon: Icons.close_rounded,
            color: danger,
            label: context.l10n.decline,
            onTap: () => _answer(offer, accept: false),
          ),
          _RoundAction(
            icon: Icons.check_rounded,
            color: speakingGreen,
            iconColor: Colors.black,
            label: context.l10n.comAcceptMatch,
            onTap: () => _answer(offer, accept: true),
          ),
        ],
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.color, required this.label, required this.onTap, this.iconColor});
  final IconData icon;
  final Color color;
  final Color? iconColor;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: color,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(dimension: 42, child: Icon(icon, color: iconColor ?? Colors.white, size: 22)),
        ),
      ),
    );
  }
}
