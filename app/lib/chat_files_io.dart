import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// One file per chat in the app's cache folder, which isn't part of a phone's backup. If the phone empties it, a
/// chat only shows its messages a moment later.
class ChatFiles {
  @visibleForTesting
  ChatFiles(this._folder);
  final Directory _folder;

  /// Null when this device has no folder for them.
  static Future<ChatFiles?> open() async {
    try {
      final cache = await getApplicationCacheDirectory();
      final folder = Directory('${cache.path}${Platform.pathSeparator}chats')..createSync(recursive: true);
      return ChatFiles(folder);
    } catch (_) {
      return null;
    }
  }

  // Goes up when a chat is written again or forgotten: a write already on its way is then dropped, so it can't
  // bring back a chat that was cleared (after signing out, the last account's).
  final _turns = <String, int>{};
  var _cleared = 0;
  Future<void> _last = Future.value();

  // Channel ids come from the server, so they aren't used as file names themselves.
  File _file(String channelId) =>
      File('${_folder.path}${Platform.pathSeparator}${sha1.convert(utf8.encode(channelId))}.json');

  /// Whether this chat is kept, or was written or forgotten since the app started.
  bool has(String channelId) => _turns.containsKey(channelId) || _file(channelId).existsSync();

  /// Read at once (it's a small file), so the chat's first frame already has its messages.
  String? read(String channelId) {
    try {
      return _file(channelId).readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  /// Keeps [page] without holding up the app, one file at a time, and only the [keep] chats written last. [at]: when
  /// it was written, if not now.
  Future<void> write(String channelId, String page, {required int keep, DateTime? at}) {
    final turn = _turns[channelId] = (_turns[channelId] ?? 0) + 1;
    final cleared = _cleared;
    bool wanted() => _cleared == cleared && _turns[channelId] == turn;
    return _last = _last.then((_) async {
      if (!wanted()) return;
      final file = _file(channelId);
      final part = File('${file.path}.part');
      try {
        _folder.createSync(recursive: true); // a phone may have emptied its cache folder
        await part.writeAsString(page);
        if (at != null) await part.setLastModified(at);
        if (!wanted()) return;
        final added = !file.existsSync();
        // Moved over the old one, so a half-written chat is never read. In one go with the check above: signing out
        // can't come in between.
        part.renameSync(file.path);
        if (added) await _tidy(keep);
      } catch (_) {
        // Such as a full disk: the chat opens without its messages next time.
      } finally {
        if (part.existsSync()) _delete(part);
      }
    });
  }

  // What the links in these chats looked like last time (ui/kept_links.dart): with the chats, so it goes when they do.
  File get _links => File('${_folder.path}${Platform.pathSeparator}links');

  String? readLinks() {
    try {
      return _links.readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  Future<void> writeLinks(String text) {
    final cleared = _cleared;
    return _last = _last.then((_) async {
      if (_cleared != cleared) return;
      final part = File('${_links.path}.part');
      try {
        _folder.createSync(recursive: true);
        await part.writeAsString(text);
        if (_cleared == cleared) part.renameSync(_links.path);
      } catch (_) {
        // Such as a full disk: the links come in as they do the first time.
      } finally {
        if (part.existsSync()) _delete(part);
      }
    });
  }

  /// Past [keep] chats, the ones written longest ago go.
  Future<void> _tidy(int keep) async {
    final cleared = _cleared;
    final kept = <(File, DateTime)>[];
    await for (final entry in _folder.list()) {
      if (entry is! File) continue;
      if (entry.path.endsWith('.json')) {
        kept.add((entry, (await entry.stat()).modified));
      } else if (entry.path != _links.path) {
        _delete(entry); // half-written by an app that was closed
      }
    }
    if (kept.length <= keep || cleared != _cleared) return;
    kept.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (file, _) in kept.take(kept.length - keep)) {
      _delete(file);
    }
  }

  void forget(String channelId) {
    _turns[channelId] = (_turns[channelId] ?? 0) + 1;
    _delete(_file(channelId));
  }

  /// Deletes every chat (signing out).
  void clear() {
    _cleared++;
    _turns.clear();
    try {
      _folder.listSync().whereType<File>().forEach(_delete);
    } catch (_) {}
  }

  static void _delete(File file, {bool again = true}) {
    try {
      file.deleteSync();
    } on PathNotFoundException {
      // It wasn't kept.
    } catch (_) {
      // On Windows a file can't be deleted while something else (a virus scanner) has it open.
      if (again) Timer(const Duration(seconds: 2), () => _delete(file, again: false));
    }
  }
}
