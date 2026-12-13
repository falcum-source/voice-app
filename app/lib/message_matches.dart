import 'api.dart';
import 'core/search_filters.dart';

/// Lives only as long as the search panel. Never persist opened DM text.
/// Weak keys allow replaced messages to be collected between searches.
class MessageMatches {
  final text = SearchFilters<ChatMessage>((message) => message.text);

  bool matches(ChatMessage message, List<String> lowerWords) => text.query(lowerWords)(message);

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
