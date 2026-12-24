// Pictures sent in chats: getting one ready to send (big photos are made smaller), and keeping the ones already
// downloaded so scrolling back doesn't load them again.
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'core/core.dart';
import 'api.dart';
import 'avatars.dart' show isGif;
import 'moving_picture.dart' show jpegOf;
import 'picked_files.dart' show startOf;
import 'ui/settled.dart';

/// The pictures loaded lately, by id, and copies of them at the width a chat shows them, by id and width (the newest
/// [_keep] of them, and no more than [_keepBytes] in all).
class Pictures {
  Pictures._();
  static final instance = Pictures._();
  static const _keep = 80;
  // Encoded files have a separate budget from Flutter’s decoded image cache.
  static final _keepBytes =
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android)
      ? 16 << 20
      : !kIsWeb && defaultTargetPlatform == TargetPlatform.windows ? 20 << 20 : 30 << 20;

  // Keep the smaller cap in force for downloads completing after a trim.
  bool _constrained = false;
  void setConstrained(bool value) {
    _constrained = value;
    if (value) trimBackground();
  }

  final _loaded = <String, Future<Uint8List?>>{};
  final _sizes = <String, int>{};
  final _gifs = <String>{}; // ids of the loaded ones that are GIFs

  /// Lets go of every picture kept (iOS or Android said memory is low): ones on screen are held by their own widget,
  /// the rest download again when they're next shown.
  void forget() {
    _loaded.clear();
    _sizes.clear();
    _bytes = 0;
    _gifs.clear();
  }

  /// The picture files kept now (not decoded), in bytes; for the performance report.
  int get keptBytes => _bytes;
  int _bytes = 0;

  /// Link cards' pictures kept now (ui/link_card.dart keeps them; counted here for the performance report).
  static int linkPictureBytes = 0;

  /// Whether the picture [id], once loaded, is a GIF.
  bool isGif(String id) => _gifs.contains(id);

  /// Includes in-flight loads that a preview can join without new network work.
  bool has(String id) => _loaded.containsKey(id);

  /// The picture itself, as it was sent.
  Future<Uint8List?> load(Api api, ChatPicture sent) => _load(sent.id, () => api.picture(sent));

  /// [sent] to show in a chat [width] pixels across: a copy that wide (see [isCopy]), or the picture itself when that's
  /// here already, is encrypted, or isn't bigger.
  Future<Uint8List?> preview(Api api, ChatPicture sent, int width) {
    final id = sent.id;
    if (_loaded.containsKey(id) || !_hasCopies(sent, width)) return load(api, sent);
    final key = '$id@$width';
    late final Future<Uint8List?> picture;
    return picture = _load(key, () async {
      final (bytes, copy) = await api.picturePreview(sent, width);
      if (bytes == null) return null;
      if (copy) {
        _copies[bytes] = true;
      } else if (identical(_loaded[key], picture)) {
        // The picture itself: kept as that, for whoever asks for it next.
        _loaded.remove(key);
        _loaded.putIfAbsent(id, () => keepSettled(Future<Uint8List?>.value(bytes)));
        _record(id, bytes);
      }
      return bytes;
    });
  }

  static bool _hasCopies(ChatPicture sent, int width) =>
      !sent.video && sent.enc == null && (sent.width > width || sent.height > 1600);

  /// Whether [preview] has something here, or on its way.
  bool hasPreview(ChatPicture sent, int width) =>
      _loaded.containsKey(sent.id) || _loaded.containsKey('${sent.id}@$width');

  static final _copies = Expando<bool>();

  /// Whether [bytes] are only a picture's copy, as wide as a chat shows it: never to save, copy or send on.
  static bool isCopy(Uint8List bytes) => _copies[bytes] ?? false;

  /// A copy of the picture [id] that's here, to show while the picture itself is on its way.
  Uint8List? copyOf(String id) {
    for (final MapEntry(:key, :value) in _loaded.entries) {
      if (key.startsWith('$id@')) return settledValue<Uint8List?>(value);
    }
    return null;
  }

  Future<Uint8List?> _load(String key, Future<Uint8List?> Function() load) {
    final had = _loaded.remove(key);
    final picture = had ?? keepSettled(load().catchError((Object _) => null));
    _loaded[key] = picture;
    // A failed download is tried again next time.
    if (had == null) {
      unawaited(
        picture.then((bytes) {
          if (!identical(_loaded[key], picture)) return;
          bytes == null ? _loaded.remove(key) : _record(key, bytes);
        }),
      );
    }
    _trim();
    return picture;
  }

  void _record(String key, Uint8List bytes) {
    if (pictureType(bytes) == 'image/gif') _gifs.add(key);
    _recordSize(key, bytes.length);
  }

  /// One you just sent: it's already here, so it needn't be downloaded.
  void put(String id, Uint8List bytes) {
    _loaded.remove(id);
    _loaded[id] = keepSettled(Future.value(bytes));
    if (pictureType(bytes) == 'image/gif') {
      _gifs.add(id);
    } else {
      _gifs.remove(id);
    }
    _recordSize(id, bytes.length);
  }

  void _recordSize(String id, int size) {
    _bytes += size - (_sizes[id] ?? 0);
    _sizes[id] = size;
    _trim();
  }

  /// Forgets the oldest until there are at most [_keep], of at most [_keepBytes] (the newest always stays).
  void _trim() {
    if (_constrained) {
      trimBackground();
      return;
    }
    if (_loaded.length <= 1 || (_loaded.length <= _keep && _bytes <= _keepBytes)) return;
    _evict(_keep, _keepBytes, _loaded.keys.last);
  }

  /// Retain a small warm cache after a long background stay.
  /// Widgets own their displayed bytes. Pending downloads can still finish.
  void trimBackground() => _evict(20, 4 << 20, null);

  void _evict(int count, int limit, String? newest) {
    final remove = evictionKeys(_loaded, _bytes, count, limit, (id, _) {
      if (id == newest) return -1;
      return _sizes[id] ?? (newest == null ? -1 : 0);
    });
    for (final oldest in remove) {
      _loaded.remove(oldest);
      _gifs.remove(oldest);
      _bytes -= _sizes.remove(oldest) ?? 0;
    }
  }
}

/// A picture's width and height from its header (PNG, GIF, JPEG, WebP), turned the way a JPEG says it's shown; null
/// when it can't tell. Read at once, without decoding it, so a picture can take its place before it's drawn.
(int, int)? pictureSizeOf(Uint8List bytes) {
  // Fixed-size formats only need a handful of reads. JPEG segments are
  // variable length, so try a small prefix before walking long metadata.
  final type = pictureType(bytes);
  if (type == 'image/jpeg') {
    final header = CoreOp.picture.bytes(Uint8List.sublistView(bytes, 0, min(bytes.length, 4096)));
    if (header != null && (header[1] != 0 || bytes.length <= 4096)) return _sized(header[1], header[2]);
  }
  final data = ByteData.sublistView(bytes);
  final n = bytes.length;
  switch (type) {
    case 'image/png':
      return n < 24 ? null : _sized(data.getUint32(16), data.getUint32(20));
    case 'image/gif':
      return n < 10 ? null : _sized(data.getUint16(6, Endian.little), data.getUint16(8, Endian.little));
    case 'image/webp':
      if (n < 30) return null;
      final chunk = String.fromCharCodes(bytes, 12, 16);
      if (chunk == 'VP8X') return _sized((data.getUint32(24, Endian.little) & 0xFFFFFF) + 1, (data.getUint32(26, Endian.little) >> 8) + 1);
      if (chunk == 'VP8L') {
        final bits = data.getUint32(21, Endian.little);
        return _sized((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
      }
      if (chunk == 'VP8 ') return _sized(data.getUint16(26, Endian.little) & 0x3FFF, data.getUint16(28, Endian.little) & 0x3FFF);
      return null;
    case 'image/jpeg':
      var turned = false;
      var i = 2;
      while (i + 9 < n) {
        if (bytes[i] != 0xFF) return null;
        final marker = bytes[i + 1];
        if (marker == 0xFF) {
          i++; // padding
          continue;
        }
        final length = data.getUint16(i + 2);
        // Exif (APP1): orientations 5 to 8 are turned a quarter, so width and height swap.
        if (marker == 0xE1 && String.fromCharCodes(bytes, i + 4, i + 8) == 'Exif') {
          final o = _exifOrientation(data, i + 10, i + 2 + length);
          turned = o != null && o >= 5 && o <= 8;
        }
        // Start of frame (any kind but DHT, JPG and DAC, which share the range).
        if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
          final height = data.getUint16(i + 5), width = data.getUint16(i + 7);
          return turned ? _sized(height, width) : _sized(width, height);
        }
        i += 2 + length;
      }
      return null;
  }
  return null;
}

/// The kinds of picture the app shows in a chat, which a file sent there can be too.
const shownPictureTypes = {'image/png', 'image/jpeg', 'image/webp', 'image/gif'};

/// The most a picture sent as a file can be to show in the chat by itself (as pictures are); a bigger one stays a
/// file to download.
const maxShownFileBytes = maxPictureBytes;

/// The width and height of a picture sent as a file, or null when it can't be shown in the chat: not a picture
/// whatever its name says, or so many pixels (sent as it is, not made smaller) that opening it could use up a
/// phone's memory.
(int, int)? shownFileSize(Uint8List bytes) {
  final size = pictureSizeOf(bytes);
  return size == null || size.$1 * size.$2 > 50000000 ? null : size;
}

(int, int)? _sized(int width, int height) => width > 0 && height > 0 ? (width, height) : null;

/// The Exif orientation (1 to 8) in the TIFF block from [start] to [end], or null.
int? _exifOrientation(ByteData data, int start, int end) {
  if (end > data.lengthInBytes || start + 8 > end) return null;
  final order = data.getUint16(start) == 0x4949 ? Endian.little : Endian.big;
  final ifd = start + data.getUint32(start + 4, order);
  if (ifd + 2 > end) return null;
  final count = data.getUint16(ifd, order);
  for (var k = 0; k < count; k++) {
    final entry = ifd + 2 + k * 12;
    if (entry + 12 > end) return null;
    if (data.getUint16(entry, order) == 0x0112) return data.getUint16(entry + 8, order);
  }
  return null;
}

/// What kind of picture [bytes] are, from their first bytes (null if not a PNG, JPEG, WebP or GIF).
String? pictureType(Uint8List bytes) {
  if (bytes.length < 3) return null;
  if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return 'image/jpeg';
  if (bytes.length < 4) return null;
  final header = ByteData.sublistView(bytes);
  switch (header.getUint32(0)) {
    case 0x47494638: // GIF8
      return 'image/gif';
    case 0x89504e47:
      return 'image/png';
    case 0x52494646: // RIFF ... WEBP
      if (bytes.length >= 12 && header.getUint32(8) == 0x57454250) return 'image/webp';
  }
  return null;
}

/// Whether a picture is a WebP that moves: an extended one (VP8X) says so in its flags.
bool isMovingWebp(Uint8List bytes) =>
    bytes.length > 20 && pictureType(bytes) == 'image/webp' && String.fromCharCodes(bytes, 12, 16) == 'VP8X' && bytes[20] & 2 != 0;

/// The most a picture sent can be.
const maxPictureBytes = 20 * 1024 * 1024; // what the server takes
const _keepAsIs = 2 * 1024 * 1024;
const _keepMoving = 10 * 1024 * 1024; // what a story takes

ApiException pictureTooBig() => ApiException(413, 'That picture is too big (20 MB at most).');

/// Whether a file is a GIF, from how it starts ([startOf]).
bool startsAsGif(Uint8List start) => isGif(start) && pictureSizeOf(start) != null;

/// What's in [file], a picture that was chosen. Null for a GIF of more than [most] bytes, which isn't read: a GIF goes up
/// as it is, so that one can't, and a phone may not have the memory for it. Anything else is made smaller first, however
/// big it is.
Future<Uint8List?> readPicture(XFile file, {int most = maxPictureBytes}) async =>
    await file.length() > most && startsAsGif(await startOf(file)) ? null : await file.readAsBytes();

/// Gets a picture ready to send. Small enough ones (and GIFs, so they stay animated) are sent as they are; bigger
/// ones are drawn again: photos as a JPEG at most 2048 pixels across, the rest as a PNG of at most 1600. A WebP that moves
/// may be longer before it's drawn again, as only a still picture is left of it then.
///
/// Other kinds the app can open (a BMP, which is how Windows' clipboard hands over a screenshot) are turned into a PNG.
Future<OutgoingPicture> preparePicture(Uint8List bytes) async {
  final type = pictureType(bytes);
  if (type == null) bytes = _opaqueBmp(bytes);
  // From its header when it has one: decoding the whole photo just to learn its size took the phone a moment and
  // tens of MB for nothing.
  final (width, height) = (type == null ? null : pictureSizeOf(bytes)) ?? await _sizeOf(bytes, unknown: type == null);
  final keep = isMovingWebp(bytes) ? _keepMoving : _keepAsIs;
  if (type != null && (type == 'image/gif' || (bytes.length <= keep && max(width, height) <= 2560))) {
    if (bytes.length > maxPictureBytes) throw pictureTooBig();
    return OutgoingPicture(bytes, type, width, height);
  }
  (int, int) within(int side) {
    final scale = min(1.0, side / max(width, height));
    return (max(1, (width * scale).round()), max(1, (height * scale).round()));
  }

  // A photo is a few times smaller as a JPEG than as a PNG, even with more pixels. One of 1600 pixels or less keeps
  // the PNG, which loses nothing. So does the website: the JPEG would be made on the page's own thread there.
  if (type == 'image/jpeg' && !kIsWeb && max(width, height) > 1600) {
    try {
      final (w, h) = within(2048);
      final jpeg = await jpegOf(await _drawn(bytes, w, h, ui.ImageByteFormat.rawRgba), w, h, quality: 92);
      if (jpeg.length <= maxPictureBytes) return OutgoingPicture(jpeg, 'image/jpeg', w, h);
    } catch (_) {
      // As a PNG, then.
    }
  }
  for (final side in [if (type == null) 2560, 1600, 1280, 1024]) {
    final (w, h) = within(side);
    final png = await _drawn(bytes, w, h, ui.ImageByteFormat.png);
    if (png.length <= maxPictureBytes) return OutgoingPicture(png, 'image/png', w, h);
  }
  throw pictureTooBig();
}

/// [bytes] (a picture) drawn at [width] x [height]: a PNG or its plain pixels, as [format] says.
Future<Uint8List> _drawn(Uint8List bytes, int width, int height, ui.ImageByteFormat format) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (_, _) => ui.TargetImageSize(width: width, height: height),
  );
  ui.Image? image;
  try {
    image = (await codec.getNextFrame()).image;
    return (await image.toByteData(format: format))!.buffer.asUint8List();
  } finally {
    image?.dispose();
    codec.dispose();
  }
}

/// A 32-bit BMP (a screenshot from Windows' clipboard) with its unused fourth byte made opaque: Windows leaves it 0,
/// which would make the picture fully see-through. Anything else is given back as it is.
Uint8List _opaqueBmp(Uint8List bytes) {
  if (bytes.length < 54 || bytes[0] != 0x42 || bytes[1] != 0x4d) return bytes; // 'BM'
  final header = ByteData.sublistView(bytes);
  final pixels = header.getUint32(10, Endian.little);
  final bits = header.getUint16(28, Endian.little);
  final compression = header.getUint32(30, Endian.little); // 0: plain pixels, with no alpha of their own
  if (bits != 32 || compression != 0 || pixels >= bytes.length) return bytes;
  final copy = Uint8List.fromList(bytes);
  for (var i = pixels + 3; i < copy.length; i += 4) {
    copy[i] = 0xff;
  }
  return copy;
}

/// A picture's width and height (of its first frame, for a GIF). [unknown]: not a kind the app sends as it is.
Future<(int, int)> _sizeOf(Uint8List bytes, {bool unknown = false}) async {
  try {
    // Clipboard images must be transcoded anyway. Read the dimensions
    // without first allocating a full-size copy of the decoded pixels.
    if (unknown && !kIsWeb) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      ui.ImageDescriptor? descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        return (descriptor.width, descriptor.height);
      } finally {
        descriptor?.dispose();
        buffer.dispose();
      }
    }
    final codec = await ui.instantiateImageCodec(bytes);
    ui.Image? image;
    try {
      image = (await codec.getNextFrame()).image;
      return (image.width, image.height);
    } finally {
      image?.dispose();
      codec.dispose();
    }
  } catch (_) {
    if (unknown) throw ApiException(400, 'Choose a PNG, JPEG, WebP, GIF or BMP picture.');
    throw ApiException(400, 'That picture couldn’t be opened.');
  }
}
