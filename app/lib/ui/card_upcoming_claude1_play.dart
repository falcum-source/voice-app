part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): casino, arcade, sport and city.

const _c1PlayStyles = <CardStyle>[
  CardStyle('claude1-high-roller', 'High roller', colors: [Color(0xFF0E4A30), Color(0xFF07291C), Color(0xFF020F0A)], decor: CardDecor.highroller),
  CardStyle('claude1-vegas-nights', 'Vegas nights', colors: [Color(0xFF2A0E3A), Color(0xFF160822), Color(0xFF07030D)], decor: CardDecor.vegas),
  CardStyle('claude1-gold-rush', 'Gold rush', colors: [Color(0xFF3A2A0A), Color(0xFF1E1608), Color(0xFF0A0704)], decor: CardDecor.goldrush),
  CardStyle('claude1-ace-high', 'Ace high', colors: [Color(0xFF1A1A20), Color(0xFF0F0F13), Color(0xFF060607)], decor: CardDecor.acehigh),
  CardStyle('claude1-arcade', 'Arcade', colors: [Color(0xFF1E1A4A), Color(0xFF100E2C), Color(0xFF050412)], decor: CardDecor.arcade),
  CardStyle('claude1-turbo', 'Turbo', colors: [Color(0xFF2A1010), Color(0xFF160A0C), Color(0xFF070405)], decor: CardDecor.turbo),
  CardStyle('claude1-champion', 'Champion', colors: [Color(0xFF1C2448), Color(0xFF10142C), Color(0xFF050712)], decor: CardDecor.champion),
  CardStyle('claude1-drop-zone', 'Drop zone', colors: [Color(0xFF1E4A6A), Color(0xFF123050), Color(0xFF061426)], decor: CardDecor.dropzone),
  CardStyle('claude1-neon-city', 'Neon city', colors: [Color(0xFF1C1040), Color(0xFF0E0A26), Color(0xFF04030E)], decor: CardDecor.neoncity),
  CardStyle('claude1-club-night', 'Club night', colors: [Color(0xFF220A3A), Color(0xFF120622), Color(0xFF06020E)], decor: CardDecor.clubnight),
];

const _c1PlayEffects = <CardDecor, _C1Effect>{
  CardDecor.highroller: _C1Effect('High roller', _c1PlayHighroller),
  CardDecor.vegas: _C1Effect('Vegas nights', _c1PlayVegas),
  CardDecor.goldrush: _C1Effect('Gold rush', _c1PlayGoldrush),
  CardDecor.acehigh: _C1Effect('Ace high', _c1PlayAcehigh),
  CardDecor.arcade: _C1Effect('Arcade', _c1PlayArcade),
  CardDecor.turbo: _C1Effect('Turbo', _c1PlayTurbo),
  CardDecor.champion: _C1Effect('Champion', _c1PlayChampion),
  CardDecor.dropzone: _C1Effect('Drop zone', _c1PlayDropzone),
  CardDecor.neoncity: _C1Effect('Neon city', _c1PlayNeoncity),
  CardDecor.clubnight: _C1Effect('Club night', _c1PlayClubnight),
};

// High roller: not drawn yet.
void _c1PlayHighroller(_C1 k) {}

// Vegas nights: not drawn yet.
void _c1PlayVegas(_C1 k) {}

// Gold rush: not drawn yet.
void _c1PlayGoldrush(_C1 k) {}

// Ace high: not drawn yet.
void _c1PlayAcehigh(_C1 k) {}

// Arcade: not drawn yet.
void _c1PlayArcade(_C1 k) {}

// Turbo: not drawn yet.
void _c1PlayTurbo(_C1 k) {}

// Champion: not drawn yet.
void _c1PlayChampion(_C1 k) {}

// Drop zone: not drawn yet.
void _c1PlayDropzone(_C1 k) {}

// Neon city: not drawn yet.
void _c1PlayNeoncity(_C1 k) {}

// Club night: not drawn yet.
void _c1PlayClubnight(_C1 k) {}
