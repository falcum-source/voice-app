// A small note at the bottom while the server restarts for an update (see server_update.dart).
import 'package:material_ui/material_ui.dart';

import '../server_update.dart';

class ServerUpdateBanner extends StatelessWidget {
  const ServerUpdateBanner(this.notice, {super.key});
  final ServerUpdateNotice notice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: notice,
    builder: (context, _) => IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: notice.showing ? const _Pill() : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: scheme.inverseSurface,
        elevation: 4,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onInverseSurface),
              ),
              const SizedBox(width: 10),
              Text('Updating Destinova…', style: TextStyle(color: scheme.onInverseSurface)),
            ],
          ),
        ),
      ),
    );
  }
}
