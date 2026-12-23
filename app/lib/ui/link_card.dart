// The cards under a message with web addresses in it, like Discord: the site, the page's title and description,
// and its picture. YouTube and Twitch videos get a big thumbnail with a play button; well-known sites (YouTube,
// Twitch, TikTok, Kick, Spotify, SoundCloud, Steam, GitHub, Reddit, X, Instagram, Discord) get their own colour.
// An address written inside <angle brackets> gets no card.
import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../main.dart';
import '../markdown.dart';
import '../picture_cache.dart';
import '../pictures.dart' show Pictures, pictureSizeOf;
import 'app_links.dart';
import 'gif_picker.dart' show GifFavouriteStar, forgetFavouriteGifs, isLoneGifLink;
import 'kept_links.dart';
import 'picture_full.dart';
import 'theme.dart';
import 'chat_preview.dart';
import 'settled.dart';

/// Cards (and their pictures) already fetched, kept for the next time the message is drawn.
class LinkCards {
  LinkCards._();
  static final instance = LinkCards._();
  static const _keepCards = 2000; // small (a title and a few words each)
  static const _keepPictures = 60;
  static const _keepPictureBytes = 24 << 20; // and no more than this in all (a big GIF is several MB)
  static const _keepSizes = 5000;

  final _cards = <String, Future<LinkPreview?>>{};
  final _pictures = <String, Future<Uint8List?>>{};
  final _pictureBytes = <String, int>{}; // the size of each one loaded
  bool _constrained = false;
  int get _budget => _constrained ? 4 << 20 : _keepPictureBytes;

  void setConstrained(bool value) {
    _constrained = value;
    if (value) _trimPictures();
  }

  /// URLs, previews and image dimensions belong to the previous account.
  void clear() {
    forgetFavouriteGifs(); // the stars on the GIFs here
    forgetCards();
  }

  /// As if the app had just started: only what's on the device is left (it goes with the chats kept there).
  @visibleForTesting
  void forgetCards() {
    _cards.clear();
    _asked.clear();
    _told.clear();
    _checking.clear();
    _last.clear();
    _sizes.clear();
    _broken.clear();
    forgetPictures();
  }

  // How links looked before the app was closed.
  final _last = KeptLinks();
  final _asked = <String, bool>{}; // whether the server had a card, for the links it was asked about since the app started
  final _told = <(String, bool), Object>{}; // what [shown] was told last
  final _checking = <String, Future<void>>{};

  /// Lets go of the pictures kept (iOS or Android said memory is low); ones on screen stay with their widget.
  void forgetPictures() {
    _standIns.clear();
    _pictures.clear();
    _pictureBytes.clear();
    Pictures.linkPictureBytes = 0;
  }

  /// Each picture's size (from its header), kept long after its bytes are let go: when it's fetched again (scrolled
  /// back to after many other GIFs), its place while loading is already its own size. A place of another size
  /// (16:9) that then changed when the picture came made the chat jump while scrolling.
  final _sizes = <String, (int, int)>{};

  (int, int)? sizeOf(String path) => _sizes[path];

  // Tie measurements to the actual response: a later download at the same
  // URL may have new dimensions. The weak key doesn't retain image data.
  final _dimensions = Expando<(int, int)>();

  (int, int)? dimensions(String path, Uint8List bytes) {
    final size = _dimensions[bytes] ?? pictureSizeOf(bytes);
    if (size == null) return null;
    _dimensions[bytes] = size;
    rememberSize(path, size);
    return size;
  }

  void rememberSize(String path, (int, int) size) {
    if (_sizes[path] == size) return;
    _sizes[path] = size;
    if (_sizes.length > _keepSizes) _sizes.remove(_sizes.keys.first);
  }

  Future<LinkPreview?> card(Api api, String url) {
    if (!_cards.containsKey(url)) {
      final kept = _last.of(api, url);
      if (kept?.card case final card?) {
        if (card.image case final image? when kept!.picture != null) _sizes[image] ??= kept.picture!;
        final shown = _cards[url] = settledWith<LinkPreview?>(card);
        _checking[url] = _check(api, url, card, shown).whenComplete(() => unawaited(_checking.remove(url)));
      }
    }
    return _remember(_cards, url, _keepCards, () => _ask(api, url));
  }

  Future<LinkPreview?> _ask(Api api, String url) async {
    final card = await api.linkPreview(url);
    _asked[url] = card != null;
    if (_asked.length > _keepCards) _asked.remove(_asked.keys.first);
    return card;
  }

  /// A kept card shows at once, and the server is asked for it all the same, as every time the app starts: what it says
  /// now goes in its place. Done once that's here ([checking]). (Who shows it has it kept again: see [shown].)
  Future<void> _check(Api api, String url, LinkPreview card, Future<LinkPreview?> shown) async {
    final now = await _ask(api, url).catchError((Object _) => null);
    if (now == null || !identical(_cards[url], shown)) return;
    if (jsonEncode(now.toJson()) != jsonEncode(card.toJson())) _cards[url] = settledWith<LinkPreview?>(now);
  }

  /// The kept card of [url] shows and the server is being asked for it: done when its answer is here.
  Future<void>? checking(String url) => _checking[url];

  /// How [url] looked before the app was closed, while its card isn't here yet. [gif]: as a message that's only this link.
  KeptLink? before(Api api, String url, {bool gif = false}) => _last.of(api, url, gif: gif);

  /// A message shows [card] of [url], drawn in [room], with its [picture]'s size once that's here. Kept for the next
  /// time the app starts: the card itself only if [readable], for a message in a server (as in [picture]), and only
  /// once the server said it again since the app started.
  void shown(Api api, String url, LinkPreview card, {required bool readable, required bool gif, LinkRoom? room}) {
    final picture = card.image == null ? null : _sizes[card.image];
    final live = _live(card.image);
    if (readable && !live) {
      if (_asked[url] != true) return;
      room = null; // the card itself says
    }
    final now = (card, picture, readable, room);
    if (_told[(url, gif)] == now) return;
    _told[(url, gif)] = now;
    if (_told.length > _keepCards) _told.remove(_told.keys.first);
    if (readable && !live) return _last.keepCard(api, url, card, picture);
    _last.keepRoom(api, url, gif: gif, picture: picture, room: room);
    if (readable) _last.forgetCard(api, url); // from before the stream began
  }

  /// The server has no card for [url] (unlike when it couldn't be asked).
  void none(Api api, String url, {required bool gif}) {
    if (_asked[url] == false) _last.keepNone(api, url, gif: gif);
  }

  /// The card asked for again, as the picture of the one kept ([failed]) didn't load: its address may be an old one the
  /// server no longer takes. Messages with the same link share the new card.
  Future<LinkPreview?> cardAgain(Api api, String url, Future<LinkPreview?> failed) {
    if (identical(_cards[url], failed)) _cards.remove(url);
    return _remember(_cards, url, _keepCards, () => _ask(api, url));
  }

  /// [keep]: also on this device, for a day. Only for messages in a server: these aren't scrambled there, so nothing of
  /// a DM or a group chat (also one that isn't known to be encrypted yet) is written down.
  Future<Uint8List?> picture(Api api, String path, {bool keep = false}) {
    final had = _pictures.remove(path);
    if (had != null) {
      _pictures[path] = had;
      return had;
    }
    final picture = keepSettled((keep ? _kept(api, path) : api.linkImage(path)).catchError((Object _) => null));
    _pictures[path] = picture;
    _trimPictures();
    unawaited(picture.then((bytes) {
      if (!identical(_pictures[path], picture)) return;
      if (bytes == null || (_constrained && bytes.length > _budget)) {
        _pictures.remove(path);
        return;
      }
      _pictureBytes[path] = bytes.length;
      Pictures.linkPictureBytes += bytes.length;
      _trimPictures();
    }));
    return picture;
  }

  // The tiles' copies of GIFs picked in the GIF picker, by the GIF's own path, until that is here.
  final _standIns = <String, (Uint8List, GifTile)>{};

  /// The favourite GIF at [path] was picked, to be sent. Where its [tile]'s copy was shown it isn't here itself yet: it's
  /// loaded right away, and the message shows that copy until then.
  void picked(Api api, String path, GifTile tile) {
    rememberSize(path, (tile.width, tile.height));
    if (_pictures.containsKey(path)) return;
    final shown = _pictures[tile.path];
    final bytes = shown == null ? null : settledValue<Uint8List?>(shown);
    if (bytes != null) _standIns[path] = (bytes, tile);
    unawaited(picture(api, path).whenComplete(() => _standIns.remove(path)));
  }

  // A link picture may be kept a day, as the server tells browsers. Its place there goes by the picture's own address: the
  // signature in [path] can change. A live stream's picture changes all the time.
  static const _keptFor = Duration(days: 1);
  static const _keptBytes = 8 << 20;
  static final _changing = RegExp(r'_live\.jpg\?t=|/live_user_');
  static String? _keptAs(String path) {
    final url = Uri.tryParse(path)?.queryParameters['u'];
    return url == null || _changing.hasMatch(url) ? null : 'link:$url';
  }

  static bool _live(String? path) => _changing.hasMatch(Uri.tryParse(path ?? '')?.queryParameters['u'] ?? '');

  final _writing = Expando<Future<void>>(); // by the bytes being written
  final _fromDevice = Expando<bool>();
  final _broken = <String>{}; // couldn't be drawn: not read or kept again

  Future<Uint8List?> _kept(Api api, String path) async {
    final key = _keptAs(path);
    if (key == null || _broken.contains(key)) return api.linkImage(path);
    final (server, session) = (api.baseUrl, api.token);
    final kept = await cachedPicture(server, key, chat: true);
    final since = int.tryParse(kept?.$2 ?? '');
    if (kept != null && since != null) {
      final age = DateTime.now().millisecondsSinceEpoch - since; // (below 0: the clock was put back)
      if (age >= 0 && age < _keptFor.inMilliseconds) {
        _fromDevice[kept.$1] = true;
        return kept.$1;
      }
    }
    final bytes = await api.linkImage(path);
    // Not after signing out or in as someone else meanwhile.
    if (bytes != null && bytes.length <= _keptBytes && pictureSizeOf(bytes) != null &&
        session != null && api.token == session && api.baseUrl == server) {
      final now = '${DateTime.now().millisecondsSinceEpoch}';
      _writing[bytes] = cachePicture(server, key, bytes, version: now, chat: true);
    }
    return bytes;
  }

  /// [bytes] of [path] couldn't be drawn: not kept on this device, and if it came from there, fetched anew next time.
  void broken(Api api, String path, Uint8List bytes) {
    final key = _keptAs(path);
    if (key == null || !_broken.add(key)) return;
    final server = api.baseUrl;
    unawaited((_writing[bytes] ?? Future.value()).then((_) => uncachePicture(server, key, chat: true)));
    if (_fromDevice[bytes] != true || _pictureBytes[path] != bytes.length) return;
    _pictures.remove(path);
    Pictures.linkPictureBytes -= _pictureBytes.remove(path) ?? 0;
  }

  void _trimPictures() {
    while (_pictures.length > (_constrained ? 0 : 1) &&
        (_pictures.length > _keepPictures || Pictures.linkPictureBytes > _budget)) {
      final oldest = _pictures.keys.first;
      _pictures.remove(oldest);
      Pictures.linkPictureBytes -= _pictureBytes.remove(oldest) ?? 0;
    }
  }

  static Future<T?> _remember<T>(Map<String, Future<T?>> map, String key, int keep, Future<T?> Function() load) {
    final had = map.remove(key);
    final value = had ?? keepSettled(load().catchError((Object _) => null));
    map[key] = value; // most recently used last
    if (had == null) {
      unawaited(value.then((v) {
        if (v == null && identical(map[key], value)) map.remove(key);
      }));
    }
    while (map.length > keep) {
      map.remove(map.keys.first);
    }
    return value;
  }

  static final _links = RegExp(r'(<)?(https?://[^\s<>"]+[^\s<>".,;:!?)\]])', caseSensitive: false);

  /// The addresses in [text] that get a card: at most three, each once, and not ones inside angle brackets or `code`,
  /// or hidden in a spoiler.
  static List<String> linksIn(String text) {
    if (!_links.hasMatch(text)) return const [];
    final found = <String>[];
    for (final words in hasMarkdown(text) ? _shown(text) : [text]) {
      for (final m in _links.allMatches(words)) {
        if (m[1] != null) continue;
        final url = m[2]!;
        if (!found.contains(url)) found.add(url);
        if (found.length == 3) return found;
      }
    }
    return found;
  }

  // As the message shows them: the marks around an address (**, _, ||) aren't part of it.
  static Iterable<String> _shown(String text) sync* {
    for (final block in parseBlocks(text)) {
      final lines = switch (block) {
        MdWords(:final lines) || MdQuote(:final lines) => lines.map((l) => l.text),
        MdFold(:final title, :final lines) => [title, ...lines.map((l) => l.text)],
        MdCode() => const <String>[],
      };
      if (block is MdCode) yield block.code;
      for (final line in lines) {
        var before = '';
        for (final run in parseInline(line)) {
          // An address is a run of its own, so the < before it is at the end of the last one.
          if (!run.code && run.spoiler == null) yield before.endsWith('<') ? '<${run.text}' : run.text;
          before = run.code ? '' : run.text;
        }
      }
    }
  }
}

/// The cards for the addresses in a message's [text].
class LinkCardList extends StatelessWidget {
  const LinkCardList({super.key, required this.api, required this.text, this.keep = false, this.orElse});
  final Api api;
  final String text;
  final bool keep; // the pictures on this device too, see [LinkCards.picture]

  /// Shown instead when the (only) link has no card, e.g. a GIF link whose words are hidden.
  final Widget? orElse;

  @override
  Widget build(BuildContext context) {
    final links = LinkCards.linksIn(text);
    if (links.isEmpty) return const SizedBox.shrink();
    final state = AppScope.of(context);
    final gif = isLoneGifLink(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final url in links)
          // Invite and friend links get a card with a button to join or add, instead of a web page's card.
          switch (appLinkOf(url, api)) {
            final link? => AppLinkCard(state: state, link: link, key: ValueKey(url)),
            null => _LinkCard(api: api, url: url, keep: keep, orElse: orElse, gif: gif, key: ValueKey(url)),
          },
      ],
    );
  }
}

class _LinkCard extends StatefulWidget {
  const _LinkCard({super.key, required this.api, required this.url, required this.keep, this.orElse, this.gif = false});
  final Api api;
  final String url;
  final bool keep;
  final Widget? orElse;
  final bool gif; // the message is only a GIF's link

  @override
  State<_LinkCard> createState() => _LinkCardState();
}

class _LinkCardState extends State<_LinkCard> {
  late Future<LinkPreview?> card;

  bool _pictureFailed = false;
  bool _again = false; // a GIF that didn't load is tried once more, with a new card

  // Still nothing: its link shows, and it's asked for a few more times. A moment without a connection, or a busy
  // server, otherwise left the link there until the chat was opened again. (The last one is after the couple of minutes
  // a server remembers a picture it couldn't get.)
  static const _later = [Duration(seconds: 2), Duration(seconds: 10), Duration(seconds: 130)];
  int _tries = 0;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _use(LinkCards.instance.card(widget.api, widget.url));
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  // How it looked before the app was closed: that room is held for it until its card is here.
  KeptLink? _before;

  void _use(Future<LinkPreview?> next) {
    final links = LinkCards.instance;
    card = next;
    final here = settledValue(next);
    if (here == null) {
      _before ??= links.before(widget.api, widget.url, gif: widget.gif);
    } else if (links.checking(widget.url) case final checked?) {
      unawaited(checked.then((_) {
        final now = links._cards[widget.url]; // null: signed out meanwhile
        if (!mounted || !identical(card, next) || now == null) return;
        identical(now, next) ? _noteShown(here) : setState(() => _use(now));
      }));
    }
    unawaited(next.then((c) {
      if (!mounted || !identical(card, next)) return;
      if (c != null) return _noteShown(c);
      links.none(widget.api, widget.url, gif: widget.gif);
      if (widget.gif) _tryLater();
    }));
  }

  // For the next time the app starts.
  LinkRoom? _room;
  void _noteShown(LinkPreview card) =>
      LinkCards.instance.shown(widget.api, widget.url, card, readable: widget.keep, gif: widget.gif, room: _room);

  void _tryLater() {
    if (!mounted || _tries == _later.length || (_retry?.isActive ?? false)) return;
    _retry = Timer(_later[_tries++], _tryNow);
  }

  // The link stays until the whole GIF is here.
  Future<void> _tryNow() async {
    final links = LinkCards.instance;
    final next = links.cardAgain(widget.api, widget.url, card);
    final path = (await next)?.image;
    if (!mounted) return;
    final came = path != null && await links.picture(widget.api, path, keep: widget.keep) != null;
    if (!mounted) return;
    if (!came) return _tryLater();
    setState(() {
      card = next;
      _pictureFailed = false;
    });
  }

  // Image errors can arrive during build. Replace the whole GIF so the link
  // isn't clipped to the failed image's dimensions or wired to its viewer.
  // One that came but can't be drawn ([broken]) won't be any better later.
  void _gifFailed(Future<LinkPreview?> failed, {required bool broken}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pictureFailed || !identical(card, failed)) return;
      setState(() {
        if (_again) {
          _pictureFailed = true;
          if (!broken) _tryLater();
        } else {
          _again = true;
          _use(LinkCards.instance.cardAgain(widget.api, widget.url, card));
        }
      });
    });
  }

  void _open() => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication);

  /// A GIF's (or a picture's) link: the picture big, with the link a button away.
  void _openBig(Uint8List bytes) => showPictureFull(context, bytes, api: widget.api, link: widget.url);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ObjectKey(card), // another try starts empty, not with the last one's card
    future: card,
    initialData: settledValue(card),
    builder: (context, snapshot) {
      final c = snapshot.data;
      final shown = card;
      if (c == null || _pictureFailed) {
        final orElse = widget.orElse;
        if (snapshot.connectionState == ConnectionState.done) return orElse ?? const SizedBox.shrink();
        if (_pictureFailed) return const SizedBox.shrink();
        // The room it takes, from the start, or the messages above it would jump up when its card is here, just after
        // the chat opened. A GIF nearly always comes: as wide as most are, if its size isn't known. Many pages have no
        // card, so only one that had one before.
        if (widget.gif) {
          return _before?.none ?? false
              ? orElse ?? const SizedBox.shrink()
              : _bare(_emptyPicture(context, _before?.picture, radius: 8));
        }
        return _before?.room == null ? const SizedBox.shrink() : EmptyRoom(_before!.room!);
      }
      if ((c.image, _before?.picture) case (final path?, final size?) when LinkCards.instance.sizeOf(path) == null) {
        LinkCards.instance.rememberSize(path, size);
      }
      // A GIF's link shows only the GIF, never a page's card (title, words), whatever the site answered.
      if ((c.imageOnly || widget.gif) && c.image != null) {
        // Tapped, it opens big (to save or copy it), not the link: the big view has a button for the link.
        final picture = _bare(
          widget.gif
              ? GifFavouriteStar(
                  api: widget.api,
                  url: widget.url,
                  child: _Picture(
                    api: widget.api,
                    path: c.image!,
                    keep: widget.keep,
                    onTapPicture: _openBig,
                    radius: 8,
                    onFailure: (broken) => _gifFailed(shown, broken: broken),
                    onSize: () => _noteShown(c),
                  ),
                )
              : _Picture(
                  api: widget.api,
                  path: c.image!,
                  keep: widget.keep,
                  onTapPicture: _openBig,
                  radius: 8,
                  onSize: () => _noteShown(c),
                ),
        );
        return widget.gif ? picture : _measured(c, picture);
      }
      return _measured(c, Padding(padding: const EdgeInsets.only(top: 6), child: _card(c)));
    },
  );

  Widget _measured(LinkPreview c, Widget child) => MeasuredRoom(
    onRoom: (room) {
      if (room == _room) return;
      _room = room;
      _noteShown(c);
    },
    child: child,
  );

  /// A picture without a card around it.
  Widget _bare(Widget picture) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 400, maxHeight: 320), child: picture),
  );

  Widget _card(LinkPreview c) {
    final bar = Color(c.color ?? accent.toARGB32());
    final small = c.image != null && !c.large;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.brand != null)
              Padding(padding: const EdgeInsets.only(right: 6), child: _BrandMark(c.brand!, color: bar))
            else if (c.icon != null)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: SizedBox.square(dimension: 16, child: _Picture(api: widget.api, path: c.icon!, keep: widget.keep, radius: 3, quiet: true)),
              ),
            Flexible(
              child: Text(
                c.site,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: mutedText, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        if (c.author != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(c.author!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
        if (c.title != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              onTap: _open,
              child: Text(
                c.title!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF6CB6FF), height: 1.25),
              ),
            ),
          ),
        if (c.description != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              c.description!,
              maxLines: c.large ? 3 : 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, color: mutedText, height: 1.3),
            ),
          ),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 432),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          children: [
            Container(
              color: Colors.black.withValues(alpha: .24),
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (small)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: words), // the picture sits at the right edge
                        const SizedBox(width: 12),
                        SizedBox.square(
                          dimension: 76,
                          child: _Picture(api: widget.api, path: c.image!, keep: widget.keep, onTap: _open, radius: 6, cover: true),
                        ),
                      ],
                    )
                  else
                    words,
                  if (c.image != null && c.large)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: c.video
                          ? AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _Picture(api: widget.api, path: c.image!, keep: widget.keep, onTap: _open, radius: 6, cover: true),
                                  Center(child: _PlayButton(onTap: _open, color: bar)),
                                ],
                              ),
                            )
                          : ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 300),
                              child: _Picture(
                                api: widget.api,
                                path: c.image!,
                                keep: widget.keep,
                                onTap: _open,
                                radius: 6,
                                onSize: () => _noteShown(c),
                              ),
                            ),
                    ),
                ],
              ),
            ),
            Positioned(left: 0, top: 0, bottom: 0, width: 4, child: ColoredBox(color: bar)),
          ],
        ),
      ),
    );
  }
}

/// A link card's picture, fetched through the server. Decoded at the size it's shown (not full size), so big
/// pictures don't use much memory or slow scrolling.
/// A picture from a link card's address on the server (e.g. a favourite GIF that isn't GIPHY's), covering its box.
class LinkPicture extends StatefulWidget {
  const LinkPicture({super.key, required this.api, required this.path, this.tile});
  final Api api;
  final String path;
  final GifTile? tile; // a smaller copy of it, shown where that has pixels enough

  @override
  State<LinkPicture> createState() => _LinkPictureState();
}

class _LinkPictureState extends State<LinkPicture> {
  // Chosen once: it would start again if it changed while it's shown (its copy only now made, or it's here itself now).
  String? _chosen;

  @override
  void didUpdateWidget(LinkPicture old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _chosen = null;
  }

  String _choose(Size box) {
    final tile = widget.tile;
    if (tile == null || LinkCards.instance._pictures.containsKey(widget.path)) return widget.path;
    final across = math.max(box.width, box.height * tile.width / tile.height) * MediaQuery.devicePixelRatioOf(context);
    return across <= GifTile.pixels ? tile.path : widget.path;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _Picture(api: widget.api, path: _chosen ??= _choose(box.biggest), cover: true),
  );
}

class _Picture extends StatelessWidget {
  const _Picture({
    required this.api,
    required this.path,
    this.keep = false,
    this.onTap,
    this.onFailure,
    this.onSize,
    this.onTapPicture,
    this.radius = 0,
    this.cover = false,
    this.quiet = false,
  });
  final Api api;
  final String path;
  final bool keep; // see [LinkCards.picture]
  final VoidCallback? onTap;
  final void Function(bool broken)? onFailure; // it didn't come, or (broken) can't be drawn
  final VoidCallback? onSize; // its size wasn't known, or was another (see [LinkCards.sizeOf])
  final void Function(Uint8List bytes)? onTapPicture; // instead of [onTap]: given the picture
  final double radius;
  final bool cover;
  final bool quiet; // a small icon: nothing at all while loading or if missing

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final width = quiet ? (ratio * 16).round() : _across(context);
    return PreviewBytes(
      key: ValueKey((api, path)),
      available: LinkCards.instance._pictures.containsKey(path),
      load: () => LinkCards.instance.picture(api, path, keep: keep),
      builder: (context, snapshot) {
        final whole = snapshot.data;
        final standIn = whole != null || cover || snapshot.connectionState == ConnectionState.done
            ? null
            : LinkCards.instance._standIns[path];
        final bytes = whole ?? standIn?.$1;
        if (bytes == null) {
          if (snapshot.connectionState == ConnectionState.done) onFailure?.call(false);
          if (quiet || snapshot.connectionState == ConnectionState.done) return const SizedBox.shrink();
          // Loading again (it was seen before): the place it will take, so nothing moves when it comes.
          return _emptyPicture(context, cover ? null : LinkCards.instance.sizeOf(path), radius: radius);
        }
        final known = LinkCards.instance.sizeOf(path);
        final natural = switch (standIn?.$2) {
          final tile? => (tile.width, tile.height),
          _ => quiet ? null : LinkCards.instance.dimensions(path, bytes),
        };
        if (standIn == null && natural != null && natural != known) onSize?.call();
        Widget decode(int pixels) => chatPreviewImage(
          bytes,
          pixels,
          fit: cover ? BoxFit.cover : BoxFit.contain,
          errorBuilder: (_, _, _) {
            if (standIn != null) return const SizedBox.shrink();
            if (keep) LinkCards.instance.broken(api, path, bytes);
            onFailure?.call(true);
            return const SizedBox.shrink();
          },
        );
        Widget image = natural == null
            ? decode(width)
            : LayoutBuilder(builder: (_, box) {
                final heightAsWidth = box.maxHeight * natural.$1 / natural.$2;
                final across = cover ? math.max(box.maxWidth, heightAsWidth) : math.min(box.maxWidth, heightAsWidth);
                return decode(across.isFinite ? (across * ratio).ceil().clamp(1, width) : width);
              });
        // Not filling a box of its own (a big picture under a card, a GIF): it takes the size it's drawn at from the
        // first frame, read from its header. Otherwise it was 0 high until decoded a frame or more later, then grew
        // up to 300, which pushed the whole chat along: a jump each time the card scrolled into view.
        if (!cover && natural != null) {
          image = _naturalSize(image, natural, width);
        }
        if (radius > 0) image = ClipRRect(borderRadius: BorderRadius.circular(radius), child: image);
        final tap = onTapPicture == null ? onTap : () => onTapPicture!(bytes);
        if (tap == null) return image;
        // (A stand-in can't be opened. Its widgets are the same ones, so the GIF itself is drawn right over it.)
        return MouseRegion(
          cursor: standIn != null ? MouseCursor.defer : onTapPicture == null ? SystemMouseCursors.click : SystemMouseCursors.zoomIn,
          child: GestureDetector(onTap: standIn != null ? null : tap, child: image),
        );
      },
    );
  }
}

/// How many pixels across a link's picture is decoded at most.
int _across(BuildContext context) => (MediaQuery.devicePixelRatioOf(context) * 420).round();

/// The place a picture takes while it's on its way: its own size, if that's [known].
Widget _emptyPicture(BuildContext context, (int, int)? known, {required double radius}) {
  const empty = ColoredBox(color: Color(0x14FFFFFF));
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: known == null ? const AspectRatio(aspectRatio: 16 / 9, child: empty) : _naturalSize(empty, known, _across(context)),
  );
}

/// [child] at a picture's own shape, decoded at most [width] across and never made bigger.
Widget _naturalSize(Widget child, (int, int) size, int width) {
  final (w, h) = size;
  final across = math.min(w, width);
  return ConstrainedBox(
    constraints: BoxConstraints(maxWidth: across.toDouble(), maxHeight: h * across / w),
    child: AspectRatio(aspectRatio: w / h, child: child),
  );
}

/// The round play button on a video's thumbnail.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onTap, required this.color});
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .62),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white24),
        ),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 38),
      ),
    ),
  );
}

/// A small mark for well-known sites, in their colour.
class _BrandMark extends StatelessWidget {
  const _BrandMark(this.brand, {required this.color});
  final String brand;
  final Color color;

  static const _icons = <String, IconData>{
    'youtube': Icons.smart_display_rounded,
    'twitch': Icons.live_tv_rounded,
    'kick': Icons.live_tv_rounded,
    'tiktok': Icons.music_video_rounded,
    'spotify': Icons.graphic_eq_rounded,
    'soundcloud': Icons.cloud_rounded,
    'steam': Icons.sports_esports_rounded,
    'github': Icons.code_rounded,
    'reddit': Icons.forum_rounded,
    'x': Icons.alternate_email_rounded,
    'instagram': Icons.photo_camera_rounded,
    'discord': Icons.headset_mic_rounded,
  };

  @override
  Widget build(BuildContext context) => Icon(_icons[brand] ?? Icons.link_rounded, size: 16, color: color);
}
