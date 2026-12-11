import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/api.dart' show GroupSummary;
import 'package:destinova/server_folders.dart';

List<GroupSummary> servers(List<String> ids) => [for (final id in ids) GroupSummary(id, id.toUpperCase(), false)];

/// The list as words: `a [b c] d` (a folder in brackets).
String shown(ServerLayout l, List<GroupSummary> groups) => l
    .arrange(groups)
    .map((e) => e.folder == null ? e.server.id : '[${e.servers.map((g) => g.id).join(' ')}]')
    .join(' ');

void main() {
  final groups = servers(['a', 'b', 'c', 'd']);

  test('servers not placed yet come at the top, newest first', () {
    expect(shown(ServerLayout(), groups), 'd c b a');
    expect(shown(ServerLayout(['c', 'gone', 'a']), groups), 'd b c a');
  });

  test('dropping a server onto another makes a folder there; onto a folder adds it', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'd', const DropOnto('b'))!;
    expect(shown(l, groups), 'a [b d] c');
    final id = l.items.whereType<ServerFolder>().single.id;
    l = l.moved(groups, 'a', DropOnto(ServerLayout.folderKey(id)))!;
    expect(shown(l, groups), '[b d a] c');
  });

  test('moving servers beside others, in and out of folders', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'c', const DropOnto('a'))!; // [a c] b d
    expect(shown(l, groups), '[a c] b d');
    l = l.moved(groups, 'd', const DropBeside('a'))!; // into the folder, before a
    expect(shown(l, groups), '[d a c] b');
    l = l.moved(groups, 'c', const DropBeside('b', after: true))!;
    expect(shown(l, groups), '[d a] b c');
    l = l.moved(groups, 'd', const DropBeside('c', after: true))!;
    l = l.moved(groups, 'a', const DropBeside('b'))!; // the folder is empty now: gone
    expect(shown(l, groups), 'a b c d');
    expect(l.items.whereType<ServerFolder>(), isEmpty);
  });

  test('folders move but never go in folders', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'b', const DropOnto('a'))!; // [a b] c d
    final key = ServerLayout.folderKey(l.items.whereType<ServerFolder>().single.id);
    expect(l.moved(groups, key, const DropOnto('c')), isNull);
    l = l.moved(groups, key, const DropBeside('d', after: true))!;
    expect(shown(l, groups), 'c d [a b]');
  });

  test('a folder is saved and read back, and taking it away leaves its servers in its place', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'c', const DropOnto('b'))!;
    final f = l.items.whereType<ServerFolder>().single
      ..name = 'Games'
      ..color = 0x3498DB
      ..open = true;
    final back = ServerLayout.fromJson(l.toJson());
    final g = back.folder(f.id)!;
    expect((g.name, g.color, g.open), ('Games', 0x3498DB, true));
    expect(g.servers, ['b', 'c']);
    l = back.withoutFolder(f.id)!;
    expect(shown(l, groups), 'a b c d');
  });
}
