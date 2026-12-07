// The GIF picker in the message box: trending GIFs, or GIPHY's for what's typed (searched by the server, which holds
// the key). A picked GIF is sent as its link, which shows as a moving picture in every app.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'theme.dart';

/// Whether [text] is only a GIPHY GIF's link (sent from the picker): the chat shows the GIF, not the link.
bool isGifLink(String text) => _gifLink.hasMatch(text.trim());
final _gifLink = RegExp(r'^https://media\d*\.giphy\.com/media/[A-Za-z0-9]+/[A-Za-z0-9_]+\.(gif|webp)$');

/// Opens the picker; gives the link of the GIF picked, or null.
Future<String?> pickGif(BuildContext context, Api api) => showAppDialog<String>(
  context: context,
  builder: (context) => Dialog(
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.all(24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520, maxHeight: 600), child: _GifPicker(api)),
  ),
);

class _GifPicker extends StatefulWidget {
  const _GifPicker(this.api);
  final Api api;

  @override
  State<_GifPicker> createState() => _GifPickerState();
}

class _GifPickerState extends State<_GifPicker> {
  final search = TextEditingController();
  final scroll = ScrollController();
  List<Gif> gifs = [];
  int? next = 0;
  bool loading = false;
  String? error;
  Timer? _typing;
  // Which search the shown GIFs are for: an answer for an older one is dropped.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    scroll.addListener(() {
      if (scroll.position.extentAfter < 400) _more();
    });
    _more();
  }

  @override
  void dispose() {
    _typing?.cancel();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  // Waits for typing to pause before searching, so each key press isn't a search.
  void _changed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 350), () {
      setState(() {
        gifs = [];
        next = 0;
        error = null;
        loading = false;
      });
      _more();
    });
  }

  Future<void> _more() async {
    final offset = next;
    if (loading || offset == null) return;
    final asked = ++_asked;
    setState(() => loading = true);
    try {
      final (found, after) = await widget.api.gifs(search.text, offset: offset);
      if (!mounted || asked != _asked) return;
      setState(() {
        gifs = [...gifs, ...found];
        next = after;
      });
    } catch (e) {
      if (mounted && asked == _asked) setState(() => error = e is ApiException ? e.message : e.toString());
    } finally {
      if (mounted && asked == _asked) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: TextField(
          controller: search,
          autofocus: true,
          onChanged: _changed,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search GIPHY',
            isDense: true,
          ),
        ),
      ),
      Flexible(
        child: error != null && gifs.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: mutedText)),
              )
            : gifs.isEmpty && !loading
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No GIFs found.', style: TextStyle(color: mutedText)),
              )
            : GridView.builder(
                controller: scroll,
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 1.3,
                ),
                itemCount: gifs.length + (loading ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i >= gifs.length) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                  final gif = gifs[i];
                  return Tooltip(
                    message: gif.title,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => Navigator.pop(context, gif.url),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ColoredBox(
                          color: surfaceColor,
                          child: Image.network(
                            gif.preview,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: mutedText),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
      const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Text('Powered by GIPHY', style: TextStyle(fontSize: 11, color: mutedText)),
      ),
    ],
  );
}
