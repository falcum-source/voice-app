import 'package:material_ui/material_ui.dart';

import '../stream_alerts.dart';
import '../stream_overlay.dart';
import 'server_settings.dart' show pickColor;
import 'theme.dart';

class SourceColours extends StatelessWidget {
  const SourceColours({super.key, this.chat = false, this.kind});
  final bool chat;
  final AlertKind? kind;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: StreamAlerts.instance, builder: (context, _) => _controls(context));

  Widget _controls(BuildContext context) {
    final alerts = StreamAlerts.instance.profile(kind);
    final parts = chat
        ? [StreamColour.chatName, StreamColour.chatText, StreamColour.chatBackground]
        : [
            StreamColour.color,
            StreamColour.title,
            if (alerts.style != 'Minimal') StreamColour.message,
            if (alerts.style != 'Classic') StreamColour.background,
            if (alerts.style == 'Neon') StreamColour.border,
          ];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final part in parts)
          ActionChip(
            avatar: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(alerts.colour(part)),
                border: Border.all(color: Colors.white30),
              ),
              child: const SizedBox.square(dimension: 20),
            ),
            label: Text(part.label),
            onPressed: () async {
              final rgb = await pickColor(context, alerts.colour(part) & 0xFFFFFF);
              if (rgb != null) await alerts.setColour(part, rgb);
            },
          ),
        TextButton(
          onPressed: () async {
            for (final part in StreamColour.values) {
              if (part.name.startsWith('chat') == chat) await alerts.setColour(part, null);
            }
          },
          child: const Text('Reset colours'),
        ),
      ],
    );
  }
}

class SourcePosition extends StatelessWidget {
  const SourcePosition(this.item, {super.key, this.kind, this.scene});
  final StreamOverlay? scene;
  StreamOverlay get overlay => scene ?? StreamOverlay.instance;
  final AlertKind? kind;
  final OverlayItem item;
  static const labels = [
    'Top left',
    'Top centre',
    'Top right',
    'Middle left',
    'Centre',
    'Middle right',
    'Bottom left',
    'Bottom centre',
    'Bottom right',
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([overlay, StreamAlerts.instance]),
    builder: (context, _) => Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Position'),
              if (kind != null)
                TextButton(
                  onPressed: StreamAlerts.instance.profile(kind).position == null
                      ? null
                      : () => StreamAlerts.instance.profile(kind).setPosition(null),
                  child: const Text('Use layout'),
                ),
            ],
          ),
        ),
        Column(
          children: [
            for (var row = 0; row < 3; row++) Row(children: [for (var col = 0; col < 3; col++) _target(row * 3 + col)]),
          ],
        ),
      ],
    ),
  );

  Widget _target(int index) {
    final (x, y) = item.placement(index, canvasAspect: overlay.aspect);
    final anchor = StreamAlerts.instance.profile(kind).position;
    final selected = anchor != null ? anchor == index : (x - item.x).abs() < .001 && (y - item.y).abs() < .001;
    return IconButton(
      tooltip: labels[index],
      isSelected: selected,
      icon: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? accent : mutedText,
        size: 20,
      ),
      onPressed: () {
        if (kind != null) {
          StreamAlerts.instance.profile(kind).setPosition(index);
          return;
        }
        item.x = x;
        item.y = y;
        overlay.save();
      },
    );
  }
}
