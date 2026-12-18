// Beta testers' free cards (server/shop.mjs, `beta` in GET /api/shop; the 'beta-claims' feature switch): each of the
// app's testers gets a few free cards to claim, any card they can't use yet (unreleased ones too), kept for good, and
// the cards the owner marks "Beta testers only" for free. Only testers get it (and the owners and admins, to try it);
// for everyone else the server sends nothing and nothing shows. See ui/beta_cards_view.dart.
import 'package:flutter/foundation.dart';

/// The feature switch it's behind (server/features.mjs).
const betaClaimsFeature = 'beta-claims';

@immutable
class BetaClaims {
  const BetaClaims({
    required this.claims,
    required this.left,
    this.claimed = const [],
    this.betaOnly = const [],
    this.owned = const {},
    this.unreleased = const {},
    this.claimable = const {},
  });

  /// How many free cards each tester gets, and how many are left.
  final int claims;
  final int left;

  /// The cards got with a free card.
  final List<String> claimed;

  /// The cards for beta testers only (free to claim), and which of them are yours.
  final List<String> betaOnly;
  final Set<String> owned;

  /// Cards that aren't out yet (hidden, or of a batch that isn't out).
  final Set<String> unreleased;

  /// Cards a free card gets you now: every one you can't use yet.
  final Set<String> claimable;

  /// Yours now; null when you don't get free cards (or nothing was said). Listen to it to rebuild when it changes.
  static final ValueNotifier<BetaClaims?> now = ValueNotifier(null);

  static BetaClaims? fromJson(Object? json) {
    if (json is! Map) return null;
    List<String> ids(Object? list) => [
      if (list is List)
        for (final id in list)
          if (id is String) id,
    ];
    final claims = json['claims'];
    final left = json['left'];
    if (claims is! num || left is! num) return null;
    return BetaClaims(
      claims: claims.toInt(),
      left: left.toInt(),
      claimed: ids(json['claimed']),
      betaOnly: ids(json['betaOnly']),
      owned: ids(json['owned']).toSet(),
      unreleased: ids(json['unreleased']).toSet(),
      claimable: ids(json['claimable']).toSet(),
    );
  }

  /// Takes the server's `beta`; anything else is "no free cards".
  static void take(Object? json) => now.value = fromJson(json);

  /// On signing out.
  static void clear() => now.value = null;
}
