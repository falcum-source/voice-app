// Your own order of the server list, with folders: drag a server onto another to put them in a folder, drag it
// between others to move it. Each folder has a name, a colour or a picture, and is open or closed. Kept on your account
// (settings `serverFolders`, see settings_sync.dart) and on the device; a folder's picture is put up to the server
// (/api/me/folders/<id>/picture), only you see it.
import 'dart:math';

import 'api.dart' show GroupSummary;
import 'core/core.dart';

class ServerFolder {
  ServerFolder({required this.id, this.name = '', this.color, this.picture, this.open = false, List<String>? servers})
    : servers = servers ?? [];

  final String id;
  String name;

  /// 0xRRGGBB, or null for the app's accent colour.
  int? color;

  /// The picture's version (null: none).
  String? picture;
  bool open;
  final List<String> servers;

  ServerFolder copy() =>
      ServerFolder(id: id, name: name, color: color, picture: picture, open: open, servers: [...servers]);

  Map<String, dynamic> toJson() => {
    'id': id,
    if (name.isNotEmpty) 'name': name,
    'color': ?color,
    'picture': ?picture,
    if (open) 'open': true,
    'servers': servers,
  };

  static ServerFolder? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(id)) return null;
    final servers = json['servers'];
    return ServerFolder(
      id: id,
      name: json['name'] is String ? (json['name'] as String) : '',
      color: json['color'] is int ? (json['color'] as int) & 0xFFFFFF : null,
      picture: json['picture'] is String ? json['picture'] as String : null,
      open: json['open'] == true,
      servers: [
        if (servers is List)
          for (final s in servers)
            if (s is String) s,
      ],
    );
  }

  static String newId() {
    final r = Random.secure();
    return List.generate(12, (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[r.nextInt(36)]).join();
  }
}

/// One place in the server list: a server on its own ([folder] null, one server) or a folder with its servers.
class RailEntry {
  const RailEntry(this.folder, this.servers);
  final ServerFolder? folder;
  final List<GroupSummary> servers;
  GroupSummary get server => servers.first;
}

/// Where a dragged server or folder is dropped.
sealed class RailDrop {
  const RailDrop();
}

/// Just before or after [anchor] (a server's id, maybe in a folder, or a folder's as `folder:<id>`).
class DropBeside extends RailDrop {
  const DropBeside(this.anchor, {this.after = false});
  final String anchor;
  final bool after;
}

/// Onto [target]: a server on its own (both go in a new folder there) or a folder (`folder:<id>`, added at its end).
class DropOnto extends RailDrop {
  const DropOnto(this.target);
  final String target;
}

class ServerLayout {
  ServerLayout([List<Object>? items]) : items = items ?? [];

  /// Each a server's id or a [ServerFolder], in order.
  final List<Object> items;

  static String folderKey(String id) => 'folder:$id';

  List<Object> toJson() => [for (final i in items) i is ServerFolder ? i.toJson() : i];

  static ServerLayout fromJson(Object? json) {
    final items = <Object>[];
    if (json is List) {
      for (final i in json) {
        if (i is String) {
          items.add(i);
        } else if (ServerFolder.fromJson(i) case final f?) {
          items.add(f);
        }
      }
    }
    return ServerLayout(items);
  }

  ServerFolder? folder(String id) => items.whereType<ServerFolder>().where((f) => f.id == id).firstOrNull;

  // Rust works on positions. Names, pictures and references to live model
  // objects never leave Dart. A zero ID marks a server that was left.
  List<RailEntry>? _layout(List<GroupSummary> groups, [String? dragged, RailDrop? drop]) {
    if (!coreAvailable) return null;
    final ids = {for (final (i, g) in groups.indexed) g.id: i + 1};
    if (ids.length != groups.length) return null;
    final data = <num>[groups.length, 0, 0, 0];
    for (final (i, item) in items.indexed) {
      if (item is String) {
        data.add(ids[item] ?? 0);
      } else if (item is ServerFolder) {
        final key = folderKey(item.id);
        if (ids.containsKey(key)) return null;
        ids[key] = -i - 1;
        data.addAll([-i - 1, item.servers.length, for (final id in item.servers) ids[id] ?? 0]);
      }
    }
    if (drop != null) {
      data[1] = switch (drop) {
        DropOnto() => 1,
        DropBeside(:final after) => after ? 3 : 2,
      };
      data[2] = ids[dragged] ?? 0;
      data[3] =
          ids[switch (drop) {
            DropBeside(:final anchor) => anchor,
            DropOnto(:final target) => target,
          }] ??
          0;
    }
    final result = CoreOp.folders.numbers(data);
    if (result == null) return null;
    final out = <RailEntry>[];
    var i = 0;
    while (i < result.length) {
      final key = result[i++].toSigned(32);
      if (key > 0) {
        out.add(RailEntry(null, [groups[key - 1]]));
      } else {
        final folder = key == -2147483648 ? ServerFolder(id: ServerFolder.newId()) : items[-key - 1] as ServerFolder;
        final count = result[i++];
        out.add(RailEntry(folder, [for (var j = 0; j < count; j++) groups[result[i++] - 1]]));
      }
    }
    return out;
  }

  /// The list as it shows: servers not placed yet (just joined) at the top, newest first ([groups] comes oldest
  /// first, in the order you joined), then your servers in your order and folders with at least one of them.
  List<RailEntry> arrange(List<GroupSummary> groups) {
    final arranged = _layout(groups);
    if (arranged != null) return arranged;
    final byId = {for (final g in groups) g.id: g};
    final placed = <String>{
      for (final item in items)
        if (item is String) item else if (item is ServerFolder) ...item.servers,
    };
    final used = <String>{};
    final out = <RailEntry>[];
    for (final g in groups.reversed) {
      if (!placed.contains(g.id) && used.add(g.id)) out.add(RailEntry(null, [g]));
    }
    for (final item in items) {
      if (item is String) {
        final g = byId[item];
        if (g != null && used.add(item)) out.add(RailEntry(null, [g]));
      } else if (item is ServerFolder) {
        final inside = [
          for (final id in item.servers)
            if (byId[id] case final g? when used.add(id)) g,
        ];
        if (inside.isNotEmpty) out.add(RailEntry(item, inside));
      }
    }
    return out;
  }

  /// The list with [dragged] (a server's id, or `folder:<id>`) moved to [drop]: a new layout (this one is left as it
  /// is), holding only servers in [groups]. Null if nothing changes.
  ServerLayout? moved(List<GroupSummary> groups, String dragged, RailDrop drop) {
    final moved = _layout(groups, dragged, drop);
    if (moved != null) {
      if (moved.isEmpty) return null;
      return ServerLayout([
        for (final e in moved)
          if (e.folder case final f?) _withServers(f, e.servers.map((g) => g.id)) else e.server.id,
      ]);
    }
    // Worked on a tidy copy: only the servers that show, folders that have some.
    final top = <Object>[
      for (final e in arrange(groups))
        if (e.folder case final f?) _withServers(f, e.servers.map((g) => g.id)) else e.server.id,
    ];
    final anchor = switch (drop) {
      DropBeside(:final anchor) => anchor,
      DropOnto(:final target) => target,
    };
    if (anchor == dragged) return null;

    // Take the dragged one out.
    Object? taken;
    if (dragged.startsWith('folder:')) {
      final i = top.indexWhere((o) => o is ServerFolder && folderKey(o.id) == dragged);
      if (i < 0) return null;
      taken = top.removeAt(i);
    } else {
      final i = top.indexOf(dragged);
      if (i >= 0) {
        taken = top.removeAt(i);
      } else {
        for (final f in top.whereType<ServerFolder>()) {
          if (f.servers.remove(dragged)) taken = dragged;
        }
      }
      if (taken == null) return null;
    }

    int topIndexOf(String key) => top.indexWhere((o) => o is ServerFolder ? folderKey(o.id) == key : o == key);
    ServerFolder? folderHolding(String id) =>
        top.whereType<ServerFolder>().where((f) => f.servers.contains(id)).firstOrNull;

    switch (drop) {
      case DropOnto(:final target):
        if (taken is ServerFolder) return null; // folders don't go in folders
        if (target.startsWith('folder:')) {
          final i = topIndexOf(target);
          if (i < 0) return null;
          final f = top[i] as ServerFolder;
          f.servers.add(dragged);
        } else {
          final i = topIndexOf(target);
          if (i < 0) return null; // onto a server in a folder: not a thing (beside it is)
          top[i] = ServerFolder(id: ServerFolder.newId(), servers: [target, dragged], open: false);
        }
      case DropBeside(:final anchor, :final after):
        final i = topIndexOf(anchor);
        if (i >= 0) {
          top.insert(after ? i + 1 : i, taken);
        } else {
          final f = folderHolding(anchor);
          if (f == null) return null;
          if (taken is ServerFolder) {
            // A folder dropped among a folder's servers goes beside that folder.
            final at = top.indexOf(f);
            top.insert(after ? at + 1 : at, taken);
          } else {
            final at = f.servers.indexOf(anchor);
            f.servers.insert(after ? at + 1 : at, dragged);
          }
        }
    }
    top.removeWhere((o) => o is ServerFolder && o.servers.isEmpty);
    return ServerLayout(top);
  }

  static ServerFolder _withServers(ServerFolder f, Iterable<String> ids) {
    final copy = f.copy();
    copy.servers
      ..clear()
      ..addAll(ids);
    return copy;
  }

  /// The list with [folderId] taken away and its servers left in its place.
  ServerLayout? withoutFolder(String folderId) {
    final i = items.indexWhere((o) => o is ServerFolder && o.id == folderId);
    if (i < 0) return null;
    final f = items[i] as ServerFolder;
    return ServerLayout([...items.take(i), ...f.servers, ...items.skip(i + 1)]);
  }
}
