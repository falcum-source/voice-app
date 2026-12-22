part of 'com_view.dart';

class _Directory extends StatefulWidget {
  const _Directory(this.state, this.people, this.invite);
  final AppState state;
  final List<User> people;
  final void Function(User user, bool preview) invite;
  @override
  State<_Directory> createState() => _DirectoryState();
}

class _DirectoryState extends State<_Directory> {
  String filter = '';
  @override
  Widget build(BuildContext context) {
    final found = filter.isEmpty
        ? widget.people
        : widget.people
              .where((p) => p.username.toLowerCase().contains(filter) || p.name.toLowerCase().contains(filter))
              .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          decoration: InputDecoration(hintText: context.l10n.comSearch, prefixIcon: const Icon(Icons.search)),
          onChanged: (value) => setState(() => filter = value.trim().toLowerCase()),
        ),
        const SizedBox(height: 8),
        if (found.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(widget.people.isEmpty ? context.l10n.comFirst : context.l10n.comNone),
          )
        else
          Flexible(
            child: ListView.builder(
              primary: false,
              shrinkWrap: true,
              // Keeps the scroll bar beside the invite icons, not over them.
              padding: const EdgeInsets.only(right: 16),
              itemCount: found.length,
              itemBuilder: (_, i) {
                final p = found[i];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: InkWell(
                    onTap: () => widget.invite(p, true),
                    child: Avatar(p.username, size: 34, status: widget.state.statusOf(p)),
                  ),
                  title: Text(p.username, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Icon(Icons.person_add_alt, color: accent, semanticLabel: context.l10n.comInviteParty),
                  onTap: () => widget.invite(p, false),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _Leaderboard extends StatefulWidget {
  const _Leaderboard(this.api, this.groupId, this.me, this.modes, this.errorText);
  final Api api;
  final String groupId;
  final String? me;
  final List<ComRank> modes;
  final String Function(Object) errorText;
  @override
  State<_Leaderboard> createState() => _LeaderboardState();
}

class _LeaderboardState extends State<_Leaderboard> {
  int mode = 5;
  late Future<List<ComStanding>> rows = widget.api.comLeaderboard(widget.groupId, mode);
  @override
  void didUpdateWidget(_Leaderboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ratingsChanged(oldWidget.modes, widget.modes)) rows = widget.api.comLeaderboard(widget.groupId, mode);
  }

  void _load(int size) => setState(() {
    mode = size;
    rows = widget.api.comLeaderboard(widget.groupId, mode);
  });

  @override
  Widget build(BuildContext context) => SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(context.l10n.comTop, style: _ComViewState._heading)),
                IconButton(
                  tooltip: context.l10n.comRefresh,
                  icon: const Icon(Icons.refresh),
                  onPressed: () => _load(mode),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final q in widget.modes)
                  ChoiceChip(label: Text(q.mode), selected: mode == q.size, onSelected: (_) => _load(q.size)),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
      FutureBuilder<List<ComStanding>>(
        future: rows,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SliverToBoxAdapter(child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) {
            return SliverToBoxAdapter(
              child: Text(widget.errorText(snap.error!), style: const TextStyle(color: danger)),
            );
          }
          if (snap.requireData.isEmpty) {
            return SliverToBoxAdapter(child: Text(context.l10n.comEmptyBoard, style: _ComViewState._hint));
          }
          return SliverList.builder(
            itemCount: snap.requireData.length,
            itemBuilder: (context, index) {
              final p = snap.requireData[index];
              return InkWell(
                onTap: () => openComProfile(context, User(p.id, p.username), mode: mode),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  margin: const EdgeInsets.only(bottom: 5),
                  decoration: BoxDecoration(
                    color: p.id == widget.me ? cardColor : surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: Text(
                          '#${p.place}',
                          style: TextStyle(color: p.place <= 3 ? accent : mutedText, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Avatar(p.username, size: 32),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.username,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Row(
                              children: [
                                ComEmblem.of(p.rank, size: 18),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    p.rank.title,
                                    style: _ComViewState._hint,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              context.l10n.comEloValue('${p.rank.rating}'),
                              style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              context.l10n.comRecord('${p.rank.losses}', '${p.rank.wins}'),
                              style: _ComViewState._hint,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    ],
  );
}

/// Joins or leaves your party's own voice room, and shows who's in it.
class _PartyVoice extends StatelessWidget {
  const _PartyVoice(this.state, this.groupId, this.roomId, {this.size});
  final AppState state;
  final String groupId, roomId;
  final double? size;

  Future<void> _join(BuildContext context) async {
    final name = context.l10n.comPartyVoice;
    if (state.askBeforeJoining && !await confirmJoinVoice(context, state, name)) return;
    if (!context.mounted || state.group?.id != groupId) return;
    await state.joinVoice(VoiceRoom(roomId, name, []), keepChannel: true);
    if (context.mounted && state.voice.error != null) showError(context, state.voice.error!);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    builder: (context, _) {
      final voice = state.voice;
      final here = voice.connected && voice.roomId == roomId;
      final me = state.user;
      final listed = state.group?.rooms.where((r) => r.id == roomId).firstOrNull?.inVoice ?? const <User>[];
      // The server's list can be a moment behind for you.
      final people = [
        if (here && me != null) me,
        for (final p in listed)
          if (p.id != me?.id) p,
      ];
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final p in people.take(5))
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: Tooltip(message: p.username, child: Avatar(p.username, size: 22)),
            ),
          Flexible(
            child: Tooltip(
              message: context.l10n.comPartyVoice,
              child: TextButton.icon(
                icon: Icon(
                  here ? Icons.headset_off_outlined : Icons.headset_mic_outlined,
                  size: size == null ? 18 : 22,
                ),
                label: Text(
                  here ? context.l10n.leaveVoice : context.l10n.joinVoice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: size == null ? null : TextStyle(fontSize: size),
                ),
                onPressed: voice.connecting
                    ? null
                    : here
                    ? voice.leave
                    : () => _join(context),
              ),
            ),
          ),
        ],
      );
    },
  );
}
