import 'api.dart';

/// Lives only as long as the search panel. Never persist opened DM text.
/// Weak keys allow replaced messages to be collected between searches.
class MessageMatches {
  final _folded = Expando<(String, String)>();
  int _budget = 1 << 20; // UTF-16 code units

  bool matches(ChatMessage message, List<String> lowerWords) {
    if (lowerWords.isEmpty) return true;
    final original = message.text;
    final cached = _folded[message];
    final String text;
    if (cached != null && cached.$1 == original) {
      text = cached.$2;
    } else {
      text = original.toLowerCase();
      if (text.isNotEmpty && text.length <= _budget) {
        _folded[message] = (original, text);
        _budget -= text.length;
      } else {
        _folded[message] = null;
      }
    }
    for (final word in lowerWords) {
      if (!text.contains(word)) return false;
    }
    return true;
  }

  /// A local result can be older than every server hit. Only the server
  /// page determines the next cursor. Merge two newest-first lists.
  int? beforeSeq;
  List<SearchHit> merge(List<SearchHit> existing, SearchPage page) {
    beforeSeq = page.hits.lastOrNull?.message.seq;
    if (existing.isEmpty || page.hits.isEmpty) return [...existing, ...page.hits];
    final incoming = {for (final hit in page.hits) hit.message.id};
    final result = <SearchHit>[];
    var i = 0;
    for (final hit in existing) {
      if (incoming.contains(hit.message.id)) continue;
      while (i < page.hits.length && page.hits[i].message.seq > hit.message.seq) {
        result.add(page.hits[i++]);
      }
      result.add(hit);
    }
    return result..addAll(page.hits.skip(i));
  }
}
