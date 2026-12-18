part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): girly, cozy and calm.

const _c1CuteStyles = <CardStyle>[
  CardStyle('claude1-magical-girl', 'Magical girl', colors: [Color(0xFF6A2C72), Color(0xFF3A1C58), Color(0xFF1A0E30)], decor: CardDecor.magicalgirl),
  CardStyle('claude1-sakura-breeze', 'Sakura breeze', colors: [Color(0xFF5C2A48), Color(0xFF341A36), Color(0xFF160C1C)], decor: CardDecor.sakurabreeze),
  CardStyle('claude1-cotton-sky', 'Cotton candy sky', colors: [Color(0xFF4E3A7A), Color(0xFF5A3468), Color(0xFF2A1A40)], decor: CardDecor.cottonsky),
  CardStyle('claude1-crystal-wings', 'Crystal butterflies', colors: [Color(0xFF2A2A66), Color(0xFF1E1A48), Color(0xFF0C0A22)], decor: CardDecor.crystalwings),
  CardStyle('claude1-sweetheart', 'Sweetheart', colors: [Color(0xFF6E2444), Color(0xFF421632), Color(0xFF1C0A1A)], decor: CardDecor.sweetheart),
  CardStyle('claude1-moon-bunny', 'Moon bunny', colors: [Color(0xFF34306E), Color(0xFF201E4C), Color(0xFF0E0C26)], decor: CardDecor.moonbunny),
  CardStyle('claude1-kitty', 'Kitty', colors: [Color(0xFF6A3A4A), Color(0xFF3E2236), Color(0xFF1A0E1C)], decor: CardDecor.kitty),
  CardStyle('claude1-lofi', 'Lo-fi night', colors: [Color(0xFF2E2A52), Color(0xFF1C1A38), Color(0xFF0C0A1C)], decor: CardDecor.lofi),
  CardStyle('claude1-deep-ocean', 'Deep ocean', colors: [Color(0xFF0E3E5C), Color(0xFF07243E), Color(0xFF020C1A)], decor: CardDecor.deepocean),
  CardStyle('claude1-mist-forest', 'Misty forest', colors: [Color(0xFF1E3A34), Color(0xFF10231F), Color(0xFF060E0D)], decor: CardDecor.mistforest),
];

const _c1CuteEffects = <CardDecor, _C1Effect>{
  CardDecor.magicalgirl: _C1Effect('Magical girl', _c1CuteMagicalgirl),
  CardDecor.sakurabreeze: _C1Effect('Sakura breeze', _c1CuteSakurabreeze),
  CardDecor.cottonsky: _C1Effect('Cotton candy sky', _c1CuteCottonsky),
  CardDecor.crystalwings: _C1Effect('Crystal butterflies', _c1CuteCrystalwings),
  CardDecor.sweetheart: _C1Effect('Sweetheart', _c1CuteSweetheart),
  CardDecor.moonbunny: _C1Effect('Moon bunny', _c1CuteMoonbunny),
  CardDecor.kitty: _C1Effect('Kitty', _c1CuteKitty),
  CardDecor.lofi: _C1Effect('Lo-fi night', _c1CuteLofi),
  CardDecor.deepocean: _C1Effect('Deep ocean', _c1CuteDeepocean),
  CardDecor.mistforest: _C1Effect('Misty forest', _c1CuteMistforest),
};

// Magical girl: not drawn yet.
void _c1CuteMagicalgirl(_C1 k) {}

// Sakura breeze: not drawn yet.
void _c1CuteSakurabreeze(_C1 k) {}

// Cotton candy sky: not drawn yet.
void _c1CuteCottonsky(_C1 k) {}

// Crystal butterflies: not drawn yet.
void _c1CuteCrystalwings(_C1 k) {}

// Sweetheart: not drawn yet.
void _c1CuteSweetheart(_C1 k) {}

// Moon bunny: not drawn yet.
void _c1CuteMoonbunny(_C1 k) {}

// Kitty: not drawn yet.
void _c1CuteKitty(_C1 k) {}

// Lo-fi night: not drawn yet.
void _c1CuteLofi(_C1 k) {}

// Deep ocean: not drawn yet.
void _c1CuteDeepocean(_C1 k) {}

// Misty forest: not drawn yet.
void _c1CuteMistforest(_C1 k) {}
