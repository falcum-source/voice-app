import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../audio_mode.dart';
import '../state.dart';
import 'dialogs.dart';
import 'home_screen.dart' show MembersButton;
import 'theme.dart';

/// The room you're talking in: everyone as a tile that lights up when they speak, and the call controls.
class VoiceView extends StatelessWidget {
  const VoiceView(this.state, {super.key, this.showHeader = true});
  final AppState state;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final voice = state.voice;
    final members = voice.members;
    return Column(
      children: [
        if (showHeader)
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.black26)),
            ),
            child: Row(
              children: [
                const Icon(Icons.volume_up_rounded, color: mutedText),
                const SizedBox(width: 8),
                Text(voice.roomName ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const Spacer(),
                if (state.gameAudio && isPhone) const GameAudioChip(),
                if (state.group != null && voice.groupId == state.group!.id) MembersButton(state),
              ],
            ),
          ),
        if (voice.reconnecting)
          const MaterialBanner(content: Text('Connection dropped. Reconnecting…'), actions: [SizedBox()], leading: Icon(Icons.wifi_off)),
        Expanded(
          child: voice.connecting
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                  builder: (context, size) => GridView.extent(
                    padding: const EdgeInsets.all(16),
                    maxCrossAxisExtent: size.maxWidth < 500 ? size.maxWidth / 2 : 220,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.15,
                    children: [
                      for (final m in members)
                        _MemberTile(
                          name: m.name,
                          speaking: m.speaking,
                          muted: m.muted,
                          blocked: state.isBlocked(m.id),
                          onTap: m.isYou
                              ? null
                              : () => personMenu(
                                  context,
                                  state,
                                  User(m.id, m.name),
                                  server: state.group?.id == state.voice.groupId ? state.group : null,
                                ),
                        ),
                    ],
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _RoundButton(
                icon: voice.micOn && !voice.deafened ? Icons.mic : Icons.mic_off,
                label: voice.micOn && !voice.deafened ? 'Mute' : 'Unmute',
                active: !(voice.micOn && !voice.deafened),
                onTap: voice.toggleMic,
              ),
              const SizedBox(width: 16),
              _RoundButton(
                icon: voice.deafened ? Icons.headset_off : Icons.headset,
                label: voice.deafened ? 'Undeafen' : 'Deafen',
                active: voice.deafened,
                onTap: voice.toggleDeafen,
              ),
              const SizedBox(width: 16),
              _RoundButton(
                icon: Icons.call_end,
                label: 'Leave',
                color: danger,
                // On phones the voice page closes by itself once you've left.
                onTap: voice.leave,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.name, required this.speaking, required this.muted, required this.blocked, this.onTap});
  final String name;
  final bool speaking;
  final bool muted;
  final bool blocked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: speaking ? speakingGreen : Colors.transparent, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Opacity(
                    opacity: blocked ? .35 : 1,
                    child: Avatar(name, size: 64, speaking: speaking),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (blocked) const Text('Blocked', style: TextStyle(color: danger, fontSize: 12)),
                ],
              ),
            ),
            if (muted) const Positioned(right: 10, bottom: 10, child: Icon(Icons.mic_off, size: 18, color: danger)),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap, this.active = false, this.color});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Material(
        color: color ?? (active ? Colors.white : cardColor),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Icon(
              icon,
              size: 26,
              color: color != null
                  ? Colors.white
                  : active
                  ? danger
                  : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// The voice room as its own page on phones.
class VoiceScreen extends StatelessWidget {
  const VoiceScreen(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, state.voice]),
      builder: (context, _) {
        if (!state.voice.connected && !state.voice.connecting) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted && Navigator.canPop(context)) Navigator.pop(context);
          });
        }
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const Icon(Icons.volume_up_rounded, color: mutedText, size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text(state.voice.roomName ?? '', overflow: TextOverflow.ellipsis)),
              ],
            ),
            actions: [if (state.gameAudio && isPhone) const Padding(padding: EdgeInsets.only(right: 8), child: GameAudioChip())],
          ),
          body: SafeArea(top: false, child: VoiceView(state, showHeader: false)),
        );
      },
    );
  }
}

/// The "you're in voice" strip above your name.
class VoiceStatusCard extends StatelessWidget {
  const VoiceStatusCard(this.state, {super.key, this.onOpen});
  final AppState state;
  final VoidCallback? onOpen;

  /// Tapping the card goes to where the call is: its server, or its DM or group chat.
  VoidCallback? get _openCall {
    final voice = state.voice;
    final id = voice.groupId;
    if (id == null) return null;
    if (voice.dmCall) {
      final dm = state.dms.where((d) => d.id == id).firstOrNull;
      return dm == null ? null : () => state.openDmChat(dm);
    }
    return id != state.group?.id ? () => state.openGroup(id) : null;
  }

  @override
  Widget build(BuildContext context) {
    final voice = state.voice;
    final groupName = voice.dmCall ? '' : state.groups.where((g) => g.id == voice.groupId).firstOrNull?.name ?? '';
    final status = voice.connecting
        ? 'Connecting…'
        : voice.reconnecting
        ? 'Reconnecting…'
        : 'Voice connected';
    return Material(
      color: railColor,
      child: InkWell(
        onTap: onOpen ?? _openCall,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Icon(Icons.network_cell, size: 18, color: voice.connecting || voice.reconnecting ? Colors.amber : speakingGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: voice.connecting || voice.reconnecting ? Colors.amber : speakingGreen,
                      ),
                    ),
                    Text(
                      '${voice.roomName ?? ''}${groupName.isEmpty ? '' : ' / $groupName'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: mutedText),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Leave voice',
                onPressed: voice.leave,
                icon: const Icon(Icons.call_end, color: danger),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GameAudioChip extends StatelessWidget {
  const GameAudioChip({super.key});
  @override
  Widget build(BuildContext context) => const Chip(
    avatar: Icon(Icons.sports_esports, size: 16),
    label: Text('Game audio on'),
    visualDensity: VisualDensity.compact,
  );
}
