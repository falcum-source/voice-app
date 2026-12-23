// The GIF picker in the message box: trending GIFs, a category (Happy, LOL, …), or GIPHY's for what's typed (searched
// by the server, which holds the key). A picked GIF is sent as its link, which shows as a moving picture in every app.
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppScope;
import '../memory_trim.dart';
import 'dialogs.dart' show askText, confirm;
import 'link_card.dart' show LinkCards, LinkPicture;
import 'small_picture.dart' show mobilePictures;
import 'theme.dart';
import 'window_active.dart';

/// Whether [text] is only a GIPHY GIF's link (sent from the picker): the chat shows the GIF, not the link.
bool isGifLink(String text) => _gifLink.hasMatch(text.trim());
final _gifLink = RegExp(r'^https://media\d*\.giphy\.com/media/[A-Za-z0-9]+/[A-Za-z0-9_]+\.(gif|webp)$');

/// Whether [text] is only a link to a GIF: the picker's, any address ending in .gif, GIPHY's GIF files, or a GIPHY or
/// Tenor page. The
/// chat shows the GIF (its link card) without the link.
bool isLoneGifLink(String text) {
  final t = text.trim();
  return isGifLink(t) || _anyGifLink.hasMatch(t);
}

final _anyGifLink = RegExp(
  r'^https?://(?:[^\s/]+/[^\s?#]*\.gif(?:[?#]\S*)?'
  r'|(?:www\.)?giphy\.com/(?:gifs|stickers)/\S+'
  r'|(?:media\d*|i)\.giphy\.com/\S+'
  r'|(?:www\.)?tenor\.com/(?:[a-z]{2}(?:-[a-z]{2})?/)?view/\S+)$',
  caseSensitive: false,
);

/// Makes a GIPHY GIF ([url], as the picker sends it) an emoji: yours (usable anywhere), or [server]'s when you can
/// manage it and choose that. It stays animated. [title] (the GIF's) suggests its name.
Future<void> addGifAsEmoji(BuildContext context, String url, {Group? server, String? title}) async {
  final state = AppScope.of(context);
  String? groupId;
  if (server != null && server.can(ServerPermission.manageServer)) {
    final where = await showAppDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Add the GIF as an emoji'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('To my emojis (use it anywhere)'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, server.id),
            child: Text('To ${server.name}’s emojis'),
          ),
        ],
      ),
    );
    if (where == null) return;
    if (where.isNotEmpty) groupId = where;
  }
  if (!context.mounted) return;
  final name = await askText(
    context,
    title: 'Name the emoji',
    label: 'Name (letters, digits and _)',
    initial: _emojiName(title),
    action: 'Add',
  );
  if (name == null) return;
  try {
    if (groupId != null) {
      state.setGroup(await state.api.addGroupGifEmoji(groupId, url, name));
    } else {
      state.setMyEmojis(await state.api.addMyGifEmoji(url, name));
    }
    if (context.mounted) showMessage(context, 'Added :$name:');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// A GIF's title as an emoji name: letters, digits and _, 2 to 32 of them.
String _emojiName(String? title) {
  var name = (title ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'\s+gif\b.*$'), '') // GIPHY's titles end "GIF by Someone"
      .replaceAll(RegExp(r'[^a-z0-9_]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (name.length > 32) name = name.substring(0, 32).replaceAll(RegExp(r'_+$'), '');
  return name.length < 2 ? 'gif' : name;
}

/// Adds the GIF [url] (a message's lone GIF link: GIPHY's, Tenor's, any .gif) to your favourite GIFs, from a message.
Future<void> favouriteGifFrom(BuildContext context, Api api, String url) async {
  try {
    await _keep(api.favouriteGif(url));
    if (context.mounted) showMessage(context, 'Added to your favourite GIFs');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Adds a GIF sent as a picture ([bytes]; [pictureId]: the picture's, to remember its link) to your favourite GIFs,
/// from a message or its full view.
Future<void> favouriteGifPicture(BuildContext context, Api api, Uint8List bytes, {String? pictureId}) async {
  try {
    await _favouritePicture(api, bytes, pictureId);
    if (context.mounted) showMessage(context, 'Added to your favourite GIFs');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> _favouritePicture(Api api, Uint8List bytes, String? pictureId) async {
  final turn = _accountTurn;
  final (favourites, url) = await api.favouriteGifFile(bytes);
  if (turn != _accountTurn) return;
  if (pictureId != null) _pictureLinks[pictureId] = url;
  _favourites.value = favourites;
}

// The links of GIF pictures favourited here (by picture id), so their star shows filled and can take them out.
final _pictureLinks = <String, String>{};

// Your favourite GIFs as last loaded, so the picker shows them at once; and the tab it was last on (null: GIPHY,
// '' all favourites, else a folder's id).
final _favourites = ValueNotifier(FavouriteGifs.empty);
String? _lastTab;
Future<void>? _favouritesLoad; // loaded once for the stars on GIFs in messages; the picker loads them each time
int _accountTurn = 0; // counts sign-outs, so an answer for the account before isn't kept

/// Signed out: the next account on this device has favourites of its own.
void forgetFavouriteGifs() {
  _accountTurn++;
  _favouritesLoad = null;
  _pictureLinks.clear();
  _lastTab = null;
  _favourites.value = FavouriteGifs.empty;
}

/// The favourites as the server answers them, kept for the stars and the picker.
Future<FavouriteGifs> _keep(Future<FavouriteGifs> answer) async {
  final turn = _accountTurn;
  final value = await answer;
  if (turn == _accountTurn) _favourites.value = value;
  return value;
}

/// A GIF in a message ([url]: its link, any GIF's) with a star at its top right while the pointer is on it, to add it
/// to your favourite GIFs or take it out. A GIF sent as a picture gives [picture] (its id and bytes) instead.
class GifFavouriteStar extends StatefulWidget {
  const GifFavouriteStar({super.key, required this.api, required String this.url, required this.child}) : picture = null;
  const GifFavouriteStar.picture({super.key, required this.api, required (String, Uint8List) this.picture, required this.child})
    : url = null;
  final Api api;
  final String? url;
  final (String, Uint8List)? picture;
  final Widget child;

  @override
  State<GifFavouriteStar> createState() => _GifFavouriteStarState();
}

class _GifFavouriteStarState extends State<GifFavouriteStar> {
  bool hover = false;
  bool busy = false;

  void _hover(bool value) {
    if (value) _favouritesLoad ??= _loadOnce(widget.api);
    if (mounted) setState(() => hover = value);
  }

  Future<void> _toggle(bool starred) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final url = _url;
      final picture = widget.picture;
      if (starred && url != null) {
        await _keep(widget.api.unfavouriteGif(url));
      } else if (picture != null) {
        await _favouritePicture(widget.api, picture.$2, picture.$1);
      } else if (url != null) {
        await _keep(widget.api.favouriteGif(url));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  String? get _url => widget.url ?? _pictureLinks[widget.picture?.$1];

  static Future<void> _loadOnce(Api api) async {
    final turn = _accountTurn;
    try {
      await _keep(api.favouriteGifs());
    } catch (_) {
      if (turn == _accountTurn) _favouritesLoad = null; // tried again on the next hover
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: Stack(
        children: [
          widget.child,
          if (hover)
            Positioned(
              top: 6,
              right: 6,
              child: ValueListenableBuilder(
                valueListenable: _favourites,
                builder: (context, favourites, _) {
                  final url = _url;
                  final starred = url != null && favourites.of(url) != null;
                  return Tooltip(
                    message: starred ? 'Remove from favourite GIFs' : 'Add to favourite GIFs',
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _toggle(starred),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            starred ? Icons.star_rounded : Icons.star_border_rounded,
                            size: 20,
                            color: starred ? const Color(0xFFFFC83D) : Colors.white,
                            semanticLabel: starred ? 'Remove from favourite GIFs' : 'Add to favourite GIFs',
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Opens the picker; gives the link of the GIF picked, or null. Holding (or right-clicking) a GIF makes it a
/// favourite, moves it to one of your folders, or makes it an emoji, yours or [server]'s.
Future<String?> pickGif(BuildContext context, Api api, {Group? server}) => showAppDialog<String>(
  context: context,
  builder: (context) => Dialog(
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.all(24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520, maxHeight: 600), child: _GifPicker(api, server: server)),
  ),
);

// GIPHY categories on the GIPHY tab: picking one searches GIPHY for it (answers are cached on the server, so they're cheap).
const _categories = [
  'Happy', 'LOL', 'Love', 'Sad', 'Yes', 'No', 'Wow', 'Thank you', 'Hi', 'Bye', 'Good night', 'Dance', 'Excited',
  'Angry', 'Sorry', 'Facepalm', 'Hug', 'Congrats', 'Applause', 'Confused', 'Bored', 'Scared', 'Cats', 'Dogs', 'Memes',
  'Gaming', 'Anime', 'Sports',
];

// One GIF in the grid: from GIPHY ([id] for its pings) or one of your favourites.
typedef _Tile = ({String? id, String url, String preview, String title, GifTile? tile});

/// The GIFs on their own, to sit where the keyboard was (on a phone): the one tapped goes to [onPick].
class GifPanel extends StatelessWidget {
  const GifPanel({super.key, required this.api, required this.onPick, this.server});
  final Api api;
  final ValueChanged<String> onPick;
  final Group? server;

  @override
  Widget build(BuildContext context) => _GifPicker(api, server: server, onPick: onPick);
}

/// A GIF of GIPHY's in the grid, straight from GIPHY.
///
/// Flutter's cache counts one small frame of it, not its file or its decoder, so it kept every GIF scrolled past, also
/// after the picker closed. Only the last ones out of view are kept, and what the picker opens with next time.
class _GiphyPreview extends StatefulWidget {
  _GiphyPreview(this.url) : super(key: ValueKey(url));
  final String url;

  // The first page of trending ones: always kept.
  static Set<String> _trending = {};
  // The others out of view, longest ago first.
  static final _hidden = <String>{};

  static void trendingAre(Set<String> urls) {
    _forget(_trending.difference(urls));
    _trending = urls;
  }

  /// The picker closed: only [next], what else it opens with, is still of use.
  static void closed(Set<String> next) => _forget(_hidden.difference(next));

  static void _forget(Iterable<String> urls) {
    for (final url in urls) {
      _hidden.remove(url);
      // One still shown somewhere stays there. With animations off, Flutter can count one that isn't as in use: that
      // goes too.
      PaintingBinding.instance.imageCache.evict(NetworkImage(url));
    }
  }

  @override
  State<_GiphyPreview> createState() => _GiphyPreviewState();
}

class _GiphyPreviewState extends State<_GiphyPreview> {
  @override
  void initState() {
    super.initState();
    _GiphyPreview._hidden.remove(widget.url);
  }

  @override
  void dispose() {
    if (!_GiphyPreview._trending.contains(widget.url)) {
      final hidden = _GiphyPreview._hidden..add(widget.url);
      final most = MemoryTrim.constrained ? 24 : 48; // one or two pages
      if (hidden.length > most) _GiphyPreview._forget(hidden.take(hidden.length - most).toList());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image.network(
    widget.url,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: mutedText),
  );
}

class _GifPicker extends StatefulWidget {
  const _GifPicker(this.api, {this.server, this.onPick});
  final Api api;
  final Group? server;

  /// Set in the keyboard-place panel: the GIF picked goes here instead of closing a dialog.
  final ValueChanged<String>? onPick;

  @override
  State<_GifPicker> createState() => _GifPickerState();
}

class _GifPickerState extends State<_GifPicker> {
  final search = TextEditingController();
  final scroll = ScrollController();

  // As in a chat: on a phone the GIFs hold still while they scroll (a dozen of them were decoded and drawn on top of the
  // list), and move again a moment after. With animations off they don't move anyway.
  bool _stillWhileScrolling = false;
  List<Gif> gifs = [];
  int? next = 0;
  bool loading = false;
  String? error;
  Timer? _typing;
  // Which search the shown GIFs are for: an answer for an older one is dropped.
  int _asked = 0;
  // What the GIPHY GIFs shown were searched for.
  String _searched = '';
  FavouriteGifs favourites = _favourites.value;
  String? tab = _lastTab;

  bool get onGiphy => tab == null;

  @override
  void initState() {
    super.initState();
    if (tab != null && tab!.isNotEmpty && !favourites.folders.any((f) => f.id == tab)) tab = '';
    scroll.addListener(() {
      if (_stillWhileScrolling) noteChatScrolled();
      if (onGiphy && scroll.position.extentAfter < 400) _more();
    });
    if (onGiphy) _more();
    unawaited(_loadFavourites());
  }

  @override
  void dispose() {
    _typing?.cancel();
    search.dispose();
    scroll.dispose();
    // It opens on this tab again (GIPHY's: with the trending ones).
    _GiphyPreview.closed({
      if (!onGiphy)
        for (final g in favourites.gifs.where((g) => tab!.isEmpty || g.folder == tab).take(24)) g.preview,
    });
    super.dispose();
  }

  Future<void> _loadFavourites() async {
    try {
      _show(await _keep(widget.api.favouriteGifs()));
    } catch (_) {
      // Shown as last loaded; GIPHY still works.
    }
  }

  void _show(FavouriteGifs value) {
    if (!mounted) return;
    setState(() {
      favourites = value;
      if (tab != null && tab!.isNotEmpty && !value.folders.any((f) => f.id == tab)) tab = '';
    });
  }

  Future<void> _change(Future<FavouriteGifs> Function() change) async {
    try {
      _show(await _keep(change()));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _open(String? to) {
    if (to == tab) return;
    _lastTab = to;
    setState(() => tab = to);
    if (scroll.hasClients) scroll.jumpTo(0);
    // Back on GIPHY after typing in your favourites: search for what's typed now.
    if (to == null && (gifs.isEmpty || search.text.trim() != _searched)) _research();
  }

  // Waits for typing to pause before searching, so each key press isn't a search. Favourites are filtered as you type.
  void _changed(String _) {
    _typing?.cancel();
    if (!onGiphy) {
      setState(() {});
      return;
    }
    _typing = Timer(const Duration(milliseconds: 350), _research);
  }

  void _research() {
    setState(() {
      gifs = [];
      next = 0;
      error = null;
      loading = false;
    });
    _more();
  }

  Future<void> _more() async {
    final offset = next;
    if (loading || offset == null) return;
    final asked = ++_asked;
    setState(() => loading = true);
    _searched = search.text.trim();
    try {
      final (found, after) = await widget.api.gifs(search.text, offset: offset);
      if (!mounted || asked != _asked) return;
      if (offset == 0 && _searched.isEmpty) {
        _GiphyPreview.trendingAre({for (final g in found) if (!g.preview.startsWith('/')) g.preview});
      }
      setState(() {
        gifs = [...gifs, ...found];
        next = after;
      });
      unawaited(widget.api.gifEvent('seen', [for (final g in found) g.id]));
    } catch (e) {
      if (mounted && asked == _asked) setState(() => error = e is ApiException ? e.message : e.toString());
    } finally {
      if (mounted && asked == _asked) setState(() => loading = false);
    }
  }

  // Searches GIPHY for a category ([word]), or shows trending ones (null).
  void _category(String? word) {
    _typing?.cancel();
    search.text = word ?? '';
    search.selection = TextSelection.collapsed(offset: search.text.length);
    if (scroll.hasClients) scroll.jumpTo(0);
    _research();
  }

  List<_Tile> get _tiles {
    if (onGiphy) return [for (final g in gifs) (id: g.id, url: g.url, preview: g.preview, title: g.title, tile: null)];
    final words = search.text.trim().toLowerCase();
    return [
      for (final g in favourites.gifs)
        if ((tab!.isEmpty || g.folder == tab) && (words.isEmpty || g.title.toLowerCase().contains(words)))
          (id: null, url: g.url, preview: g.preview, title: g.title, tile: g.tile),
    ];
  }

  void _pick(_Tile gif) {
    unawaited(widget.api.gifEvent('clicked', [gif.id ?? gif.url]));
    if (gif.tile case final tile?) LinkCards.instance.picked(widget.api, gif.preview, tile);
    if (widget.onPick != null) return widget.onPick!(gif.url);
    Navigator.pop(context, gif.url);
  }

  Future<void> _toggleFavourite(_Tile gif) => _change(
    () => favourites.of(gif.url) != null
        ? widget.api.unfavouriteGif(gif.url)
        : widget.api.favouriteGif(
            gif.url,
            preview: gif.preview,
            title: gif.title,
            // Starred while looking at a folder: it goes in that folder.
            folder: tab != null && tab!.isNotEmpty ? tab : null,
          ),
  );

  RelativeRect _at(Offset position) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    return RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size);
  }

  Future<void> _gifMenu(_Tile gif, Offset position) async {
    final favourite = favourites.of(gif.url);
    final picked = await showMenu<String>(
      popUpAnimationStyle: popupMotion(context),
      context: context,
      position: _at(position),
      items: [
        PopupMenuItem(value: 'star', child: Text(favourite == null ? 'Add to favourites' : 'Remove from favourites')),
        const PopupMenuItem(value: 'move', child: Text('Move to folder…')),
        // Only GIPHY's GIFs can be made emojis; any other favourite's preview comes through the server.
        if (!gif.preview.startsWith('/')) const PopupMenuItem(value: 'emoji', child: Text('Make it an emoji')),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'star':
        await _toggleFavourite(gif);
      case 'emoji':
        await addGifAsEmoji(context, gif.url, server: widget.server, title: gif.title);
      case 'move':
        final current = favourite?.folder;
        final to = await showMenu<String>(
          popUpAnimationStyle: popupMotion(context),
          context: context,
          position: _at(position),
          items: [
            for (final f in favourites.folders)
              CheckedPopupMenuItem(value: f.id, checked: favourite != null && current == f.id, child: Text(f.name)),
            CheckedPopupMenuItem(value: '', checked: favourite != null && current == null, child: const Text('No folder')),
            const PopupMenuDivider(),
            const PopupMenuItem(value: '+', child: Text('New folder…')),
          ],
        );
        if (!mounted || to == null) return;
        var folder = to.isEmpty ? null : to;
        if (to == '+') {
          folder = await _newFolder(open: false);
          if (folder == null) return;
        }
        await _change(
          () => widget.api.favouriteGif(gif.url, preview: gif.preview, title: gif.title, folder: folder, move: true),
        );
    }
  }

  /// Asks for a name and makes the folder; gives its id.
  Future<String?> _newFolder({bool open = true}) async {
    final name = await askText(context, title: 'New GIF folder', label: 'Name', action: 'Make', capitalize: true);
    if (name == null || !mounted) return null;
    try {
      final (value, id) = await widget.api.addGifFolder(name);
      _show(value);
      if (open) _open(id);
      return id;
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    }
  }

  Future<void> _folderMenu(GifFolder folder, Offset position) async {
    final picked = await showMenu<String>(
      popUpAnimationStyle: popupMotion(context),
      context: context,
      position: _at(position),
      items: const [
        PopupMenuItem(value: 'rename', child: Text('Rename')),
        PopupMenuItem(value: 'delete', child: Text('Delete folder')),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked == 'rename') {
      final name = await askText(
        context,
        title: 'Rename folder',
        label: 'Name',
        action: 'Rename',
        initial: folder.name,
        capitalize: true,
      );
      if (name != null) await _change(() => widget.api.renameGifFolder(folder.id, name));
    } else {
      final sure = await confirm(
        context,
        title: 'Delete ${folder.name}?',
        message: 'Its GIFs stay in your favourites.',
        action: 'Delete',
      );
      if (sure) await _change(() => widget.api.deleteGifFolder(folder.id));
    }
  }

  Widget _chip(String label, {IconData? icon, required bool selected, required VoidCallback onTap, void Function(Offset)? onMenu}) =>
      Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GestureDetector(
          onLongPressStart: onMenu == null ? null : (d) => onMenu(d.globalPosition),
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu(d.globalPosition),
          child: ChoiceChip(
            avatar: icon == null ? null : Icon(icon, size: 16),
            label: Text(label),
            selected: selected,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => onTap(),
          ),
        ),
      );

  String get _empty {
    if (onGiphy) return 'No GIFs found.';
    if (search.text.trim().isNotEmpty) return 'No favourites match that.';
    if (tab!.isEmpty) return 'No favourites yet. Tap the star on a GIF to keep it here.';
    return 'Nothing in this folder yet. Star a GIF while you’re here, or hold (right-click) a favourite to move it in.';
  }

  @override
  Widget build(BuildContext context) {
    _stillWhileScrolling = mobilePictures && !MediaQuery.disableAnimationsOf(context);
    final tiles = _tiles;
    final showLoading = onGiphy && loading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: TextField(
            controller: search,
            // In the keyboard-place panel the keyboard only comes up when you tap the search.
            autofocus: widget.onPick == null,
            onChanged: _changed,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              floatingLabelBehavior: FloatingLabelBehavior.never,
              hintText: onGiphy ? 'Search GIPHY' : 'Search your favourites',
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            children: [
              _chip('GIPHY', icon: Icons.gif_box_outlined, selected: onGiphy, onTap: () => _open(null)),
              _chip('Favourites', icon: Icons.star_rounded, selected: tab == '', onTap: () => _open('')),
              for (final f in favourites.folders)
                _chip(
                  f.name,
                  icon: Icons.folder_outlined,
                  selected: tab == f.id,
                  onTap: () => _open(f.id),
                  onMenu: (at) => _folderMenu(f, at),
                ),
              Tooltip(
                message: 'New folder',
                child: IconButton(
                  icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: _newFolder,
                ),
              ),
            ],
          ),
        ),
        if (onGiphy)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                _chip(
                  'Trending',
                  icon: Icons.trending_up_rounded,
                  selected: search.text.trim().isEmpty,
                  onTap: () => _category(null),
                ),
                for (final c in _categories)
                  _chip(
                    c,
                    selected: search.text.trim().toLowerCase() == c.toLowerCase(),
                    onTap: () => _category(c),
                  ),
              ],
            ),
          ),
        Flexible(
          child: onGiphy && error != null && gifs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: mutedText)),
                )
              : tiles.isEmpty && !showLoading
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_empty, textAlign: TextAlign.center, style: const TextStyle(color: mutedText)),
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
                  itemCount: tiles.length + (showLoading ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= tiles.length) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                    final gif = tiles[i];
                    final starred = favourites.of(gif.url) != null;
                    return Tooltip(
                      message: gif.title,
                      child: GestureDetector(
                        onLongPressStart: (d) => _gifMenu(gif, d.globalPosition),
                        onSecondaryTapUp: (d) => _gifMenu(gif, d.globalPosition),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _pick(gif),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ColoredBox(
                                  color: surfaceColor,
                                  // GIPHY's straight from GIPHY; any other GIF through the server.
                                  child: gif.preview.startsWith('/')
                                      ? LinkPicture(api: widget.api, path: gif.preview, tile: gif.tile)
                                      // Moves only while the app is the window in use: a picker left open kept the
                                      // app drawing behind another window.
                                      : WhileActive(stillWhileScrolling: _stillWhileScrolling, child: _GiphyPreview(gif.preview)),
                                ),
                                Positioned(
                                  top: 2,
                                  right: 2,
                                  child: Material(
                                    color: Colors.black45,
                                    shape: const CircleBorder(),
                                    child: InkWell(
                                      customBorder: const CircleBorder(),
                                      onTap: () => _toggleFavourite(gif),
                                      child: Padding(
                                        padding: const EdgeInsets.all(5),
                                        child: Icon(
                                          starred ? Icons.star_rounded : Icons.star_border_rounded,
                                          size: 18,
                                          color: starred ? const Color(0xFFFFC83D) : Colors.white,
                                          semanticLabel: starred ? 'Remove from favourites' : 'Add to favourites',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            onGiphy
                ? 'Star a GIF to keep it · Hold or right-click for more · Powered by GIPHY'
                : 'Hold or right-click a GIF to move it to a folder or make it an emoji',
            style: const TextStyle(fontSize: 11, color: mutedText),
          ),
        ),
      ],
    );
  }
}
