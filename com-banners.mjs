// The banners for the top of a COM profile. The app draws them (app/lib/ui/com_banners.dart and com_banners_more.dart,
// the same ids in the same order). Every one is a card style's: these go with the cards of batch claude-2 (bannerCard),
// and every other style has one under its own id. A banner is for whoever really has its card (com.mjs, bannerOwned), not
// for who may only wear it for now; nobody else sees it in the app. Ids are kept with people's profiles: never reuse or
// rename one.

/** Also collected by opening COM around Christmas, one a day in this order (com-christmas.mjs). */
export const christmasBanners = ['christmas-village', 'santa-flight', 'christmas-hearth', 'christmas-fir',
  'christmas-cabin'];

export const comBanners = ['clutch', 'sigil', 'starfall', 'panels', 'great-wave', 'jade-dragon', 'insert-coin',
  'last-train', 'site-plan', 'jelly-drift',
  'lantern-steps', 'first-snow', 'floating-lights', 'amber-valley', 'blossom-road', 'warm-cabin', 'storm-light',
  'summer-field', 'red-canyon', 'moss-temple', 'ash-mountain', 'rope-bridge', 'lavender-hour', 'lamplit-cove',
  'hot-spring', 'above-clouds', 'starry-camp', 'rice-terraces', 'aurora-lake', 'shipwreck-bay',
  'one-tap', 'no-mercy', 'ace-up', 'last-round', 'boom', 'hard-carry',
  'glitch', 'zero-fear', 'fast-hands', 'mvp', 'street-king', 'sticker-bomb', 'rival', 'rooftop', 'after-school',
  'final-boss', 'ramen-break', 'speed-run', 'cat-paws', 'cold-stare', 'ink-crane', 'ink-bamboo', 'ink-carp',
  'ink-raven', 'cloud-peaks', 'white-serpent', 'lone-wolf', 'bone-garden', 'wanderer', 'ink-octopus', 'red-fan',
  'thousand-cranes', 'snow-bridge', 'koi-leap', 'fox-wedding', 'thunder-drum', 'maple-boat', 'iris-marsh', 'owl-moon',
  'tiger-grass', 'moon-swing', 'glass-heart', 'pearl-tide', 'cloud-castle', 'sky-tram', 'wish-jar', 'aurora-fox',
  'angel-wing', 'soap-bubbles', 'snow-globe', 'moon-rabbit', 'paper-sea', 'pixel-dungeon', 'pixel-racer',
  'pixel-ocean', 'pixel-cafe', 'pixel-space', 'pixel-farm', 'pixel-dragon', 'pixel-snow', 'pixel-city',
  'pixel-castle', 'gas-station', 'ferris-wheel', 'drive-in', 'harbor-lights', 'desert-road', 'phone-booth',
  'rooftop-cats', 'night-market', 'night-diner', 'windmill-field', 'camp-van', 'canal-lanterns', 'field-strip',
  'sub-plan', 'star-map', 'radar-sweep', 'thermal', 'drone-view', 'circuit-heart', 'safe-cracker', 'sky-whale',
  'manta-night', 'coral-city', 'kraken', 'turtle-isle', 'mushroom-grove', 'firefly-river', 'hidden-falls', 'bonsai',
  'hummingbird', 'sleeping-giant', 'floating-isles', 'gryphon', 'potion-shelf', 'sword-stone', 'checkmate',
  'ice-throne', 'sun-gate', 'grand-final', 'trophy-room', 'breach', 'ten-seconds', 'night-vision', 'paper-planes',
  ...christmasBanners];

/** The card style a banner goes with. */
export const bannerCard = banner => comBanners.includes(banner) ? 'claude2-' + banner : banner;

/** The banner that goes with a card someone wears: its own, for one of batch claude-2 the scene it's made of, and for one
 * put together in the Customise menu its colours' or its frame's. Null: none. */
export function wornBanner(style) {
  if (!style || ['plain', 'banner', 'none'].includes(style)) return null;
  const [, colours, frame] = /^mix_([^_]+)_([^_]+)_/.exec(style) ?? [];
  if (colours) return wornBanner(/^[0-9a-f]{6}-[0-9a-f]{6}$/.test(colours) ? 'custom' : colours) ?? wornBanner(frame);
  if (/^custom-[0-9a-f]{6}-[0-9a-f]{6}$/.test(style)) return 'custom';
  return style.startsWith('claude2-') ? style.slice('claude2-'.length) : style;
}
