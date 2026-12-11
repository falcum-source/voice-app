// The picture an invite link shows when it's shared in another app (Discord, WhatsApp, ...): the same card the app
// shows for an invite (app/lib/ui/app_links.dart), drawn three times as big: "YOU'VE BEEN INVITED TO JOIN A SERVER",
// the banner, the server's picture, its name, "● 3 Online ● 6 Members" and a Join button in the server's colours.
// Drawn with sharp (an optional package): without it, the link shows the banner as before.
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const S = 3; // the app's card is 400 wide
const W = 400 * S, PAD = 14 * S, BANNER_H = 110 * S, ICON = 52 * S, BTN_H = 40 * S, BTN_MIN = 84 * S;
const BG = '#191B20', MUTED = '#B6BBC5', ACCENT = '#C9F569', ACCENT_INK = '#182509';
const FONTS = { bold: fileURLToPath(new URL('./fonts/Inter-Bold.ttf', import.meta.url)),
  semibold: fileURLToPath(new URL('./fonts/Inter-SemiBold.ttf', import.meta.url)) };
// The colours of letter pictures, as Avatar.colorFor in the app.
const LETTER_COLOURS = ['#8B5CF6', '#3B82F6', '#10B981', '#F59E0B', '#EF4444', '#EC4899', '#14B8A6'];

// sharp is looked for once, when the server starts.
let drawable = false;
const sharpLoaded = import('sharp').then(m => (drawable = existsSync(FONTS.bold) && existsSync(FONTS.semibold)) ? m.default : null,
  () => null);
const loadSharp = () => sharpLoaded;
/// Whether cards can be drawn here (sharp and the fonts are there; false until that's been looked at).
export const canDrawCards = () => drawable;

const xml = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' })[c]);
const hex = n => '#' + (n & 0xffffff).toString(16).padStart(6, '0');
const luminance = colour => {
  const [r, g, b] = [1, 3, 5].map(i => parseInt(colour.slice(i, i + 2), 16) / 255)
    .map(c => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};

// One line of text as a picture (transparent around it), cut short with "…" to fit [max] pixels.
async function text(sharp, words, { weight = 'bold', size, colour, spacing = 0, max = Infinity }) {
  const draw = async s => {
    const span = `<span foreground="${colour}" letter_spacing="${Math.round(spacing * 1024)}">${xml(s)}</span>`;
    const { data, info } = await sharp({ text: { text: span, font: `Inter ${weight === 'bold' ? 'Bold' : 'SemiBold'} ${size}px`, fontfile: FONTS[weight], rgba: true, dpi: 72 } })
      .png().toBuffer({ resolveWithObject: true });
    return { data, width: info.width, height: info.height };
  };
  let out = await draw(words);
  if (out.width <= max) return out;
  const chars = [...words];
  let lo = 0, hi = chars.length;
  while (lo < hi) { // the most characters that still fit
    const mid = Math.ceil((lo + hi) / 2);
    if ((await draw(chars.slice(0, mid).join('').trimEnd() + '…')).width <= max) lo = mid; else hi = mid - 1;
  }
  return draw(chars.slice(0, lo).join('').trimEnd() + '…');
}

const rounded = (w, h, r, fill = '#fff') =>
  Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><rect width="${w}" height="${h}" rx="${r}" ry="${r}" fill="${fill}"/></svg>`);

// A picture cut to [w]×[h] (cover) with rounded corners; null if it can't be read.
async function roundedPicture(sharp, bytes, w, h, r) {
  try {
    return await sharp(Buffer.from(bytes)).resize(w, h, { fit: 'cover' })
      .composite([{ input: rounded(w, h, r), blend: 'dest-in' }]).png().toBuffer();
  } catch { return null; }
}

/// The card as a PNG, or null without sharp. [banner] and [icon]: the pictures' bytes, if the server has them.
/// [button]: { color, effect } as the server's owner styled it.
export async function inviteCard({ name, online = null, members, banner = null, icon = null, button = {} }) {
  const sharp = await loadSharp();
  if (!sharp) return null;
  const layers = [];
  let y = PAD;
  const header = await text(sharp, 'YOU’VE BEEN INVITED TO JOIN A SERVER', { size: 11 * S, colour: MUTED, spacing: .6 * S });
  layers.push({ input: header.data, left: PAD, top: y });
  y += header.height + 10 * S;
  const bannerPicture = banner && await roundedPicture(sharp, banner, W - 2 * PAD, BANNER_H, 8 * S);
  if (bannerPicture) {
    layers.push({ input: bannerPicture, left: PAD, top: y });
    y += BANNER_H + 12 * S;
  }
  const rowTop = y;
  // The server's picture, else its first letters on a colour.
  let iconPicture = icon && await roundedPicture(sharp, icon, ICON, ICON, Math.round(ICON * .26));
  if (!iconPicture) {
    const colour = LETTER_COLOURS[[...String(name)].join('').split('').reduce((a, c) => a + c.charCodeAt(0), 0) % LETTER_COLOURS.length];
    const letters = await text(sharp, [...String(name).trim()].slice(0, 2).join('').toUpperCase() || '?',
      { size: Math.round(ICON * .34), colour: '#FFFFFF' });
    iconPicture = await sharp(rounded(ICON, ICON, Math.round(ICON * .26), colour))
      .composite([{ input: letters.data, left: Math.round((ICON - letters.width) / 2), top: Math.round((ICON - letters.height) / 2) }])
      .png().toBuffer();
  }
  layers.push({ input: iconPicture, left: PAD, top: rowTop });

  // The Join button, on the right.
  const rainbow = button.effect === 'rainbow';
  const fill = button.color == null ? ACCENT : hex(button.color);
  const ink = rainbow ? '#000000' : button.color == null ? ACCENT_INK : luminance(fill) > .45 ? '#000000' : '#FFFFFF';
  const label = await text(sharp, 'Join', { size: 14 * S, colour: ink });
  const btnW = Math.max(BTN_MIN, label.width + 32 * S);
  const btnLeft = W - PAD - btnW, btnTop = rowTop + Math.round((ICON - BTN_H) / 2);
  const paint = rainbow
    ? `<defs><linearGradient id="g"><stop offset="0" stop-color="#FF7373"/><stop offset=".5" stop-color="#FFFF73"/><stop offset="1" stop-color="#73FF73"/></linearGradient></defs>`
    : '';
  const glow = button.effect === 'glow' ? 14 * S : 0;
  const btnSvg = `<svg xmlns="http://www.w3.org/2000/svg" width="${btnW + 2 * glow}" height="${BTN_H + 2 * glow}">${paint}` +
    (glow ? `<defs><filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="${glow / 2.5}"/></filter></defs>` +
      `<rect x="${glow}" y="${glow}" width="${btnW}" height="${BTN_H}" rx="${10 * S}" fill="${fill}" opacity=".7" filter="url(#b)"/>` : '') +
    `<rect x="${glow}" y="${glow}" width="${btnW}" height="${BTN_H}" rx="${10 * S}" fill="${rainbow ? 'url(#g)' : fill}"/></svg>`;
  layers.push({ input: Buffer.from(btnSvg), left: btnLeft - glow, top: btnTop - glow });
  layers.push({ input: label.data, left: btnLeft + Math.round((btnW - label.width) / 2), top: btnTop + Math.round((BTN_H - label.height) / 2) });

  // The name and the counts, between the picture and the button.
  const textLeft = PAD + ICON + 12 * S, textMax = btnLeft - 12 * S - textLeft;
  const title = await text(sharp, name, { size: 16 * S, colour: '#FFFFFF', max: textMax });
  const counts = [];
  if (online != null) counts.push(['#3BA55C', `${online} Online`]);
  counts.push(['#80848E', `${members} ${members === 1 ? 'Member' : 'Members'}`]);
  const countPictures = await Promise.all(counts.map(([, words]) => text(sharp, words, { weight: 'semibold', size: 13 * S, colour: MUTED })));
  const lineH = Math.max(...countPictures.map(p => p.height));
  const blockH = title.height + 2 * S + lineH;
  const titleTop = rowTop + Math.round((ICON - blockH) / 2);
  layers.push({ input: title.data, left: textLeft, top: titleTop });
  let x = textLeft;
  const countTop = titleTop + title.height + 2 * S;
  const dot = 8 * S;
  for (const [i, [colour]] of counts.entries()) {
    const p = countPictures[i];
    if (x + dot + 5 * S + p.width > btnLeft - 12 * S) break;
    layers.push({ input: Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${dot}" height="${dot}"><circle cx="${dot / 2}" cy="${dot / 2}" r="${dot / 2}" fill="${colour}"/></svg>`),
      left: x, top: countTop + Math.round((lineH - dot) / 2) });
    x += dot + 5 * S;
    layers.push({ input: p.data, left: x, top: countTop + Math.round((lineH - p.height) / 2) });
    x += p.width + 12 * S;
  }

  const H = rowTop + ICON + PAD;
  return sharp(rounded(W, H, 12 * S, BG)).composite(layers).png().toBuffer();
}
