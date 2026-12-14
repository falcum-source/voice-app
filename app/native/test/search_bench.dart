// Run from app with dart -DDESTINOVA_CORE=/path/to/core.so native/test/search_bench.dart.
import 'package:destinova/core/core.dart';
import 'package:destinova/core/search_filters.dart';

class _Message {
  _Message(this.text);
  final String text;
}

Future<void> main() async {
  if (!coreAvailable) throw StateError('Build and load the native core to compare both paths');
  final rows = List.generate(
    4096,
    (i) => _Message(
      'CAFÉ test with combining marks e\u0301 🎵 and $i ${"a daily work item repeated within each sample " * 3} ${i % 43 == 0 ? "skipping" : "not found"}',
    ),
  );
  final queries = [
    'café',
    '🎵',
    'work',
    'repeated',
    'found',
    'skip',
    'skipping',
    'missing',
    'never',
    'nosuch',
    'nowhere',
    'empty',
    'x',
    '\x00',
    '\u0301',
  ];
  final index = SearchFilters<_Message>((row) => row.text);
  final cached = Expando<(String, String)>();
  bool Function(_Message) linear(List<String> terms) => (row) {
    final old = cached[row];
    final String lower;
    if (old != null && old.$1 == row.text) {
      lower = old.$2;
    } else {
      lower = row.text.toLowerCase();
      cached[row] = (row.text, lower);
    }
    for (final term in terms) {
      if (!lower.contains(term)) return false;
    }
    return true;
  };

  final timer = Stopwatch()..start();
  await index.prepare(rows, () => true);
  final build = timer.elapsedMicroseconds;
  final times = [<int>[], <int>[]];
  final paths = [linear, index.query];
  for (var i = 0; i < 13; i++) {
    List<int>? expected;
    for (final j in [i % 2, 1 - i % 2]) {
      timer.reset();
      final hits = [
        for (final term in queries) rows.where(paths[j]([term])).length,
      ];
      if (i > 1) times[j].add(timer.elapsedMicroseconds);
      expected ??= hits;
      if (expected.toString() != hits.toString()) throw StateError('Search results changed');
    }
  }
  for (final samples in times) {
    samples.sort();
  }
  // ignore: avoid_print
  print(
    'Microseconds for ${queries.length} queries over ${rows.length} messages. Build $build, linear ${times[0][5]}, indexed ${times[1][5]}',
  );
}
