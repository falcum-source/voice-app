part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): gamer, tactical and guns.

const _c1GamerStyles = <CardStyle>[
  CardStyle('claude1-carbon', 'Carbon', colors: [Color(0xFF1C1D22), Color(0xFF121317), Color(0xFF08090B)], decor: CardDecor.carbon),
  CardStyle('claude1-tactical', 'Tactical', colors: [Color(0xFF10241A), Color(0xFF0A1711), Color(0xFF040A07)], decor: CardDecor.tactical),
  CardStyle('claude1-mech-core', 'Mech core', colors: [Color(0xFF2A2E36), Color(0xFF181B21), Color(0xFF0A0B0E)], decor: CardDecor.mechcore),
  CardStyle('claude1-neon-skull', 'Neon skull', colors: [Color(0xFF1A0A2C), Color(0xFF0E0619), Color(0xFF050209)], decor: CardDecor.neonskull),
  CardStyle('claude1-tracer-fire', 'Tracer fire', colors: [Color(0xFF2A1C10), Color(0xFF160F0A), Color(0xFF070504)], decor: CardDecor.tracers),
  CardStyle('claude1-marksman', 'Marksman', colors: [Color(0xFF0E2A30), Color(0xFF08181D), Color(0xFF03090B)], decor: CardDecor.marksman),
  CardStyle('claude1-camo', 'Night camo', colors: [Color(0xFF1E2A22), Color(0xFF121A15), Color(0xFF070B09)], decor: CardDecor.camo),
  CardStyle('claude1-engraved', 'Engraved gold', colors: [Color(0xFF22201C), Color(0xFF141310), Color(0xFF080706)], decor: CardDecor.engraved),
  CardStyle('claude1-rgb-room', 'RGB room', colors: [Color(0xFF16122A), Color(0xFF0C0A18), Color(0xFF040309)], decor: CardDecor.rgbroom),
  CardStyle('claude1-obsidian', 'Obsidian', colors: [Color(0xFF17171C), Color(0xFF0D0D11), Color(0xFF050506)], decor: CardDecor.obsidian),
];

const _c1GamerEffects = <CardDecor, _C1Effect>{
  CardDecor.carbon: _C1Effect('Carbon', _c1GamerCarbon),
  CardDecor.tactical: _C1Effect('Tactical', _c1GamerTactical),
  CardDecor.mechcore: _C1Effect('Mech core', _c1GamerMechcore),
  CardDecor.neonskull: _C1Effect('Neon skull', _c1GamerNeonskull),
  CardDecor.tracers: _C1Effect('Tracer fire', _c1GamerTracers),
  CardDecor.marksman: _C1Effect('Marksman', _c1GamerMarksman),
  CardDecor.camo: _C1Effect('Night camo', _c1GamerCamo),
  CardDecor.engraved: _C1Effect('Engraved gold', _c1GamerEngraved),
  CardDecor.rgbroom: _C1Effect('RGB room', _c1GamerRgbroom),
  CardDecor.obsidian: _C1Effect('Obsidian', _c1GamerObsidian),
};

// Carbon: not drawn yet.
void _c1GamerCarbon(_C1 k) {}

// Tactical: not drawn yet.
void _c1GamerTactical(_C1 k) {}

// Mech core: not drawn yet.
void _c1GamerMechcore(_C1 k) {}

// Neon skull: not drawn yet.
void _c1GamerNeonskull(_C1 k) {}

// Tracer fire: not drawn yet.
void _c1GamerTracers(_C1 k) {}

// Marksman: not drawn yet.
void _c1GamerMarksman(_C1 k) {}

// Night camo: not drawn yet.
void _c1GamerCamo(_C1 k) {}

// Engraved gold: not drawn yet.
void _c1GamerEngraved(_C1 k) {}

// RGB room: not drawn yet.
void _c1GamerRgbroom(_C1 k) {}

// Obsidian: not drawn yet.
void _c1GamerObsidian(_C1 k) {}
