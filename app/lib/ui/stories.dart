import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../pictures.dart';
import '../state.dart';
import 'profile_card.dart' show showProfile;
import 'theme.dart';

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
      if (picture.bytes.length > 5 * 1024 * 1024) throw ApiException(413, 'Stories can be up to 5 MB.');
      if (!mounted || session != state.api.token) return;
      final share = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Share with friends for 24 hours?'),
          content: SizedBox(width: 320, height: 360, child: Image.memory(picture.bytes, fit: BoxFit.contain)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Share story')),
          ],
        ),
      );
      if (share != true || session != state.api.token) return;
      await state.api.postStory(picture);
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
          for (final list in groups.values)
            bubble(
              list.first.author == state.user?.id ? 'Your story' : shownName(list.first.username),
              Avatar(list.first.username, size: 44),
              () => _watch(context, state, list),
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
        onPressed: () => _watch(context, state, list),
      );
    },
  );
}

void _watch(BuildContext context, AppState state, List<Story> stories) {
  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _Viewer(state, stories)));
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.state, this.stories);
  final AppState state;
  final List<Story> stories;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> with SingleTickerProviderStateMixin {
  int index = 0;
  Story get current => widget.stories[index];
  late Future<Uint8List?> image;
  late final progress = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  Timer? expiry;
  bool shown = false;

  @override
  void initState() {
    super.initState();
    progress.addStatusListener((status) {
      if (status == AnimationStatus.completed) _move(1);
    });
    _load();
  }

  void _load() {
    shown = false;
    progress.reset();
    expiry?.cancel();
    expiry = Timer(current.expires.difference(DateTime.now()), () => _move(1));
    image = widget.state.api.storyImage(current.id);
  }

  void _move(int step) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    var next = index + step;
    while (next >= 0 && next < widget.stories.length && !widget.stories[next].active) {
      next += step;
    }
    if (next < 0) return;
    if (next >= widget.stories.length) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      index = next;
      _load();
    });
  }

  void _displayed(Story story) {
    if (shown) return;
    shown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || story != current || !story.active) return;
      progress.forward();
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
      child: Column(
        children: [
          AnimatedBuilder(
            animation: progress,
            builder: (context, _) => Row(
              children: [
                for (int i = 0; i < widget.stories.length; i++)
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
              onTapUp: (tap) =>
                  _move(tap.localPosition.dx < MediaQuery.sizeOf(context).width / 3 && index > 0 ? -1 : 1),
              onLongPressStart: (_) => progress.stop(),
              onLongPressEnd: (_) {
                if (shown) progress.forward();
              },
              child: Center(
                child: FutureBuilder<Uint8List?>(
                  key: ValueKey(current.id),
                  future: image,
                  builder: (context, result) {
                    if (result.connectionState != ConnectionState.done) return const CircularProgressIndicator();
                    const failure = Text('Story unavailable', style: TextStyle(color: Colors.white));
                    final bytes = result.data;
                    if (bytes == null) return failure;
                    return Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => failure,
                      frameBuilder: (_, child, frame, _) {
                        if (frame != null) _displayed(current);
                        return child;
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
