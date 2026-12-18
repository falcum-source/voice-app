import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../pictures.dart';
import '../state.dart';
import 'profile_card.dart' show showProfile;
import 'theme.dart';
import 'story_editor.dart';

Widget _storyImage(Uint8List bytes, {VoidCallback? onDisplayed}) => AspectRatio(
  aspectRatio: 9 / 16,
  child: ColoredBox(
    color: Colors.black,
    child: Image.memory(
      bytes,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const Center(
        child: Text('Story unavailable', style: TextStyle(color: Colors.white)),
      ),
      frameBuilder: (_, child, frame, _) {
        if (frame != null) onDisplayed?.call();
        return child;
      },
    ),
  ),
);

class StoryRow extends StatefulWidget {
  const StoryRow(this.state, {super.key});
  final AppState state;

  @override
  State<StoryRow> createState() => _StoryRowState();
}

class _StoryRowState extends State<StoryRow> {
  bool busy = false;

  Future<void> _add() async {
    final state = widget.state;
    final session = state.api.token;
    setState(() => busy = true);
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      final picture = await preparePicture(await file.readAsBytes());
      if (picture.bytes.length > 10 * 1024 * 1024) throw ApiException(413, 'Stories can be up to 10 MB.');
      if (!mounted || session != state.api.token) return;
      final layers = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => StoryEditor(picture.bytes)));
      if (layers == null || !mounted || session != state.api.token) return;
      await state.api.postStory(picture, layers: layers.isEmpty ? null : layers);
      if (mounted) showMessage(context, 'Story shared with friends');
      await state.loadDms().catchError((Object _) {});
    } catch (error) {
      if (mounted) showMessage(context, error is ApiException ? error.message : 'Couldn’t share this picture.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final groups = <String, List<Story>>{};
    for (final s in state.stories) {
      if (s.active && (s.author == state.user?.id || !state.watched(s))) {
        (groups[s.author] ??= []).add(s);
      }
    }
    final authors = groups.values.toList();
    const pink = Color(0xFFFF2860);
    Widget bubble(String label, Widget child, VoidCallback? tap, {bool live = false}) => SizedBox(
      width: 76,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: tap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: live ? pink : accent, width: 2.5),
                  ),
                  child: child,
                ),
                if (live)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: pink, borderRadius: BorderRadius.circular(5)),
                    child: const Text(
                      'LIVE',
                      style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          bubble(
            'Add story',
            SizedBox.square(
              dimension: 44,
              child: Center(child: busy ? const CircularProgressIndicator() : Icon(Icons.add, color: accent)),
            ),
            busy ? null : _add,
          ),
          for (final f in state.friends.friends)
            if (f.streaming != null || f.live.isNotEmpty)
              bubble(f.name, Avatar(f.username, size: 44), () => showProfile(context, state, f), live: true),
          for (final (i, list) in authors.indexed)
            bubble(
              list.first.author == state.user?.id ? 'Your story' : shownName(list.first.username),
              Avatar(list.first.username, size: 44),
              () => _watch(context, state, authors, i),
            ),
        ],
      ),
    );
  }
}

class StoryReplay extends StatelessWidget {
  const StoryReplay(this.state, this.author, {super.key});
  final AppState state;
  final String author;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final list = state.stories.where((s) => s.author == author && s.active).toList();
      if (list.isEmpty) return const SizedBox.shrink();
      return TextButton.icon(
        icon: const Icon(Icons.play_circle_outline),
        label: Text(list.every(state.watched) ? 'Replay story' : 'Watch story'),
        onPressed: () => _watch(context, state, [list], 0),
      );
    },
  );
}

void _watch(BuildContext context, AppState state, List<List<Story>> authors, int start) {
  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _Viewer(state, authors, start)));
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.state, this.authors, this.start);
  final AppState state;
  final List<List<Story>> authors;
  final int start;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> with SingleTickerProviderStateMixin {
  int index = 0;
  late int author;
  List<Story> get stories => widget.authors[author];
  Story get current => stories[index];
  late Future<Uint8List?> image;
  List<StoryLayer> layers = [];
  late final progress = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  Timer? expiry;
  bool shown = false;

  @override
  void initState() {
    super.initState();
    author = widget.start;
    session = widget.state.api.token;
    progress.addStatusListener((status) {
      if (status == AnimationStatus.completed) _move(1);
    });
    _load();
  }

  void _load() {
    paused = false;
    shown = false;
    progress.reset();
    expiry?.cancel();
    expiry = Timer(current.expires.difference(DateTime.now()), () => _move(1));
    layers = [];
    final story = current;
    image = widget.state.api.storyImage(story.id, readLayers: (raw) {
      if (mounted && current == story) layers = StoryLayer.decode(raw);
    });
  }

  bool get own => current.author == widget.state.user?.id;
  bool paused = false;
  bool sheetOpen = false;
  Offset drag = Offset.zero;
  late final String? session;

  void _resume() {
    paused = false;
    if (!current.active) {
      _move(1);
    } else if (shown) {
      progress.forward();
    }
  }

  void _resumeDrag() {
    if (paused && !sheetOpen) _resume();
  }

  void _startDrag(DragStartDetails details) {
    drag = Offset.zero;
    paused = true;
    progress.stop();
  }

  void _endDrag(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond;
    if (drag.distance < 42 && velocity.distance < 350) {
      _resume();
      return;
    }
    final direction = drag.distance >= 42 ? drag : velocity;
    final vertical = direction.dy.abs() > direction.dx.abs();
    final forward = (vertical ? direction.dy : direction.dx) < 0;
    if (vertical) {
      if (forward) {
        _actions();
      } else {
        Navigator.pop(context);
      }
    } else {
      _move(forward ? 1 : -1, skipAuthor: widget.authors.length > 1);
    }
  }

  Future<void> _actions() async {
    if (sheetOpen) return;
    if (!current.active || session != widget.state.api.token) {
      Navigator.pop(context);
      return;
    }
    sheetOpen = true;
    paused = true;
    progress.stop();
    final story = current;
    final viewers = own ? widget.state.api.storyViewers(story.id) : null;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: viewers != null ? _StoryViewers(viewers) : _StoryReply(widget.state, story, session),
      ),
    );
    if (!mounted) return;
    sheetOpen = false;
    if (sent == true) showMessage(context, 'Reply sent');
    _resume();
  }

  void _move(int step, {bool skipAuthor = false}) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    // Swipes switch authors. Taps and playback walk through each author's frames.
    final firstGroup = skipAuthor ? author + step : author;
    for (var group = firstGroup; group >= 0 && group < widget.authors.length; group += step) {
      final list = widget.authors[group];
      final direction = skipAuthor ? 1 : step;
      final start = group == author ? index + step : (direction > 0 ? 0 : list.length - 1);
      for (var next = start; next >= 0 && next < list.length; next += direction) {
        if (!list[next].active) continue;
        setState(() {
          author = group;
          index = next;
          _load();
        });
        return;
      }
    }
    if (step > 0) {
      Navigator.pop(context);
    } else {
      _resume();
    }
  }

  void _displayed(Story story) {
    if (shown) return;
    shown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || story != current || !story.active) return;
      if (!paused) progress.forward();
      unawaited(
        widget.state.markWatched(story).catchError((Object _) {
          if (mounted) showMessage(context, 'Couldn’t save your viewing progress.');
        }),
      );
    });
  }

  @override
  void dispose() {
    expiry?.cancel();
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: SafeArea(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: _startDrag,
        onPanUpdate: (details) => drag += details.delta,
        onPanEnd: _endDrag,
        onPanCancel: _resumeDrag,
        child: Column(
          children: [
            AnimatedBuilder(
              animation: progress,
              builder: (context, _) => Row(
                children: [
                  for (int i = 0; i < stories.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: LinearProgressIndicator(
                          value: i == index ? progress.value : (i < index ? 1.0 : 0.0),
                          color: Colors.white,
                          backgroundColor: Colors.white30,
                          minHeight: 3,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: Avatar(current.username),
              title: Text(current.username, style: const TextStyle(color: Colors.white)),
              trailing: IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (tap) => _move(tap.localPosition.dx < MediaQuery.sizeOf(context).width / 3 ? -1 : 1),
                onLongPressStart: (_) {
                  paused = true;
                  progress.stop();
                },
                onLongPressEnd: (_) => _resume(),
                child: Center(
                  child: FutureBuilder<Uint8List?>(
                    key: ValueKey(current.id),
                    future: image,
                    builder: (context, result) {
                      if (result.connectionState != ConnectionState.done) return const CircularProgressIndicator();
                      final bytes = result.data;
                      if (bytes == null) return const Text('Story unavailable', style: TextStyle(color: Colors.white));
                      return StoryCanvas(
                        image: _storyImage(bytes, onDisplayed: () => _displayed(current)),
                        layers: layers,
                        onLink: (url) async {
                          paused = sheetOpen = true;
                          progress.stop();
                          await openStoryLink(context, url);
                          if (!mounted) return;
                          sheetOpen = false;
                          _resume();
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _actions,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              icon: const Icon(Icons.keyboard_arrow_up),
              label: Text(own ? 'Viewers' : 'Send message'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _StoryViewers extends StatelessWidget {
  const _StoryViewers(this.viewers);
  final Future<List<String>> viewers;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.5,
    child: FutureBuilder<List<String>>(
      future: viewers,
      builder: (context, result) {
        if (result.hasError) return const Center(child: Text('Couldn’t load viewers.'));
        final names = result.data;
        if (names == null) return const Center(child: CircularProgressIndicator());
        return Column(
          children: [
            Text('Seen by ${names.length}', style: Theme.of(context).textTheme.titleLarge),
            Expanded(
              child: names.isEmpty
                  ? const Center(child: Text('No views yet'))
                  : ListView.builder(
                      itemCount: names.length,
                      itemBuilder: (_, i) => ListTile(leading: Avatar(names[i]), title: Text(names[i])),
                    ),
            ),
          ],
        );
      },
    ),
  );
}

class _StoryReply extends StatefulWidget {
  const _StoryReply(this.state, this.story, this.session);
  final AppState state;
  final Story story;
  final String? session;

  @override
  State<_StoryReply> createState() => _StoryReplyState();
}

class _StoryReplyState extends State<_StoryReply> {
  final message = TextEditingController();
  bool sending = false;
  String? error;

  @override
  void dispose() {
    message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = message.text.trim();
    if (sending || text.isEmpty) return;
    if (!widget.story.active || widget.session != widget.state.api.token) {
      setState(() => error = 'This story is no longer available.');
      return;
    }
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await widget.state.sendDm(widget.story.author, 'Story reply\n$text');
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        sending = false;
        error = e is ApiException ? e.message : 'Couldn’t send your reply. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Reply privately to ${widget.story.username}', style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          children: [
            for (final emoji in ['❤️', '😂', '🔥', '👏', '😍'])
              TextButton(
                onPressed: sending
                    ? null
                    : () {
                        message.text += emoji;
                        message.selection = TextSelection.collapsed(offset: message.text.length);
                      },
                child: Text(emoji, style: const TextStyle(fontSize: 24)),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: message,
                autofocus: true,
                readOnly: sending,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(hintText: 'Send a message', errorText: error, errorMaxLines: 3),
              ),
            ),
            IconButton(
              tooltip: 'Send',
              onPressed: sending ? null : _send,
              icon: sending
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator())
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ],
    ),
  );
}
