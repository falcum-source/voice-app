// A "Guess the rank" channel (kind 'guess'; only Destinova's admins make one): people post a gameplay clip and the
// rank they were, kept hidden. Everyone else plays: watch the clip, pick a rank, lock it in, and see the answer with
// how everyone guessed. 3 points for the exact rank, 1 for one off, and a leaderboard.
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../l10n/language.dart';
import '../chat.dart';
import '../guess.dart';
import '../state.dart';
import 'dialogs.dart' show confirm;
import 'theme.dart';
import 'ticket_pictures.dart';
import 'video_view.dart';

/// Points for a guess, as the server counts them: 3 for the exact rank, 1 for one off.
int guessPoints(int guess, int answer) => guess == answer
    ? 3
    : (guess - answer).abs() == 1
    ? 1
    : 0;

// Tier colours from the lowest rank to the highest (iron, bronze, silver, gold, platinum, diamond, master, spec ops,
// elite); a channel with another number of ranks gets them spread over the same ladder.
const _tiers = [
  Color(0xFF7D8590),
  Color(0xFFC07A45),
  Color(0xFFC9D1DA),
  Color(0xFFF2C14E),
  Color(0xFF3FD0C9),
  Color(0xFF5B9BFF),
  Color(0xFFB074FF),
  Color(0xFFFF5A6E),
  Color(0xFFFFA43A),
];

/// The colour of rank [i] of [count].
Color rankColor(int i, int count) {
  if (count <= 1) return _tiers[3];
  final t = (i.clamp(0, count - 1) / (count - 1)) * (_tiers.length - 1);
  final low = t.floor(), high = math.min(t.ceil(), _tiers.length - 1);
  return Color.lerp(_tiers[low], _tiers[high], t - low)!;
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return '${t.day}/${t.month}/${t.year}';
}

/// The channel's game, in place of its messages.
class GuessView extends StatefulWidget {
  const GuessView(this.state, this.chat, {super.key});
  final AppState state;
  final ChannelChat chat;

  @override
  State<GuessView> createState() => _GuessViewState();
}

class _GuessViewState extends State<GuessView> {
  GuessList? list;
  Object? error;
  bool _loading = false, _again = false;

  /// 'play', 'clips' or 'board'.
  String tab = 'play';

  /// The clip being played (stays on screen after guessing, to see the answer, until "Next clip").
  String? _currentId;

  /// Which clips the Clips tab shows: 'open' (not guessed yet), 'all', or 'mine' (the ones you posted).
  String filter = 'open';

  /// Clips skipped for now in this visit (they come back after the rest).
  final _skipped = <String>[];

  @override
  void initState() {
    super.initState();
    // The server wakes the channel whenever a clip in it changes.
    widget.chat.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.chat.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final fresh = await widget.state.api.guessClips(widget.chat.channelId);
      if (mounted) {
        setState(() {
          list = fresh;
          error = null;
        });
      }
    } catch (e) {
      if (mounted && list == null) setState(() => error = e);
    } finally {
      _loading = false;
      if (_again && mounted) {
        _again = false;
        unawaited(_load());
      }
    }
  }

  /// Clips still to guess: oldest first (so a busy channel is played in order), skipped ones last.
  List<GuessClip> get _toGuess {
    final open = (list?.clips ?? const <GuessClip>[]).where((c) => !c.mine && !c.revealed).toList().reversed.toList();
    // Not List.sort: it mixes up clips that compare the same once there are more than 32.
    return [
      ...open.where((c) => !_skipped.contains(c.id)),
      for (final id in _skipped) ...open.where((c) => c.id == id),
    ];
  }

  GuessClip? get _current {
    final clips = list?.clips ?? const <GuessClip>[];
    final kept = clips.where((c) => c.id == _currentId).firstOrNull;
    if (kept != null) return kept;
    return _toGuess.firstOrNull;
  }

  void _replace(GuessClip clip) {
    final list = this.list;
    if (list == null || !mounted) return;
    setState(() {
      this.list = GuessList(
        [for (final c in list.clips) c.id == clip.id ? clip : c],
        list.board,
        settings: list.settings,
        seenUpTo: list.seenUpTo,
        canPost: list.canPost,
        canManage: list.canManage,
        canSetUp: list.canSetUp,
      );
    });
  }

  Future<void> _guess(GuessClip clip, int rank) async {
    try {
      final answered = await widget.state.api.guessRank(clip.id, rank);
      _currentId = clip.id;
      _replace(answered);
      unawaited(_load()); // the leaderboard
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _next() => setState(() {
    _currentId = null;
  });

  void _skip(GuessClip clip) => setState(() {
    _skipped
      ..remove(clip.id)
      ..add(clip.id);
    _currentId = null;
  });

  Future<void> _post() async {
    final list = this.list;
    if (list == null) return;
    final posted = await showAppDialog<GuessClip>(
      context: context,
      builder: (_) => _PostClipDialog(widget.state.api, widget.chat.channelId, list.settings),
    );
    if (posted != null && mounted) {
      showMessage(
        context,
        posted.feed == 'pending'
            ? 'Clip posted. Others can guess it once the names in the kill feed are removed (about a minute).'
            : 'Clip posted. Others can guess it now.',
      );
      await _load();
      if (mounted) _showMine();
    }
  }

  Future<void> _setUp() async {
    final list = this.list;
    if (list == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _GuessSettingsDialog(widget.state.api, widget.chat.channelId, list.settings),
    );
    if (saved == true) await _load();
  }

  Future<void> _delete(GuessClip clip) async {
    final ok = await confirm(
      context,
      title: 'Delete clip #${clip.number}?',
      message: 'Its video and everyone’s guesses go with it.',
      action: 'Delete',
    );
    if (!ok || !mounted) return;
    try {
      await widget.state.api.deleteGuessClip(clip.id);
      if (_currentId == clip.id) _currentId = null;
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// The Clips tab, showing the clips you posted.
  void _showMine() => setState(() {
    tab = 'clips';
    filter = 'mine';
  });

  Future<void> _open(GuessClip clip) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text('Clip #${clip.number}')),
        body: _ClipScreen(this, clip.id),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final list = this.list;
    if (list == null) {
      return error == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error.toString(), style: const TextStyle(color: mutedText)),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ],
              ),
            );
    }
    final left = _toGuess.length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: 'play',
                        icon: const Icon(Icons.sports_esports_outlined, size: 18),
                        label: Text(left > 0 ? 'Play ($left)' : 'Play'),
                      ),
                      ButtonSegment(
                        value: 'clips',
                        icon: const Icon(Icons.video_library_outlined, size: 18),
                        label: Text('Clips (${list.clips.length})'),
                      ),
                      const ButtonSegment(
                        value: 'board',
                        icon: Icon(Icons.leaderboard_outlined, size: 18),
                        label: Text('Leaderboard'),
                      ),
                    ],
                    selected: {tab},
                    onSelectionChanged: (v) => setState(() => tab = v.first),
                  ),
                ),
              ),
              if (list.canSetUp)
                IconButton(tooltip: 'Ranks and intro', onPressed: _setUp, icon: const Icon(Icons.tune_rounded)),
              if (list.canPost) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _post,
                  icon: const Icon(Icons.upload_rounded, size: 18),
                  label: const Text('Post clip'),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
            child: switch (tab) {
              'clips' => KeyedSubtree(key: const ValueKey('clips'), child: _clips(list)),
              'board' => KeyedSubtree(key: const ValueKey('board'), child: _board(list)),
              _ => KeyedSubtree(key: const ValueKey('play'), child: _play(list)),
            },
          ),
        ),
      ],
    );
  }

  Widget _centered(Widget child) => Center(
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 820), child: child),
  );

  Widget _play(GuessList list) {
    final clip = _current;
    if (clip == null) {
      final mine = list.board.where((s) => s.userId == widget.chat.myId).firstOrNull;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.emoji_events_outlined, size: 56, color: accent),
              const SizedBox(height: 12),
              Text(
                list.clips.isEmpty
                    ? 'No clips yet'
                    : list.clips.every((c) => c.mine)
                    ? 'No clips to guess yet'
                    : 'You’ve guessed every clip',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                list.clips.isEmpty
                    ? 'Post a clip from a ranked match and let everyone guess your rank.'
                    : mine == null
                    ? 'New clips show up here as people post them.'
                    : 'You have ${mine.points} points (${mine.exact} spot on out of ${mine.guesses}).',
                textAlign: TextAlign.center,
                style: const TextStyle(color: mutedText),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (list.canPost)
                    FilledButton.icon(
                      onPressed: _post,
                      icon: const Icon(Icons.upload_rounded, size: 18),
                      label: const Text('Post a clip'),
                    ),
                  if (list.clips.any((c) => c.mine))
                    OutlinedButton.icon(
                      onPressed: _showMine,
                      icon: const Icon(Icons.video_library_outlined, size: 18),
                      label: const Text('Your clips'),
                    ),
                  if (list.board.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => setState(() => tab = 'board'),
                      icon: const Icon(Icons.leaderboard_outlined, size: 18),
                      label: const Text('Leaderboard'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      child: _centered(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (list.settings.intro.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12)),
                  child: SelectableText(list.settings.intro, style: const TextStyle(height: 1.35)),
                ),
              ),
            _GuessCard(
              key: ValueKey('play:${clip.id}'),
              api: widget.state.api,
              clip: clip,
              ranks: list.settings.ranks,
              onGuess: (rank) => _guess(clip, rank),
              onNext: _toGuess.any((c) => c.id != clip.id) ? _next : null,
              onSkip: !clip.revealed && _toGuess.length > 1 ? () => _skip(clip) : null,
              onDelete: clip.mine || list.canManage ? () => _delete(clip) : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _clips(GuessList list) {
    if (list.clips.isEmpty) {
      return const Center(
        child: Text('No clips yet.', style: TextStyle(color: mutedText)),
      );
    }
    // By default only the clips you haven't guessed yet (not your own); your own under "Yours".
    final open = list.clips.where((c) => !c.mine && !c.revealed).toList();
    final yours = list.clips.where((c) => c.mine).toList();
    final shown = switch (filter) {
      'all' => list.clips,
      'mine' => yours,
      _ => open,
    };
    final done = list.clips.length - open.length;
    Widget chip(String id, String label) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(label: Text(label), selected: filter == id, onSelected: (_) => setState(() => filter = id)),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                chip('open', 'Not guessed yet (${open.length})'),
                chip('mine', 'Yours (${yours.length})'),
                chip('all', 'All (${list.clips.length})'),
              ],
            ),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          filter == 'mine' ? 'You haven’t posted a clip yet.' : 'You’ve guessed every clip.',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        if (filter == 'mine' && list.canPost)
                          TextButton(onPressed: _post, child: const Text('Post a clip'))
                        else if (filter != 'mine' && done > 0)
                          TextButton(onPressed: () => setState(() => filter = 'all'), child: Text('See all $done')),
                      ],
                    ),
                  ),
                )
              : _clipGrid(list, shown),
        ),
      ],
    );
  }

  Widget _clipGrid(GuessList list, List<GuessClip> clips) {
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = math.max(1, (box.maxWidth / 300).floor());
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.25,
            ),
            itemCount: clips.length,
            itemBuilder: (context, i) => _ClipTile(
              key: ValueKey('tile:${clips[i].id}'),
              api: widget.state.api,
              clip: clips[i],
              ranks: list.settings.ranks,
              isNew: clips[i].number > list.seenUpTo && !clips[i].mine,
              onTap: () => _open(clips[i]),
            ),
          );
        },
      ),
    );
  }

  Widget _board(GuessList list) {
    if (list.board.isEmpty) {
      return const Center(
        child: Text('Nobody has guessed yet. Be the first!', style: TextStyle(color: mutedText)),
      );
    }
    final top = list.board.first.points;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: list.board.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 10),
            child: Text(
              '3 points for the exact rank, 1 for one off.',
              style: TextStyle(color: mutedText, fontSize: 13),
            ),
          );
        }
        final s = list.board[i - 1];
        final place = i;
        final me = s.userId == widget.chat.myId;
        const medals = [Color(0xFFF2C14E), Color(0xFFC9D1DA), Color(0xFFC07A45)];
        return _centered(
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: me ? accent.withValues(alpha: .14) : cardColor,
              borderRadius: BorderRadius.circular(12),
              border: me ? Border.all(color: accent.withValues(alpha: .6)) : null,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  child: place <= 3
                      ? Icon(Icons.emoji_events, color: medals[place - 1])
                      : Text(
                          '#$place',
                          style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700),
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shownName(s.username) + (me ? ' (you)' : ''),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: top == 0 ? 0 : s.points / top,
                          minHeight: 6,
                          color: place <= 3 ? medals[place - 1] : accent,
                          backgroundColor: Colors.black26,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${s.points} pts', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    Text('${s.exact}/${s.guesses} spot on', style: const TextStyle(color: mutedText, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One clip on a page of its own (from the clips grid): it plays the same way.
class _ClipScreen extends StatefulWidget {
  const _ClipScreen(this.game, this.clipId);
  final _GuessViewState game;
  final String clipId;

  @override
  State<_ClipScreen> createState() => _ClipScreenState();
}

class _ClipScreenState extends State<_ClipScreen> {
  GuessClip? clip;

  @override
  void initState() {
    super.initState();
    clip = widget.game.list?.clips.where((c) => c.id == widget.clipId).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final clip = this.clip;
    final list = widget.game.list;
    if (clip == null || list == null) return const Center(child: Text('That clip is gone.'));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: _GuessCard(
            api: widget.game.widget.state.api,
            clip: clip,
            ranks: list.settings.ranks,
            onGuess: (rank) async {
              try {
                final answered = await widget.game.widget.state.api.guessRank(clip.id, rank);
                widget.game._replace(answered);
                unawaited(widget.game._load());
                if (mounted) setState(() => this.clip = answered);
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
            onDelete: clip.mine || list.canManage
                ? () async {
                    await widget.game._delete(clip);
                    if (context.mounted && widget.game.list?.clips.any((c) => c.id == clip.id) != true) {
                      Navigator.pop(context);
                    }
                  }
                : null,
          ),
        ),
      ),
    );
  }
}

/// The clip, the rank picker, and once guessed: the answer and how everyone guessed.
class _GuessCard extends StatefulWidget {
  const _GuessCard({
    super.key,
    required this.api,
    required this.clip,
    required this.ranks,
    required this.onGuess,
    this.onNext,
    this.onSkip,
    this.onDelete,
  });
  final Api api;
  final GuessClip clip;
  final List<String> ranks;
  final Future<void> Function(int rank) onGuess;
  final VoidCallback? onNext;
  final VoidCallback? onSkip;
  final VoidCallback? onDelete;

  @override
  State<_GuessCard> createState() => _GuessCardState();
}

class _GuessCardState extends State<_GuessCard> {
  int? picked;
  bool sending = false;

  /// You've just locked in your guess: the answer breaks through (an already revealed clip just shows it), and
  /// everyone's guesses come in after it.
  bool _breaking = false;

  Future<void> _lockIn() async {
    final rank = picked;
    if (rank == null || sending) return;
    setState(() {
      sending = true;
      _breaking = !MediaQuery.disableAnimationsOf(context);
    });
    await widget.onGuess(rank);
    if (mounted) setState(() => sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    final video = clip.video;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: accent.withValues(alpha: .2), borderRadius: BorderRadius.circular(8)),
                child: Text(
                  '#${clip.number}',
                  style: TextStyle(color: accent, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  // Who posted it isn't shown: it would give the rank away.
                  clip.mine ? 'Your clip · ${_ago(clip.createdAt)}' : _ago(clip.createdAt),
                  style: const TextStyle(color: mutedText),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Icons.how_to_vote_outlined, size: 16, color: mutedText),
              const SizedBox(width: 4),
              Text('${clip.guesses}', style: const TextStyle(color: mutedText)),
              if (widget.onDelete != null)
                IconButton(
                  tooltip: 'Delete clip',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDelete,
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (video != null)
            LayoutBuilder(
              builder: (context, box) {
                final ratio = video.height == 0 ? 16 / 9 : (video.width / video.height).clamp(.5, 2.4);
                final height = math.min(box.maxWidth / ratio, 380.0);
                return Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ChatVideo.sent(
                      video,
                      api: widget.api,
                      key: ValueKey('guess-video:${video.id}'),
                      tile: Size(height * ratio, height),
                    ),
                  ),
                );
              },
            ),
          if (clip.note.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(clip.note, style: const TextStyle(height: 1.35)),
          ],
          const SizedBox(height: 16),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: clip.revealed ? _reveal(clip) : _picker(),
          ),
        ],
      ),
    );
  }

  Widget _picker() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('What rank was this?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 10),
      _RankLadder(ranks: widget.ranks, picked: picked, onPick: (i) => setState(() => picked = i)),
      const SizedBox(height: 14),
      Row(
        children: [
          if (widget.onSkip != null) TextButton(onPressed: widget.onSkip, child: const Text('Skip for now')),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: picked == null || sending ? null : _lockIn,
                icon: sending
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.lock_outline, size: 18),
                label: Text(picked == null ? 'Pick a rank' : 'Lock in ${widget.ranks[picked!]}'),
              ),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _reveal(GuessClip clip) {
    final answer = clip.rank!;
    final ranks = widget.ranks;
    final name = answer < ranks.length ? ranks[answer] : '?';
    final color = rankColor(answer, ranks.length);
    final mine = clip.myGuess;
    final (title, sub, icon) = mine == null
        ? ('The answer', '${clip.guesses} ${clip.guesses == 1 ? 'guess' : 'guesses'} so far', Icons.visibility_outlined)
        : mine == answer
        ? ('Spot on!', '+3 points', Icons.celebration_outlined)
        : (mine - answer).abs() == 1
        ? (
            'So close!',
            'One off: +1 point. You said ${mine < ranks.length ? ranks[mine] : '?'}.',
            Icons.near_me_outlined,
          )
        : (
            'Not quite',
            'You said ${mine < ranks.length ? ranks[mine] : '?'}: ${(mine - answer).abs()} ranks ${mine > answer ? 'too high' : 'too low'}.',
            Icons.sentiment_neutral_outlined,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RankBreakthrough(
          key: ValueKey('break:${clip.id}'),
          answer: answer,
          ranks: ranks,
          animate: _breaking,
          onDone: () {
            if (mounted && _breaking) setState(() => _breaking = false);
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [color.withValues(alpha: .35), color.withValues(alpha: .08)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withValues(alpha: .7), width: 1.5),
            ),
            child: Row(
              children: [
                // The breakthrough's badge lands here.
                const SizedBox(width: 70, height: 56),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(icon, size: 18),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        clip.mine ? 'You were $name' : 'They were $name',
                        style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w900),
                      ),
                      Text(sub, style: const TextStyle(color: mutedText)),
                      if (clip.checked) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.verified_rounded, size: 14, color: Color(0xFF4CD787)),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                clip.ign == null
                                    ? 'Checked with Critical Ops'
                                    : '${clip.ign} · checked with Critical Ops',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: Color(0xFF4CD787)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text('How everyone guessed', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        // Everyone's guesses come in once the rank has broken through.
        AnimatedOpacity(
          opacity: _breaking ? 0 : 1,
          duration: const Duration(milliseconds: 300),
          child: _breaking
              ? const SizedBox(height: 190)
              : _Spread(ranks: ranks, spread: clip.spread ?? const [], answer: answer, mine: mine),
        ),
        if (widget.onNext != null) ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: widget.onNext,
              icon: const Icon(Icons.skip_next_rounded),
              label: const Text('Next clip'),
            ),
          ),
        ],
      ],
    );
  }
}

/// A rank's badge: a shield in its tier colour with its place on the ladder.
class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.index, required this.count, this.name, this.size = 36});
  final int index;
  final int count;

  /// The rank's name: Critical Ops' ranks (Iron to Elite Ops) show the game's badge, others a numbered shield.
  final String? name;
  final double size;

  static const _badges = {
    'iron': 'iron',
    'bronze': 'bronze',
    'silver': 'silver',
    'gold': 'gold',
    'platinum': 'platinum',
    'diamond': 'diamond',
    'master': 'master',
    'spec ops': 'spec_ops',
    'elite ops': 'elite_ops',
  };

  @override
  Widget build(BuildContext context) {
    final badge = _badges[name?.trim().toLowerCase()];
    if (badge != null) {
      return SizedBox.square(
        dimension: size,
        child: Image.asset(
          'assets/ranks/$badge.png',
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          semanticLabel: name,
        ),
      );
    }
    final color = rankColor(index, count);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.shield, size: size, color: color),
          Icon(Icons.shield_outlined, size: size, color: Colors.black.withValues(alpha: .35)),
          Padding(
            padding: EdgeInsets.only(bottom: size * .08),
            child: Text(
              '${index + 1}',
              style: TextStyle(
                color: Colors.black.withValues(alpha: .75),
                fontWeight: FontWeight.w900,
                fontSize: size * .34,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Every rank to pick from, lowest first, as badges on a coloured ladder.
class _RankLadder extends StatelessWidget {
  const _RankLadder({required this.ranks, required this.picked, required this.onPick});
  final List<String> ranks;
  final int? picked;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        height: 5,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          gradient: LinearGradient(colors: [for (var i = 0; i < ranks.length; i++) rankColor(i, ranks.length)]),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < ranks.length; i++)
            _RankChoice(name: ranks[i], index: i, count: ranks.length, selected: picked == i, onTap: () => onPick(i)),
        ],
      ),
    ],
  );
}

class _RankChoice extends StatelessWidget {
  const _RankChoice({
    required this.name,
    required this.index,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final int index;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = rankColor(index, count);
    return AnimatedScale(
      scale: selected ? 1.06 : 1,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140),
      child: Material(
        color: selected ? color.withValues(alpha: .28) : Colors.black.withValues(alpha: .18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? color : color.withValues(alpha: .25), width: selected ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RankBadge(index: index, count: count, name: name, size: 28),
                const SizedBox(width: 6),
                Text(name, style: TextStyle(fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How everyone guessed: a bar for each rank (growing in), the answer's in its colour, yours marked.
class _Spread extends StatelessWidget {
  const _Spread({required this.ranks, required this.spread, required this.answer, this.mine});
  final List<String> ranks;
  final List<int> spread;
  final int answer;
  final int? mine;

  @override
  Widget build(BuildContext context) {
    final total = spread.fold<int>(0, (a, b) => a + b);
    final most = spread.fold<int>(0, math.max);
    if (total == 0) {
      return const Text('Nobody has guessed yet.', style: TextStyle(color: mutedText));
    }
    // The community's average guess, against the answer.
    var sum = 0;
    for (var i = 0; i < spread.length; i++) {
      sum += i * spread[i];
    }
    final average = sum / total;
    final right = answer < spread.length ? spread[answer] : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 150,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700),
            curve: Curves.easeOutCubic,
            builder: (context, t, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < ranks.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Tooltip(
                        message: '${ranks[i]}: ${i < spread.length ? spread[i] : 0}',
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (i == mine)
                              const Text('you', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                            Text(
                              '${i < spread.length ? spread[i] : 0}',
                              style: const TextStyle(fontSize: 11, color: mutedText),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              height: math.max(3, 100 * t * (most == 0 || i >= spread.length ? 0 : spread[i] / most)),
                              decoration: BoxDecoration(
                                color: i == answer
                                    ? rankColor(i, ranks.length)
                                    : rankColor(i, ranks.length).withValues(alpha: .35),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                                border: i == mine ? Border.all(color: Colors.white, width: 2) : null,
                                boxShadow: i == answer
                                    ? [
                                        BoxShadow(
                                          color: rankColor(i, ranks.length).withValues(alpha: .6),
                                          blurRadius: 10,
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < ranks.length; i++)
              Expanded(
                child: Text(
                  ranks[i],
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: i == answer ? rankColor(i, ranks.length) : mutedText,
                    fontWeight: i == answer ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '${(right * 100 / total).round()}% got it exactly · the average guess was '
          '${ranks[average.round().clamp(0, ranks.length - 1)]}',
          style: const TextStyle(color: mutedText, fontSize: 13),
        ),
      ],
    );
  }
}

/// A clip in the grid: its first frame, and either "Guess" or the answer with how you did.
class _ClipTile extends StatelessWidget {
  const _ClipTile({
    super.key,
    required this.api,
    required this.clip,
    required this.ranks,
    required this.isNew,
    required this.onTap,
  });
  final Api api;
  final GuessClip clip;
  final List<String> ranks;
  final bool isNew;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rank = clip.rank;
    final mine = clip.myGuess;
    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (clip.video != null)
                    IgnorePointer(
                      child: LayoutBuilder(
                        builder: (context, box) => ChatVideo.sent(
                          clip.video!,
                          api: api,
                          key: ValueKey('guess-tile:${clip.id}'),
                          tile: Size(box.maxWidth, box.maxHeight),
                        ),
                      ),
                    ),
                  if (rank == null)
                    // Not guessed yet: the answer stays a mystery.
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
                        child: const Text('? Guess', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    )
                  else
                    Positioned(
                      right: 6,
                      top: 6,
                      child: _RankBadge(
                        index: rank,
                        count: ranks.length,
                        name: rank < ranks.length ? ranks[rank] : null,
                        size: 34,
                      ),
                    ),
                  if (clip.feed != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        color: clip.feed == 'failed' ? danger.withValues(alpha: 0.85) : Colors.black87,
                        child: Text(
                          clip.feed == 'failed'
                              ? 'Couldn’t remove the names. Delete it and post it again.'
                              : 'Removing names from the kill feed…',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  if (isNew)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(6)),
                        child: const Text('New', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Row(
                children: [
                  if (clip.checked)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Tooltip(
                        message: 'Rank checked with Critical Ops',
                        child: Icon(Icons.verified_rounded, size: 16, color: Color(0xFF4CD787)),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      clip.mine ? '#${clip.number} · yours' : '#${clip.number}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (rank != null && mine != null)
                    Text(
                      switch (guessPoints(mine, rank)) {
                        3 => '+3',
                        1 => '+1',
                        _ => '0',
                      },
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: guessPoints(mine, rank) > 0 ? const Color(0xFF4CD787) : mutedText,
                      ),
                    )
                  else
                    Text('${clip.guesses} guesses', style: const TextStyle(color: mutedText, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Post clip": a video, the rank you were (kept hidden), and an optional note (map, side, what to look at).
class _PostClipDialog extends StatefulWidget {
  const _PostClipDialog(this.api, this.channelId, this.settings);
  final Api api;
  final String channelId;
  final GuessSettings settings;

  List<String> get ranks => settings.ranks;

  @override
  State<_PostClipDialog> createState() => _PostClipDialogState();
}

class _PostClipDialogState extends State<_PostClipDialog> {
  final draft = TicketPictureDraft();
  final note = TextEditingController();
  final ign = TextEditingController();
  int? rank;
  bool sending = false;

  /// With the Critical Ops check: the player found for the name typed (null until checked), and whether it's looking.
  GuessPlayer? player;
  bool looking = false;

  @override
  void initState() {
    super.initState();
    draft.addListener(_onlyAClip);
  }

  /// A picture or another video that came with the clip goes again: it isn't shown here, and would only keep the clip
  /// from being posted.
  void _onlyAClip() {
    if (draft.adding) return;
    final old = _replacing;
    final clip =
        draft.added.where((p) => p.video && p != old).firstOrNull ?? draft.added.where((p) => p.video).firstOrNull;
    final rest = draft.added.where((p) => p != clip).toList();
    if (rest.isEmpty) return;
    rest.forEach(draft.removeAdded);
    if (rest.any((p) => p != old)) showMessage(context, context.l10n.addOneClip);
  }

  /// The clip another is being picked for: it goes once there's a new one, and stays when none is picked.
  OutgoingPicture? _replacing;

  Future<void> _replace(OutgoingPicture clip) async {
    _replacing = clip;
    try {
      await draft.pick(context);
    } finally {
      _replacing = null;
    }
  }

  @override
  void dispose() {
    draft.dispose();
    note.dispose();
    ign.dispose();
    super.dispose();
  }

  Future<void> _lookUp() async {
    final name = ign.text.trim();
    if (name.isEmpty || looking) return;
    setState(() {
      looking = true;
      player = null;
      rank = null;
    });
    try {
      final found = await widget.api.guessPlayer(widget.channelId, name);
      if (!mounted) return;
      setState(() {
        player = found;
        // Their current rank to start with (else their highest).
        rank = found.current ?? found.highest;
      });
      if (found.current == null && found.highest == null) {
        showMessage(context, '${found.name} has no rank yet this season.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => looking = false);
    }
  }

  Future<void> _send() async {
    if (sending) return;
    if (draft.adding) return showMessage(context, 'Wait a moment: the clip is still being added.');
    if (draft.videoCount != 1 || draft.pictureCount > 0) return showMessage(context, context.l10n.addOneClip);
    if (widget.settings.checkCops && player == null) return showMessage(context, 'Check your Critical Ops name first.');
    if (rank == null) return showMessage(context, 'Choose the rank you were.');
    setState(() => sending = true);
    try {
      final uploaded = await draft.upload(widget.api, widget.channelId);
      final clip = await widget.api.postGuessClip(
        widget.channelId,
        videoId: uploaded.videos.first,
        rank: rank!,
        note: note.text.trim(),
        ign: widget.settings.checkCops ? player!.name : null,
      );
      if (mounted) Navigator.pop(context, clip);
    } catch (e) {
      if (mounted) {
        setState(() => sending = false);
        showError(context, e);
      }
    }
  }

  bool get _ready => draft.videoCount == 1 && rank != null && (!widget.settings.checkCops || player != null);

  @override
  Widget build(BuildContext context) {
    final check = widget.settings.checkCops;
    final dialog = Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: TicketPictureListener(
          draft: draft,
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1A1C22), Color(0xFF121317)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: .07)),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 40, offset: Offset(0, 18))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                      child: ListenableBuilder(
                        listenable: draft,
                        builder: (context, _) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _Step('01', 'Clip'),
                            _clipZone(),
                            if (check) ...[
                              const _Step('02', 'Player'),
                              _playerField(),
                              if (player != null) ...[const SizedBox(height: 10), _playerCard(player!)],
                              if (player != null) ...[const _Step('03', 'Rank'), _checkedRanks(player!)],
                            ] else ...[
                              const _Step('02', 'Rank'),
                              _RankLadder(ranks: widget.ranks, picked: rank, onPick: (i) => setState(() => rank = i)),
                            ],
                            const SizedBox(height: 18),
                            _Field(
                              icon: Icons.notes_rounded,
                              child: TextField(
                                controller: note,
                                maxLength: 300,
                                maxLines: 3,
                                minLines: 1,
                                style: const TextStyle(fontSize: 14),
                                decoration: const InputDecoration.collapsed(
                                  hintText: 'Note: map, side, what to watch for (optional)',
                                ).copyWith(counterText: ''),
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _footer(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Closed by a click beside it while it's being posted, it would still be posted, without a word.
    return PopScope(canPop: !sending, child: dialog);
  }

  Widget _header() => Container(
    padding: const EdgeInsets.fromLTRB(24, 22, 14, 14),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            gradient: LinearGradient(
              colors: [accent, Color.lerp(accent, const Color(0xFF3FD0C9), .6)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [BoxShadow(color: accent.withValues(alpha: .35), blurRadius: 16)],
          ),
          child: const Icon(Icons.movie_filter_rounded, color: Colors.black87),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Post a clip', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.3)),
              SizedBox(height: 2),
              Text('Your rank stays hidden until someone guesses.', style: TextStyle(color: mutedText, fontSize: 13)),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: sending ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded, color: mutedText),
        ),
      ],
    ),
  );

  /// Where the clip goes: a drop zone, or the chosen clip with Replace and Remove.
  Widget _clipZone() {
    final added = draft.added.where((p) => p.video).firstOrNull;
    if (draft.adding) {
      return const _DropZone(child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4)));
    }
    if (added == null) {
      return _DropZone(
        onTap: () => draft.pick(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: .14)),
              child: Icon(Icons.cloud_upload_rounded, color: accent, size: 26),
            ),
            const SizedBox(height: 12),
            const Text('Drop a clip here, or click to choose', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('MP4, MOV or WebM · up to 250 MB', style: TextStyle(color: mutedText, fontSize: 12)),
          ],
        ),
      );
    }
    final mb = added.bytes.length / (1024 * 1024);
    final actions = [
      _Ghost(
        'Replace',
        sending
            ? null
            : () => _replace(added),
      ),
      _Ghost('Remove', sending ? null : draft.clear),
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: .08)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // On a phone there's no room for them beside the clip.
          final wide = box.maxWidth >= 380;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                children: [
                  Container(
                    width: 112,
                    height: 64,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      gradient: LinearGradient(
                        colors: [accent.withValues(alpha: .35), const Color(0xFF0D0E11)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: const Icon(Icons.play_circle_fill_rounded, size: 30, color: Colors.white),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF4CD787)),
                            SizedBox(width: 6),
                            Expanded(child: Text('Clip ready', style: TextStyle(fontWeight: FontWeight.w700))),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${added.width}×${added.height} · ${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB',
                          style: const TextStyle(color: mutedText, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (wide) ...actions,
                ],
              ),
              if (!wide) Wrap(children: actions),
            ],
          );
        },
      ),
    );
  }

  Widget _playerField() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Field(
        icon: Icons.person_search_rounded,
        trailing: _Pill(label: 'Check', busy: looking, onTap: looking ? null : _lookUp),
        child: TextField(
          controller: ign,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _lookUp(),
          onChanged: (_) {
            if (player != null) {
              setState(() {
                player = null;
                rank = null;
              });
            }
          },
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          decoration: const InputDecoration.collapsed(hintText: 'Your Critical Ops name'),
        ),
      ),
      const SizedBox(height: 8),
      const Row(
        children: [
          Icon(Icons.lock_outline_rounded, size: 13, color: mutedText),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Your rank is checked with Critical Ops. Others see your name only after they guess.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _playerCard(GuessPlayer found) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFF4CD787).withValues(alpha: .07),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFF4CD787).withValues(alpha: .25)),
    ),
    child: Row(
      children: [
        CircleAvatar(
          radius: 17,
          backgroundColor: const Color(0xFF4CD787).withValues(alpha: .18),
          child: Text(
            found.name.isEmpty ? '?' : found.name.characters.first.toUpperCase(),
            style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF4CD787)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                found.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis,
              ),
              Text('Level ${found.level}', style: const TextStyle(color: mutedText, fontSize: 12)),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF4CD787).withValues(alpha: .15),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.verified_rounded, size: 14, color: Color(0xFF4CD787)),
              SizedBox(width: 4),
              Text(
                'Verified',
                style: TextStyle(color: Color(0xFF4CD787), fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  /// Only the ranks Critical Ops says the player has: now, and their highest this season.
  Widget _checkedRanks(GuessPlayer found) {
    final choices = <(int, String)>[
      if (found.current != null) (found.current!, 'Current rank'),
      if (found.highest != null && found.highest != found.current) (found.highest!, 'Season high'),
    ];
    if (choices.isEmpty) {
      return const Text('No rank yet this season, so this clip can’t be posted.', style: TextStyle(color: danger));
    }
    return Row(
      children: [
        for (final (n, (i, label)) in choices.indexed) ...[
          if (n > 0) const SizedBox(width: 10),
          Expanded(
            child: _RankTile(
              name: i < widget.ranks.length ? widget.ranks[i] : '?',
              label: label,
              index: i,
              count: widget.ranks.length,
              selected: rank == i,
              onTap: () => setState(() => rank = i),
            ),
          ),
        ],
      ],
    );
  }

  Widget _footer() => Container(
    padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .06))),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            !draft.isEmpty && rank != null ? 'Ready to post' : 'Add your clip and rank',
            style: const TextStyle(color: mutedText, fontSize: 12),
          ),
        ),
        TextButton(
          onPressed: sending ? null : () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: mutedText),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: _ready || sending ? 1 : .45,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: sending ? null : _send,
              child: Ink(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(colors: [accent, Color.lerp(accent, Colors.white, .25)!]),
                  boxShadow: _ready ? [BoxShadow(color: accent.withValues(alpha: .35), blurRadius: 14)] : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (sending)
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black87),
                      )
                    else
                      const Icon(Icons.send_rounded, size: 17, color: Colors.black87),
                    const SizedBox(width: 8),
                    Text(
                      sending ? 'Posting…' : 'Post clip',
                      style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// A numbered step's label in the post screen ("01  CLIP").
class _Step extends StatelessWidget {
  const _Step(this.number, this.label);
  final String number;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Row(
      children: [
        Text(
          number,
          style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 12),
        ),
        const SizedBox(width: 8),
        Text(
          label.toUpperCase(),
          style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 11, letterSpacing: 1.4),
        ),
        const SizedBox(width: 10),
        Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: .06))),
      ],
    ),
  );
}

/// A quiet input: an icon, the field, and something after it, in a soft rounded box that lights up when typed in.
class _Field extends StatefulWidget {
  const _Field({required this.icon, required this.child, this.trailing});
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (v) => setState(() => focused = v),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: EdgeInsets.fromLTRB(14, 6, widget.trailing == null ? 14 : 6, 6),
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: focused ? .06 : .04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: focused ? accent.withValues(alpha: .7) : Colors.white.withValues(alpha: .08)),
      ),
      child: Row(
        children: [
          Icon(widget.icon, size: 19, color: focused ? accent : mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: widget.child),
          ),
          if (widget.trailing != null) ...[const SizedBox(width: 8), widget.trailing!],
        ],
      ),
    ),
  );
}

/// A small filled button inside a field ("Check").
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.onTap, this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Material(
    color: accent.withValues(alpha: .16),
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: busy
            ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: accent))
            : Text(
                label,
                style: TextStyle(color: accent, fontWeight: FontWeight.w800),
              ),
      ),
    ),
  );
}

/// A plain text button for small actions (Replace, Remove).
class _Ghost extends StatelessWidget {
  const _Ghost(this.label, this.onTap);
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      foregroundColor: mutedText,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
    ),
    child: Text(label),
  );
}

/// The empty clip spot: a dashed box that lights up under the mouse.
class _DropZone extends StatefulWidget {
  const _DropZone({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<_DropZone> {
  bool hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
    onEnter: (_) => setState(() => hover = true),
    onExit: (_) => setState(() => hover = false),
    child: GestureDetector(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: 160,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: hover ? accent.withValues(alpha: .07) : Colors.white.withValues(alpha: .025),
        ),
        child: CustomPaint(
          painter: _DashedBorder(hover ? accent.withValues(alpha: .8) : Colors.white.withValues(alpha: .16)),
          child: Center(child: widget.child),
        ),
      ),
    ),
  );
}

class _DashedBorder extends CustomPainter {
  _DashedBorder(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.75), const Radius.circular(16)));
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 13) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 7, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color;
}

/// A rank to choose in the post screen: its badge big, its name, and which one it is (current, season high).
class _RankTile extends StatelessWidget {
  const _RankTile({
    required this.name,
    required this.label,
    required this.index,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final String name;
  final String label;
  final int index;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = rankColor(index, count);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              colors: selected
                  ? [color.withValues(alpha: .28), color.withValues(alpha: .06)]
                  : [Colors.white.withValues(alpha: .04), Colors.white.withValues(alpha: .02)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(
              color: selected ? color : Colors.white.withValues(alpha: .08),
              width: selected ? 1.6 : 1,
            ),
            boxShadow: selected ? [BoxShadow(color: color.withValues(alpha: .25), blurRadius: 18)] : null,
          ),
          child: Row(
            children: [
              _RankBadge(index: index, count: count, name: name, size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: selected ? color : null),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(label, style: const TextStyle(color: mutedText, fontSize: 12)),
                  ],
                ),
              ),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: selected ? 1 : 0,
                child: Icon(Icons.check_circle_rounded, color: color, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ranks (lowest first, one a line) and the words shown above the game.
class _GuessSettingsDialog extends StatefulWidget {
  const _GuessSettingsDialog(this.api, this.channelId, this.settings);
  final Api api;
  final String channelId;
  final GuessSettings settings;

  @override
  State<_GuessSettingsDialog> createState() => _GuessSettingsDialogState();
}

class _GuessSettingsDialogState extends State<_GuessSettingsDialog> {
  late final ranks = TextEditingController(text: widget.settings.ranks.join('\n'));
  late final intro = TextEditingController(text: widget.settings.intro);
  late bool checkCops = widget.settings.checkCops;
  bool saving = false;

  @override
  void dispose() {
    ranks.dispose();
    intro.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final list = ranks.text.split('\n').map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
    if (list.length < 2) return showMessage(context, 'Add at least two ranks.');
    setState(() => saving = true);
    try {
      await widget.api.setGuessSettings(widget.channelId, ranks: list, intro: intro.text.trim(), checkCops: checkCops);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ranks and intro'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ranks,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: 'Ranks, lowest first (one a line)',
                helperText: 'Clips keep their place in the list: change names, but add new ranks at the end.',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: intro,
              minLines: 1,
              maxLines: 4,
              maxLength: 1000,
              decoration: const InputDecoration(labelText: 'Words above the game (optional)'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: checkCops,
              onChanged: (v) => setState(() => checkCops = v),
              title: const Text('Check ranks with Critical Ops'),
              subtitle: const Text(
                'People give their in-game name and can only post the rank the game says they have. Needs the '
                'Critical Ops ranks in order (Iron first).',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: saving ? null : _save, child: const Text('Save')),
    ],
  );
}

/// The answer's reveal. Right after you guess ([animate]), the rank climbs the ladder, cracks the glass over the card
/// and breaks through it in a burst of shards, then lands in its place as the card's words come in ([onDone] after).
/// Otherwise (a clip already revealed, or animations turned off) the card shows as it is, badge in place.
class _RankBreakthrough extends StatefulWidget {
  const _RankBreakthrough({
    super.key,
    required this.answer,
    required this.ranks,
    required this.animate,
    required this.onDone,
    required this.child,
  });
  final int answer;
  final List<String> ranks;
  final bool animate;
  final VoidCallback onDone;

  /// The card, with a 70×56 space at its left (inside 14 of padding) where the badge lands.
  final Widget child;

  @override
  State<_RankBreakthrough> createState() => _RankBreakthroughState();
}

class _RankBreakthroughState extends State<_RankBreakthrough> with SingleTickerProviderStateMixin {
  // When each part happens, as parts of the whole run.
  static const _climbEnd = .42, _breakAt = .56;

  late final AnimationController _run = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _run.forward();
    } else {
      _run.value = 1;
    }
  }

  @override
  void didUpdateWidget(_RankBreakthrough old) {
    super.didUpdateWidget(old);
    if (widget.animate && !old.animate && !_run.isAnimating) _run.forward(from: 0);
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  static double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final count = widget.ranks.length;
    final answer = widget.answer.clamp(0, math.max(0, count - 1)).toInt();
    final color = rankColor(answer, count);
    return AnimatedBuilder(
      animation: _run,
      builder: (context, _) {
        final t = _run.value;
        // The climb speeds up as it goes, from the lowest rank to the answer.
        final climb = Curves.easeInCubic.transform(_part(t, 0, _climbEnd));
        final shown = t >= _climbEnd ? answer : (climb * answer).floor().clamp(0, answer).toInt();
        final charge = _part(t, _climbEnd, _breakAt); // cracks spread, the card shakes
        final after = _part(t, _breakAt, 1); // shards fly, the badge lands
        final broken = t >= _breakAt;
        final land = Curves.easeInOutCubic.transform(_part(t, _breakAt + .06, .86));
        final words = Curves.easeOut.transform(_part(t, .7, .95));
        final shake = broken ? 0.0 : math.sin(t * 260) * 5 * charge * charge;
        return LayoutBuilder(
          builder: (context, box) {
            return Transform.translate(
              offset: Offset(shake, 0),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // The card's words come in once the rank is through.
                  Opacity(
                    opacity: words,
                    child: Transform.translate(offset: Offset(16 * (1 - words), 0), child: widget.child),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _BreakPainter(
                          climbColor: rankColor(shown, count),
                          color: color,
                          climb: climb,
                          charge: charge,
                          after: after,
                          broken: broken,
                          seed: answer * 31 + count,
                          ladder: [for (var i = 0; i < count; i++) rankColor(i, count)],
                          answerAt: count <= 1 ? 1 : answer / (count - 1),
                          running: t < 1,
                        ),
                      ),
                    ),
                  ),
                  // The badge: in the middle while it climbs and breaks through, then to its place at the left.
                  _badge(box, shown, count, broken, after, land, charge),
                  // The rank's name under the badge while it climbs.
                  if (t < _breakAt + .12)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: Opacity(
                        opacity: 1 - _part(t, _breakAt, _breakAt + .12),
                        child: Text(
                          widget.ranks.isEmpty ? '' : widget.ranks[shown.clamp(0, count - 1)],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: rankColor(shown, count),
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _badge(BoxConstraints box, int shown, int count, bool broken, double after, double land, double charge) {
    const size = 56.0;
    final width = box.maxWidth.isFinite ? box.maxWidth : 400.0;
    final height = box.maxHeight.isFinite ? box.maxHeight : 84.0;
    // Its centre: the middle of the card, then its place at the left (14 of padding + half the 70 space).
    final middle = Offset(width / 2, height / 2 - 8);
    final place = Offset(14 + size / 2, height / 2);
    final at = Offset.lerp(middle, place, land)!;
    // Bigger as it charges, a punch through, then settling to its size with a little bounce.
    double scale;
    if (!broken) {
      scale = .9 + .25 * charge;
    } else {
      final punch = 1.15 + .55 * Curves.easeOut.transform((after / .18).clamp(0.0, 1.0));
      scale = after < .18 ? punch : 1 + .7 * (1 - Curves.elasticOut.transform(((after - .18) / .82).clamp(0.0, 1.0)));
    }
    return Positioned(
      left: at.dx - size / 2,
      top: at.dy - size / 2,
      child: Transform.scale(
        scale: scale,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: rankColor(shown, count).withValues(alpha: broken ? .7 * (1 - after) + .25 : .25 + .5 * charge),
                blurRadius: broken ? 28 * (1 - after) + 10 : 10 + 20 * charge,
                spreadRadius: broken ? 4 * (1 - after) : 2 * charge,
              ),
            ],
          ),
          child: _RankBadge(index: shown, count: count, name: widget.ranks[shown], size: size),
        ),
      ),
    );
  }
}

/// The glass over the card, the ladder the rank climbs, the cracks, and the break: a flash, a shockwave, light rays
/// and shards flying out.
class _BreakPainter extends CustomPainter {
  _BreakPainter({
    required this.climbColor,
    required this.color,
    required this.climb,
    required this.charge,
    required this.after,
    required this.broken,
    required this.seed,
    required this.ladder,
    required this.answerAt,
    required this.running,
  });
  final Color climbColor;
  final Color color;
  final double climb;
  final double charge;
  final double after;
  final bool broken;
  final int seed;
  final List<Color> ladder;
  final double answerAt;
  final bool running;

  @override
  void paint(Canvas canvas, Size size) {
    if (!running) return;
    final center = Offset(size.width / 2, size.height / 2 - 8);
    final card = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    final random = math.Random(seed);

    if (!broken) {
      // The glass: frosted, tinted by the rank it's climbing through.
      canvas.drawRRect(
        card,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.white.withValues(alpha: .10 + .06 * charge),
              climbColor.withValues(alpha: .10 + .15 * charge),
              Colors.white.withValues(alpha: .05),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(Offset.zero & size),
      );
      canvas.drawRRect(
        card,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: .25 + .4 * charge),
      );
      // The ladder along the bottom, filling up to where the rank has climbed.
      if (ladder.length > 1) {
        final bar = Rect.fromLTWH(16, size.height - 6, size.width - 32, 3);
        canvas.drawRRect(
          RRect.fromRectAndRadius(bar, const Radius.circular(2)),
          Paint()..color = Colors.white.withValues(alpha: .08),
        );
        final filled = Rect.fromLTWH(bar.left, bar.top, bar.width * answerAt * climb, bar.height);
        if (filled.width > 0) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(filled, const Radius.circular(2)),
            Paint()..shader = LinearGradient(colors: ladder).createShader(bar),
          );
          canvas.drawCircle(
            Offset(filled.right, bar.center.dy),
            4,
            Paint()
              ..color = climbColor
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
          );
        }
      }
      // Cracks spreading out from the badge as it pushes.
      if (charge > 0) {
        final crack = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: .55 + .4 * charge);
        final reach = math.max(size.width, size.height) * .6 * Curves.easeIn.transform(charge);
        for (var i = 0; i < 9; i++) {
          var angle = i / 9 * math.pi * 2 + random.nextDouble() * .5;
          var point = center;
          final path = Path()..moveTo(point.dx, point.dy);
          final steps = 4;
          for (var s = 1; s <= steps; s++) {
            angle += (random.nextDouble() - .5) * .7;
            point =
                center +
                Offset(math.cos(angle), math.sin(angle)) * (reach * s / steps * (.6 + random.nextDouble() * .4));
            path.lineTo(point.dx, point.dy);
          }
          canvas.save();
          canvas.clipRRect(card);
          canvas.drawPath(path, crack);
          canvas.restore();
        }
      }
      return;
    }

    // The break.
    final fade = 1 - after;
    // Light rays turning behind the badge.
    if (after < .8) {
      final rays = Paint()..color = color.withValues(alpha: .22 * (1 - after / .8));
      final long = math.max(size.width, size.height) * (.4 + .5 * after);
      canvas.save();
      canvas.clipRRect(card.inflate(30));
      for (var i = 0; i < 12; i++) {
        final a = i / 12 * math.pi * 2 + after * 1.2;
        final path = Path()
          ..moveTo(center.dx, center.dy)
          ..lineTo(center.dx + math.cos(a - .09) * long, center.dy + math.sin(a - .09) * long)
          ..lineTo(center.dx + math.cos(a + .09) * long, center.dy + math.sin(a + .09) * long)
          ..close();
        canvas.drawPath(path, rays);
      }
      canvas.restore();
    }
    // The flash.
    if (after < .25) {
      canvas.drawRRect(card, Paint()..color = Colors.white.withValues(alpha: .55 * (1 - after / .25)));
    }
    // The shockwave.
    final wave = Curves.easeOutCubic.transform((after / .6).clamp(0.0, 1.0));
    if (wave < 1) {
      canvas.drawCircle(
        center,
        20 + wave * size.width * .55,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6 * (1 - wave) + 1
          ..color = color.withValues(alpha: .8 * (1 - wave)),
      );
    }
    // The shards of glass, flying out and falling.
    final fly = Curves.easeOutCubic.transform(after);
    for (var i = 0; i < 28; i++) {
      final angle = random.nextDouble() * math.pi * 2;
      final speed = 60 + random.nextDouble() * size.width * .5;
      final spin = (random.nextDouble() - .5) * 8;
      final big = 4 + random.nextDouble() * 9;
      final tinted = random.nextBool();
      final at = center + Offset(math.cos(angle), math.sin(angle)) * speed * fly + Offset(0, 90 * after * after);
      final alpha = (fade * 1.2).clamp(0.0, 1.0);
      if (alpha <= 0) continue;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(spin * after + angle);
      final shard = Path()
        ..moveTo(0, -big)
        ..lineTo(big * .6, big * .5)
        ..lineTo(-big * .5, big * .3)
        ..close();
      canvas.drawPath(shard, Paint()..color = (tinted ? color : Colors.white).withValues(alpha: .85 * alpha));
      canvas.drawPath(
        shard,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..color = Colors.white.withValues(alpha: .6 * alpha),
      );
      canvas.restore();
    }
    // Sparks.
    for (var i = 0; i < 18; i++) {
      final angle = random.nextDouble() * math.pi * 2;
      final speed = 40 + random.nextDouble() * size.width * .4;
      final at = center + Offset(math.cos(angle), math.sin(angle)) * speed * Curves.easeOutQuart.transform(after);
      canvas.drawCircle(
        at,
        2.2 * fade,
        Paint()
          ..color = Color.lerp(color, Colors.white, .5)!.withValues(alpha: fade)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
      );
    }
  }

  @override
  bool shouldRepaint(_BreakPainter old) => true;
}
