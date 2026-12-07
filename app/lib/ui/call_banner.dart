// "… is calling": shown on top of every screen while someone calls you in a DM or group chat, with Answer and Decline.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'theme.dart';

class IncomingCallBanner extends StatelessWidget {
  const IncomingCallBanner(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      if (!state.signedIn || state.incomingCalls.isEmpty) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.topCenter,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [for (final call in state.incomingCalls) _CallCard(state, call)],
            ),
          ),
        ),
      );
    },
  );
}

class _CallCard extends StatelessWidget {
  const _CallCard(this.state, this.call);
  final AppState state;
  final IncomingCall call;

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
                Avatar(call.fromName, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${shownName(call.fromName)} is calling…',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      Text(
                        call.isGroup ? call.title : 'Direct call',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: mutedText, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _RoundAction(
                  icon: Icons.call_end,
                  color: danger,
                  label: 'Decline',
                  onTap: () => state.declineCall(call),
                ),
                const SizedBox(width: 8),
                _RoundAction(
                  icon: Icons.call,
                  color: speakingGreen,
                  iconColor: Colors.black,
                  label: 'Answer',
                  onTap: () => state.answerCall(call).then((_) {
                    if (context.mounted && state.voice.error != null) showError(context, state.voice.error!);
                  }),
                ),
              ],
            ),
          ),
        ),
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
