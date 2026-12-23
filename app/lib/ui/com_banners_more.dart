part of 'card_styles.dart';

/// How a banner is drawn, to find one by.
enum ComBannerKind { painted, comic, ink, print, dream, pixel, dusk, plans, wild, legend, christmas }

/// The kinds of [newComBanners], in their order.
const _newKinds = [
  ComBannerKind.comic, // clutch
  ComBannerKind.ink, // sigil
  ComBannerKind.dream, // starfall
  ComBannerKind.comic, // panels
  ComBannerKind.print, // great-wave
  ComBannerKind.print, // jade-dragon
  ComBannerKind.pixel, // insert-coin
  ComBannerKind.dusk, // last-train
  ComBannerKind.plans, // site-plan
  ComBannerKind.dream, // jelly-drift
];

/// The rest of the ones for everyone, by kind, each in a file of its own.
const _moreBanners = <ComBannerKind, List<ComBanner>>{
  // Landscapes in thick paint (com_banners_painted.dart).
  ComBannerKind.painted: [
    ComBanner('lantern-steps', 'Lantern Steps', shade: Color(0xFF141C3C), accent: Color(0xFFFFD27A)),
    ComBanner('first-snow', 'First Snow', shade: Color(0xFF16284A), accent: Color(0xFFFFC9B4)),
    ComBanner('floating-lights', 'Floating Lanterns', shade: Color(0xFF0E1C3C), accent: Color(0xFFFFC27A)),
    ComBanner('amber-valley', 'Amber Valley', shade: Color(0xFF2E1A1C), accent: Color(0xFFFFC468)),
    ComBanner('blossom-road', 'Blossom Road', shade: Color(0xFF2A2348), accent: Color(0xFFFFBCD2)),
    ComBanner('warm-cabin', 'Warm Cabin', shade: Color(0xFF13213F), accent: Color(0xFFFFC67A)),
    ComBanner('storm-light', 'Storm Light', shade: Color(0xFF122430), accent: Color(0xFFFFC48A)),
    ComBanner('summer-field', 'Summer Field', shade: Color(0xFF1B3A5A), accent: Color(0xFFFFE08A)),
    ComBanner('red-canyon', 'Red Canyon', shade: Color(0xFF33141F), accent: Color(0xFFFFB07A)),
    ComBanner('moss-temple', 'Moss Temple', shade: Color(0xFF10281F), accent: Color(0xFFD8E88A)),
    ComBanner('ash-mountain', 'Ash Mountain', shade: Color(0xFF1F1018), accent: Color(0xFFFF9A5A)),
    ComBanner('rope-bridge', 'Rope Bridge', shade: Color(0xFF14313A), accent: Color(0xFFF4DCA8)),
    ComBanner('lavender-hour', 'Lavender Hour', shade: Color(0xFF2B1E4C), accent: Color(0xFFFFC8A0)),
    ComBanner('lamplit-cove', 'Lamplit Cove', shade: Color(0xFF18204A), accent: Color(0xFFFFC47A)),
    ComBanner('hot-spring', 'Hot Spring', shade: Color(0xFF182A44), accent: Color(0xFFFFCB94)),
    ComBanner('above-clouds', 'Above the Clouds', shade: Color(0xFF2C2450), accent: Color(0xFFFFD0A8)),
    ComBanner('starry-camp', 'Starry Camp', shade: Color(0xFF0E1736), accent: Color(0xFFFFB86A)),
    ComBanner('rice-terraces', 'Rice Terraces', shade: Color(0xFF1C2E3A), accent: Color(0xFFFFD49A)),
    ComBanner('aurora-lake', 'Aurora Lake', shade: Color(0xFF0B2038), accent: Color(0xFF8FF0C8)),
    ComBanner('shipwreck-bay', 'Shipwreck Bay', shade: Color(0xFF2A1C3A), accent: Color(0xFFFFBE94)),
  ],
  // Torn comic covers and manga pages (com_banners_comic.dart).
  ComBannerKind.comic: [
    ComBanner('one-tap', 'One Tap', shade: Color(0xFF1C1408), accent: Color(0xFFFFC94A)),
    ComBanner('no-mercy', 'No Mercy', shade: Color(0xFF18060A), accent: Color(0xFFFF4A5A)),
    ComBanner('ace-up', 'Ace Up the Sleeve', shade: Color(0xFF0A2018), accent: Color(0xFFFFE0A8)),
    ComBanner('last-round', 'Last Round', shade: Color(0xFF20110A), accent: Color(0xFFFF9A4A)),
    ComBanner('boom', 'Boom', shade: Color(0xFF210C40), accent: Color(0xFFFFE04A)),
    ComBanner('hard-carry', 'Hard Carry', shade: Color(0xFF0B1836), accent: Color(0xFF8FC4FF)),
    ComBanner('glitch', 'Glitch', shade: Color(0xFF100C1E), accent: Color(0xFFFFF24A)),
    ComBanner('zero-fear', 'Zero Fear', shade: Color(0xFF14080C), accent: Color(0xFFFF6A7A)),
    ComBanner('fast-hands', 'Fast Hands', shade: Color(0xFF0C1E26), accent: Color(0xFF5FF0D8)),
    ComBanner('mvp', 'MVP', shade: Color(0xFF1A1040), accent: Color(0xFFFF8FC4)),
    ComBanner('street-king', 'Street King', shade: Color(0xFF17141F), accent: Color(0xFFFFD84A)),
    ComBanner('sticker-bomb', 'Sticker Bomb', shade: Color(0xFF181C2A), accent: Color(0xFF7FE8D4)),
    ComBanner('rival', 'Rivals', shade: Color(0xFF14142A), accent: Color(0xFFFFB06A)),
    ComBanner('rooftop', 'Lunch on the Roof', shade: Color(0xFF16223E), accent: Color(0xFFB8DCFF)),
    ComBanner('after-school', 'After School', shade: Color(0xFF3A1C24), accent: Color(0xFFFFC99A)),
    ComBanner('final-boss', 'Final Boss', shade: Color(0xFF100C16), accent: Color(0xFFFF6A7A)),
    ComBanner('ramen-break', 'Ramen Break', shade: Color(0xFF34141A), accent: Color(0xFFFFC05A)),
    ComBanner('speed-run', 'Speedrun', shade: Color(0xFF101A30), accent: Color(0xFFFFE04A)),
    ComBanner('cat-paws', 'Cat Paws', shade: Color(0xFF3A1A2A), accent: Color(0xFFFFB6CF)),
    ComBanner('cold-stare', 'Cold Stare', shade: Color(0xFF0C1630), accent: Color(0xFF9FC8FF)),
  ],
  // Ink on paper (com_banners_ink.dart).
  ComBannerKind.ink: [
    ComBanner('ink-crane', 'Crane Dance', shade: Color(0xFF2A221C), accent: Color(0xFFF0C8B0)),
    ComBanner('ink-bamboo', 'Quiet Bamboo', shade: Color(0xFF14201A), accent: Color(0xFFBFDCC4)),
    ComBanner('ink-carp', 'Two Carp', shade: Color(0xFF17242C), accent: Color(0xFFB8D8E0)),
    ComBanner('ink-raven', 'Raven Moon', shade: Color(0xFF14151E), accent: Color(0xFFE8DEC0)),
    ComBanner('cloud-peaks', 'Cloud Peaks', shade: Color(0xFF1C2430), accent: Color(0xFFD0DCE4)),
    ComBanner('white-serpent', 'White Serpent', shade: Color(0xFF131217), accent: Color(0xFFF0EEF4)),
    ComBanner('lone-wolf', 'Lone Wolf', shade: Color(0xFF1A1C26), accent: Color(0xFFD4D8E4)),
    ComBanner('bone-garden', 'Bone Garden', shade: Color(0xFF1A0D12), accent: Color(0xFFFF7A80)),
    ComBanner('wanderer', 'Wanderer', shade: Color(0xFF1C2030), accent: Color(0xFFFF9A90)),
    ComBanner('ink-octopus', 'Ink Octopus', shade: Color(0xFF16222C), accent: Color(0xFFF0B0AC)),
  ],
  // Woodblock prints (com_banners_print.dart).
  ComBannerKind.print: [
    ComBanner('red-fan', 'Red Fan', shade: Color(0xFF12302E), accent: Color(0xFFF4DCA4)),
    ComBanner('thousand-cranes', 'Thousand Cranes', shade: Color(0xFF3A1E14), accent: Color(0xFFFFD88A)),
    ComBanner('snow-bridge', 'Snow Bridge', shade: Color(0xFF16283E), accent: Color(0xFFCFE4F4)),
    ComBanner('koi-leap', 'Dragon Gate', shade: Color(0xFF0E2A38), accent: Color(0xFFFFA07A)),
    ComBanner('fox-wedding', 'Fox Wedding', shade: Color(0xFF20142C), accent: Color(0xFFFFC27A)),
    ComBanner('thunder-drum', 'Thunder Drums', shade: Color(0xFF191C2A), accent: Color(0xFFF0C868)),
    ComBanner('maple-boat', 'Maple River', shade: Color(0xFF2C1814), accent: Color(0xFFFFB070)),
    ComBanner('iris-marsh', 'Iris Marsh', shade: Color(0xFF1E1C3A), accent: Color(0xFFF4D47A)),
    ComBanner('owl-moon', 'Owl Moon', shade: Color(0xFF0E1E30), accent: Color(0xFFF4E0A4)),
    ComBanner('tiger-grass', 'Tiger Grass', shade: Color(0xFF16241A), accent: Color(0xFFFFB45A)),
  ],
  // Pearl light, clouds and glass (com_banners_dream.dart).
  ComBannerKind.dream: [
    ComBanner('moon-swing', 'Moon Swing', shade: Color(0xFF1C1E58), accent: Color(0xFFFFD6F0)),
    ComBanner('glass-heart', 'Glass Heart', shade: Color(0xFF34123F), accent: Color(0xFFFFB0D8)),
    ComBanner('pearl-tide', 'Pearl Tide', shade: Color(0xFF242E70), accent: Color(0xFFE0D8FF)),
    ComBanner('cloud-castle', 'Cloud Castle', shade: Color(0xFF3F2A78), accent: Color(0xFFFFD0B8)),
    ComBanner('sky-tram', 'Sky Tram', shade: Color(0xFF2A1F58), accent: Color(0xFFFFB890)),
    ComBanner('wish-jar', 'Jar of Wishes', shade: Color(0xFF10153F), accent: Color(0xFFFFE28A)),
    ComBanner('aurora-fox', 'Aurora Fox', shade: Color(0xFF0A1A34), accent: Color(0xFF8FF0E0)),
    ComBanner('angel-wing', 'Angel Wings', shade: Color(0xFF26365F), accent: Color(0xFFFFEBC0)),
    ComBanner('soap-bubbles', 'Soap Bubbles', shade: Color(0xFF28456A), accent: Color(0xFFF8C8F0)),
    ComBanner('snow-globe', 'Snow Globe', shade: Color(0xFF14204A), accent: Color(0xFFCFE0FF)),
    ComBanner('moon-rabbit', 'Moon Rabbit', shade: Color(0xFF24154C), accent: Color(0xFFFFB8DC)),
    ComBanner('paper-sea', 'Paper Sea', shade: Color(0xFF173F6C), accent: Color(0xFFFFE09A)),
  ],
  // Pixels (com_banners_pixel.dart).
  ComBannerKind.pixel: [
    ComBanner('pixel-dungeon', 'Dungeon Run', shade: Color(0xFF1C1830), accent: Color(0xFFFFC05A)),
    ComBanner('pixel-racer', 'Night Racer', shade: Color(0xFF241238), accent: Color(0xFFFFA06A)),
    ComBanner('pixel-ocean', 'Deep Dive', shade: Color(0xFF0C2254), accent: Color(0xFFFFD84A)),
    ComBanner('pixel-cafe', 'Late Café', shade: Color(0xFF351C24), accent: Color(0xFFFFC88A)),
    ComBanner('pixel-space', 'Space Patrol', shade: Color(0xFF0E0B30), accent: Color(0xFF7AF0DC)),
    ComBanner('pixel-farm', 'Harvest Day', shade: Color(0xFF1C4028), accent: Color(0xFFFFE08A)),
    ComBanner('pixel-dragon', 'Dragon Keep', shade: Color(0xFF2A0F1A), accent: Color(0xFFFFA04A)),
    ComBanner('pixel-snow', 'Snowed In', shade: Color(0xFF122048), accent: Color(0xFFBFE4FF)),
    ComBanner('pixel-city', 'City Rain', shade: Color(0xFF141030), accent: Color(0xFFFF8AC4)),
    ComBanner('pixel-castle', 'Old Castle', shade: Color(0xFF22143C), accent: Color(0xFFFFB0A0)),
  ],
  // As the light goes (com_banners_dusk.dart).
  ComBannerKind.dusk: [
    ComBanner('gas-station', 'Last Gas', shade: Color(0xFF1E1838), accent: Color(0xFFFFB07A)),
    ComBanner('ferris-wheel', 'Fairground', shade: Color(0xFF1C1034), accent: Color(0xFFFFB0A0)),
    ComBanner('drive-in', 'Drive-In', shade: Color(0xFF101430), accent: Color(0xFFF4DCB0)),
    ComBanner('harbor-lights', 'Harbour Lights', shade: Color(0xFF121E3E), accent: Color(0xFFFFC08A)),
    ComBanner('desert-road', 'Desert Rider', shade: Color(0xFF24102C), accent: Color(0xFFFFB87A)),
    ComBanner('phone-booth', 'Last Call', shade: Color(0xFF0F2032), accent: Color(0xFFFF9A90)),
    ComBanner('rooftop-cats', 'Rooftop Cats', shade: Color(0xFF1C1440), accent: Color(0xFFFFD8A8)),
    ComBanner('night-market', 'Night Market', shade: Color(0xFF1C0C24), accent: Color(0xFFFFB06A)),
    ComBanner('night-diner', 'Night Diner', shade: Color(0xFF0E1230), accent: Color(0xFFFF8FB4)),
    ComBanner('windmill-field', 'Windmills', shade: Color(0xFF24284E), accent: Color(0xFFFFC8A0)),
    ComBanner('camp-van', 'Weekend Van', shade: Color(0xFF16223A), accent: Color(0xFFFFC890)),
    ComBanner('canal-lanterns', 'Canal Lanterns', shade: Color(0xFF121A38), accent: Color(0xFFFFCF8A)),
  ],
  // Plans and screens (com_banners_plans.dart).
  ComBannerKind.plans: [
    ComBanner('field-strip', 'Field Strip', shade: Color(0xFF0C2850), accent: Color(0xFFBFDFFF)),
    ComBanner('sub-plan', 'Submarine Plans', shade: Color(0xFF0A2C32), accent: Color(0xFFB0F0E0)),
    ComBanner('star-map', 'Star Map', shade: Color(0xFF101838), accent: Color(0xFFF0D08A)),
    ComBanner('radar-sweep', 'Radar', shade: Color(0xFF061C12), accent: Color(0xFF7AFFB0)),
    ComBanner('thermal', 'Thermal', shade: Color(0xFF1C084A), accent: Color(0xFFFFB05A)),
    ComBanner('drone-view', 'Drone View', shade: Color(0xFF162022), accent: Color(0xFFFF9A8A)),
    ComBanner('circuit-heart', 'Circuit Heart', shade: Color(0xFF120C2E), accent: Color(0xFFFF9FC8)),
    ComBanner('safe-cracker', 'Safecracker', shade: Color(0xFF13231D), accent: Color(0xFFF0D49A)),
  ],
  // Sea, woods and sky (com_banners_wild.dart).
  ComBannerKind.wild: [
    ComBanner('sky-whale', 'Sky Whale', shade: Color(0xFF26265C), accent: Color(0xFFFFC8C0)),
    ComBanner('manta-night', 'Manta Night', shade: Color(0xFF081A44), accent: Color(0xFF8FF0FF)),
    ComBanner('coral-city', 'Coral City', shade: Color(0xFF0F4478), accent: Color(0xFFFFB07A)),
    ComBanner('kraken', 'Kraken', shade: Color(0xFF0E1E28), accent: Color(0xFFB8E0D8)),
    ComBanner('turtle-isle', 'Turtle Island', shade: Color(0xFF17486E), accent: Color(0xFFC8F0B0)),
    ComBanner('mushroom-grove', 'Mushroom Grove', shade: Color(0xFF110F38), accent: Color(0xFFD0B8FF)),
    ComBanner('firefly-river', 'Firefly River', shade: Color(0xFF0A1C22), accent: Color(0xFFDCFF8A)),
    ComBanner('hidden-falls', 'Hidden Falls', shade: Color(0xFF1B3E3C), accent: Color(0xFFB8F0E4)),
    ComBanner('bonsai', 'Bonsai', shade: Color(0xFF2E1F18), accent: Color(0xFFFFCF9A)),
    ComBanner('hummingbird', 'Hummingbird', shade: Color(0xFF0D3838), accent: Color(0xFFFFA8B4)),
  ],
  // Legends and matches (com_banners_legend.dart).
  ComBannerKind.legend: [
    ComBanner('sleeping-giant', 'Sleeping Giant', shade: Color(0xFF17282F), accent: Color(0xFFB8E0A8)),
    ComBanner('floating-isles', 'Floating Isles', shade: Color(0xFF1C4270), accent: Color(0xFFFFC0DC)),
    ComBanner('gryphon', 'Gryphon', shade: Color(0xFF2A2448), accent: Color(0xFFFFCB8A)),
    ComBanner('potion-shelf', 'Potion Shelf', shade: Color(0xFF21152A), accent: Color(0xFF8AFFC8)),
    ComBanner('sword-stone', 'Sword in the Stone', shade: Color(0xFF10282A), accent: Color(0xFFFFE8A0)),
    ComBanner('checkmate', 'Checkmate', shade: Color(0xFF1E1622), accent: Color(0xFFF4DCB4)),
    ComBanner('ice-throne', 'Ice Throne', shade: Color(0xFF12264C), accent: Color(0xFFC8F4FF)),
    ComBanner('sun-gate', 'Sun Gate', shade: Color(0xFF331A17), accent: Color(0xFFFFD07A)),
    ComBanner('grand-final', 'Grand Final', shade: Color(0xFF120D30), accent: Color(0xFFFFD86A)),
    ComBanner('trophy-room', 'Trophy Room', shade: Color(0xFF26151B), accent: Color(0xFFFFD890)),
    ComBanner('breach', 'Breach', shade: Color(0xFF12161B), accent: Color(0xFFFFE0B0)),
    ComBanner('ten-seconds', 'Ten Seconds', shade: Color(0xFF1F0D11), accent: Color(0xFFFF8A80)),
    ComBanner('night-vision', 'Night Vision', shade: Color(0xFF04140B), accent: Color(0xFF9AFFB8)),
    ComBanner('paper-planes', 'Paper Planes', shade: Color(0xFF1D4470), accent: Color(0xFFFFD0C0)),
  ],
  // Painted pictures, one for each day of the Christmas event (com_banners_christmas.dart).
  ComBannerKind.christmas: [
    ComBanner('christmas-village', 'Christmas Village', shade: Color(0xFF1B2352), accent: Color(0xFFFFC98A)),
    ComBanner('santa-flight', 'Santa’s Flight', shade: Color(0xFF111C4A), accent: Color(0xFFF6EBC4)),
    ComBanner('christmas-hearth', 'Christmas Fireside', shade: Color(0xFF2A1512), accent: Color(0xFFFFB870)),
    ComBanner('christmas-fir', 'The Great Fir', shade: Color(0xFF1C2450), accent: Color(0xFFFFC6A4)),
    ComBanner('christmas-cabin', 'Christmas Cabin', shade: Color(0xFF14284C), accent: Color(0xFFFFC27A)),
  ],
};

final moreComBanners = <ComBanner>[for (final banners in _moreBanners.values) ...banners];

/// Every scene of a [kind].
List<ComBanner> comBannersOf(ComBannerKind kind) => [
  for (final (i, banner) in newComBanners.indexed)
    if (_newKinds[i] == kind) banner,
  ..._moreBanners[kind]!,
];

/// What drifts past them, where something does (see [bannerMotes]).
const _moreMotes = <String, (_ComMote, int, int, bool)>{
  'lantern-steps': (_ComMote.dust, 0xffdfe4ff, 0xffffffff, false),
  'first-snow': (_ComMote.dust, 0xffffffff, 0xffffe8e4, false),
  'amber-valley': (_ComMote.leaf, 0xfff0862c, 0xffb8401c, false),
  'blossom-road': (_ComMote.leaf, 0xffffc4da, 0xfff08ab4, false),
  'warm-cabin': (_ComMote.dust, 0xffe4ecff, 0xffffffff, false),
  'summer-field': (_ComMote.dust, 0xfffff0b0, 0xffffffff, true),
  'moss-temple': (_ComMote.ember, 0xfff4ff9a, 0xffffffe0, true),
  'ash-mountain': (_ComMote.ember, 0xffff8a3a, 0xffffd890, true),
  'lavender-hour': (_ComMote.dust, 0xffffe0a8, 0xffe8c4ff, true),
  'hot-spring': (_ComMote.dust, 0xffffffff, 0xffe4ecff, false),
  'aurora-lake': (_ComMote.dust, 0xffd8fff4, 0xffffffff, false),
  'no-mercy': (_ComMote.ember, 0xffff4a5a, 0xffffc9b0, true),
  'christmas-village': (_ComMote.dust, 0xffffffff, 0xffe4e4ff, false),
  'santa-flight': (_ComMote.dust, 0xffffffff, 0xffdce8ff, false),
  'christmas-fir': (_ComMote.dust, 0xffffffff, 0xffffe8dc, false),
  'christmas-cabin': (_ComMote.dust, 0xffffffff, 0xffdcecff, false),
  'last-round': (_ComMote.ember, 0xffffb04a, 0xffffe4b0, true),
  'bone-garden': (_ComMote.leaf, 0xffe8303f, 0xff8a1828, false),
  'tiger-grass': (_ComMote.ember, 0xffffe08a, 0xfffff4c8, true),
};

extension _MoreBanners on _BannerArt {
  void drawMore(String id) => drawPainted(id) || drawComic(id) || drawInk(id) || drawPrint(id) || drawDream(id) || drawPixel(id) || drawDusk(id) || drawPlan(id) || drawWild(id) || drawLegend(id) || drawChristmas(id);
}
