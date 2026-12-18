part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): fantasy adventure, tabletop and myth.

const _c1QuestStyles = <CardStyle>[
  CardStyle('claude1-legendary-loot', 'Legendary loot', colors: [Color(0xFF2E2210), Color(0xFF1A130C), Color(0xFF0A0705)], decor: CardDecor.loot),
  CardStyle('claude1-natural-20', 'Natural 20', colors: [Color(0xFF2A1048), Color(0xFF160A2A), Color(0xFF07040F)], decor: CardDecor.nat20),
  CardStyle('claude1-dungeon-crawl', 'Dungeon crawl', colors: [Color(0xFF2A2420), Color(0xFF17130F), Color(0xFF080605)], decor: CardDecor.dungeon),
  CardStyle('claude1-spellbook', 'Spellbook', colors: [Color(0xFF1A1E4A), Color(0xFF0E1030), Color(0xFF05061A)], decor: CardDecor.spellbook),
  CardStyle('claude1-dragon-hoard', 'Dragon hoard', colors: [Color(0xFF3A1A0A), Color(0xFF1E0E08), Color(0xFF0A0504)], decor: CardDecor.hoard),
  CardStyle('claude1-ronin', 'Ronin', colors: [Color(0xFF3A1414), Color(0xFF1E0C0E), Color(0xFF0A0506)], decor: CardDecor.ronin),
  CardStyle('claude1-corsair', 'Corsair', colors: [Color(0xFF12304A), Color(0xFF0A1C2E), Color(0xFF040B14)], decor: CardDecor.corsair),
  CardStyle('claude1-phoenix', 'Phoenix', colors: [Color(0xFF3A1206), Color(0xFF1E0A06), Color(0xFF0A0403)], decor: CardDecor.phoenix),
];

const _c1QuestEffects = <CardDecor, _C1Effect>{
  CardDecor.loot: _C1Effect('Legendary loot', _c1QuestLoot),
  CardDecor.nat20: _C1Effect('Natural 20', _c1QuestNat20),
  CardDecor.dungeon: _C1Effect('Dungeon crawl', _c1QuestDungeon),
  CardDecor.spellbook: _C1Effect('Spellbook', _c1QuestSpellbook),
  CardDecor.hoard: _C1Effect('Dragon hoard', _c1QuestHoard),
  CardDecor.ronin: _C1Effect('Ronin', _c1QuestRonin),
  CardDecor.corsair: _C1Effect('Corsair', _c1QuestCorsair),
  CardDecor.phoenix: _C1Effect('Phoenix', _c1QuestPhoenix),
};

// Legendary loot: not drawn yet.
void _c1QuestLoot(_C1 k) {}

// Natural 20: not drawn yet.
void _c1QuestNat20(_C1 k) {}

// Dungeon crawl: not drawn yet.
void _c1QuestDungeon(_C1 k) {}

// Spellbook: not drawn yet.
void _c1QuestSpellbook(_C1 k) {}

// Dragon hoard: not drawn yet.
void _c1QuestHoard(_C1 k) {}

// Ronin: not drawn yet.
void _c1QuestRonin(_C1 k) {}

// Corsair: not drawn yet.
void _c1QuestCorsair(_C1 k) {}

// Phoenix: not drawn yet.
void _c1QuestPhoenix(_C1 k) {}
