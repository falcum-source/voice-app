// The picture an invite link shows when it's shared in another app (Discord, WhatsApp, ...): the card the app shows
// for an invite (app/lib/ui/app_links.dart), drawn bigger: the banner, the server's picture, its name,
// "● 3 Online ● 6 Members" and a Join button in the server's colours. The words "You're invited to …" are the link's
// title, above the picture. A GIF banner or server picture moves in it too (an animated GIF, drawn a bit smaller).
// Drawn with sharp (an optional package): without it, the link shows the banner as before.
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const BG = '#191B20', MUTED = '#B6BBC5', ACCENT = '#C9F569', ACCENT_INK = '#182509';
const FONTS = { bold: fileURLToPath(new URL('./fonts/Inter-Bold.ttf', import.meta.url)),
  semibold: fileURLToPath(new URL('./fonts/Inter-SemiBold.ttf', import.meta.url)) };
// The colours of letter pictures, as Avatar.colorFor in the app.
const LETTER_COLOURS = ['#8B5CF6', '#3B82F6', '#10B981', '#F59E0B', '#EF4444', '#EC4899', '#14B8A6'];
// A moving card: at most this many frames (about 6 seconds of a GIF), so it stays quick to draw and small to send.
const MAX_FRAMES = 150;

// sharp is looked for once, when the server starts.
let drawable = false;
const sharpLoaded = import('sharp').then(m => (drawable = existsSync(FONTS.bold) && existsSync(FONTS.semibold)) ? m.default : null,
  () => null);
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
async function text(sharp, words, { weight = 'bold', size, colour, max = Infinity }) {
  const draw = async s => {
    const { data, info } = await sharp({ text: { text: `<span foreground="${colour}">${xml(s)}</span>`,
      font: `Inter ${weight === 'bold' ? 'Bold' : 'SemiBold'} ${size}px`, fontfile: FONTS[weight], rgba: true, dpi: 72 } })
      .png().toBuffer({ resolveWithObject: true });
    return { data, width: info.width, height: info.height };
  };
  const out = await draw(words);
  if (out.width <= max) return out;
  const chars = [...words];
  let lo = 0, hi = chars.length;
  while (lo < hi) { // the most characters that still fit
    const mid = Math.ceil((lo + hi) / 2);
    if ((await draw(chars.slice(0, mid).join('').trimEnd() + '…')).width <= max) lo = mid; else hi = mid - 1;
  }
  return draw(chars.slice(0, lo).join('').trimEnd() + '…');
}

const svg = (w, h, inner) => Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}">${inner}</svg>`);
const rounded = (w, h, r, fill = '#fff') => svg(w, h, `<rect width="${w}" height="${h}" rx="${r}" ry="${r}" fill="${fill}"/>`);

// A picture's frames (one for a still picture), cut to [w]×[h] (cover) with rounded corners, and how long each shows.
// null if it can't be read.
async function frames(sharp, bytes, w, h, r, moving) {
  try {
    const input = Buffer.from(bytes);
    const meta = await sharp(input).metadata();
    const count = moving ? Math.min(meta.pages ?? 1, MAX_FRAMES) : 1;
    const out = [];
    for (let page = 0; page < count; page++) {
      out.push(await sharp(input, { page }).resize(w, h, { fit: 'cover' })
        .composite([{ input: rounded(w, h, r), blend: 'dest-in' }]).png().toBuffer());
    }
    const delays = count > 1 ? (meta.delay ?? []).slice(0, count).map(d => (d > 10 ? d : 100)) : [];
    return { pictures: out, delays };
  } catch { return null; }
}

// The card's frames when the banner and the server's picture move at their own speeds: for each card frame, which frame
// of each picture shows and for how long (ms). It runs until both pictures end together (when that's within
// MAX_LOOP_MS), else for the longer one's length, and never changes faster than every 20 ms (apps slow quicker frames).
const MAX_LOOP_MS = 12000, MAX_CARD_FRAMES = 200, MIN_DELAY = 20;
export function timeline(...pictures) {
  const tracks = pictures.map(p => {
    const n = p?.pictures?.length ?? 1;
    const delays = n > 1 ? Array.from({ length: n }, (_, i) => Math.max(MIN_DELAY, p.delays?.[i] ?? 100)) : [];
    return { n, delays, length: delays.reduce((a, b) => a + b, 0) };
  });
  const lengths = tracks.filter(t => t.n > 1).map(t => t.length);
  const gcd = (a, b) => (b ? gcd(b, a % b) : a);
  const lcm = lengths.reduce((a, b) => (a / gcd(a, b)) * b, 1);
  const total = lcm <= MAX_LOOP_MS ? lcm : Math.max(...lengths);
  // Every moment one of the pictures changes frame.
  const changes = new Set([0]);
  for (const t of tracks) if (t.n > 1) for (let at = 0, i = 0; at < total; at += t.delays[i++ % t.n]) changes.add(at);
  let times = [...changes].sort((a, b) => a - b);
  times = times.filter((at, i) => i === 0 || at - times[i - 1] >= MIN_DELAY); // too quick to show apart
  while (times.length > MAX_CARD_FRAMES) times = times.filter((_, i) => i % 2 === 0); // drop every other frame
  const frameAt = (t, at) => {
    if (t.n < 2) return 0;
    let ms = at % t.length, i = 0;
    while (ms >= t.delays[i]) ms -= t.delays[i++];
    return i;
  };
  const delays = times.map((at, i) => Math.max(MIN_DELAY, Math.round(((times[i + 1] ?? total) - at) / 10) * 10));
  return { bannerAt: times.map(at => frameAt(tracks[0], at)), iconAt: times.map(at => frameAt(tracks[1], at)), delays };
}

const pagesOf = async (sharp, bytes) => {
  try { return bytes ? (await sharp(Buffer.from(bytes)).metadata()).pages ?? 1 : 1; } catch { return 1; }
};

/// The card, or null without sharp: { bytes, type } (a PNG, or a GIF when the banner or picture moves).
/// [banner] and [icon]: the pictures' bytes, if the server has them. [button]: { color, effect } as the owner styled it.
export async function inviteCard({ name, online = null, members, banner = null, icon = null, button = {} }) {
  const sharp = await sharpLoaded;
  if (!sharp) return null;
  const moving = (await pagesOf(sharp, banner)) > 1 || (await pagesOf(sharp, icon)) > 1;
  const S = moving ? 1.5 : 3; // the app's card is 400 wide
  const u = n => Math.round(n * S);
  const W = u(400), PAD = u(14), BANNER_H = u(110), ICON = u(52), BTN_H = u(40), BTN_MIN = u(84);

  const layers = [];
  let y = PAD;
  const bannerFrames = banner && await frames(sharp, banner, W - 2 * PAD, BANNER_H, u(8), moving);
  const bannerTop = y;
  if (bannerFrames) y += BANNER_H + u(12);
  const rowTop = y;
  // The server's picture, else its first letters on a colour.
  let iconFrames = icon && await frames(sharp, icon, ICON, ICON, Math.round(ICON * .26), moving);
  if (!iconFrames) {
    const colour = LETTER_COLOURS[[...String(name)].join('').split('').reduce((a, c) => a + c.charCodeAt(0), 0) % LETTER_COLOURS.length];
    const letters = await text(sharp, [...String(name).trim()].slice(0, 2).join('').toUpperCase() || '?',
      { size: Math.round(ICON * .34), colour: '#FFFFFF' });
    iconFrames = { delays: [], pictures: [await sharp(rounded(ICON, ICON, Math.round(ICON * .26), colour))
      .composite([{ input: letters.data, left: Math.round((ICON - letters.width) / 2), top: Math.round((ICON - letters.height) / 2) }])
      .png().toBuffer()] };
  }

  // The Join button, on the right.
  const rainbow = button.effect === 'rainbow';
  const fill = button.color == null ? ACCENT : hex(button.color);
  const ink = rainbow ? '#000000' : button.color == null ? ACCENT_INK : luminance(fill) > .45 ? '#000000' : '#FFFFFF';
  const label = await text(sharp, 'Join', { size: u(14), colour: ink });
  const btnW = Math.max(BTN_MIN, label.width + u(32));
  const btnLeft = W - PAD - btnW, btnTop = rowTop + Math.round((ICON - BTN_H) / 2);
  const glow = button.effect === 'glow' ? u(14) : 0;
  layers.push({ left: btnLeft - glow, top: btnTop - glow, input: svg(btnW + 2 * glow, BTN_H + 2 * glow,
    (rainbow ? '<defs><linearGradient id="g"><stop offset="0" stop-color="#FF7373"/><stop offset=".5" stop-color="#FFFF73"/><stop offset="1" stop-color="#73FF73"/></linearGradient></defs>' : '') +
    (glow ? `<defs><filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="${glow / 2.5}"/></filter></defs>` +
      `<rect x="${glow}" y="${glow}" width="${btnW}" height="${BTN_H}" rx="${u(10)}" fill="${fill}" opacity=".7" filter="url(#b)"/>` : '') +
    `<rect x="${glow}" y="${glow}" width="${btnW}" height="${BTN_H}" rx="${u(10)}" fill="${rainbow ? 'url(#g)' : fill}"/>`) });
  layers.push({ input: label.data, left: btnLeft + Math.round((btnW - label.width) / 2), top: btnTop + Math.round((BTN_H - label.height) / 2) });

  // The name and the counts, between the picture and the button.
  const textLeft = PAD + ICON + u(12), textMax = btnLeft - u(12) - textLeft;
  const title = await text(sharp, name, { size: u(16), colour: '#FFFFFF', max: textMax });
  const counts = [];
  if (online != null) counts.push(['#3BA55C', `${online} Online`]);
  counts.push(['#80848E', `${members} ${members === 1 ? 'Member' : 'Members'}`]);
  const countPictures = await Promise.all(counts.map(([, words]) => text(sharp, words, { weight: 'semibold', size: u(13), colour: MUTED })));
  const lineH = Math.max(...countPictures.map(p => p.height));
  const titleTop = rowTop + Math.round((ICON - (title.height + u(2) + lineH)) / 2);
  layers.push({ input: title.data, left: textLeft, top: titleTop });
  let x = textLeft;
  const countTop = titleTop + title.height + u(2);
  const dot = u(8);
  for (const [i, [colour]] of counts.entries()) {
    const p = countPictures[i];
    if (x + dot + u(5) + p.width > btnLeft - u(12)) break;
    layers.push({ input: svg(dot, dot, `<circle cx="${dot / 2}" cy="${dot / 2}" r="${dot / 2}" fill="${colour}"/>`),
      left: x, top: countTop + Math.round((lineH - dot) / 2) });
    x += dot + u(5);
    layers.push({ input: p.data, left: x, top: countTop + Math.round((lineH - p.height) / 2) });
    x += p.width + u(12);
  }

  const H = rowTop + ICON + PAD;
  const frame = async (b, c) => {
    const moved = [];
    if (bannerFrames) moved.push({ input: bannerFrames.pictures[b], left: PAD, top: bannerTop });
    moved.push({ input: iconFrames.pictures[c], left: PAD, top: rowTop });
    return sharp(rounded(W, H, u(12), BG)).composite([...moved, ...layers]);
  };
  // Each moving picture keeps its own speed: the card's frames change whenever either picture's frame does.
  const moved = [bannerFrames, iconFrames].filter(f => f && f.pictures.length > 1);
  if (!moved.length) return { bytes: await (await frame(0, 0)).png().toBuffer(), type: 'image/png' };
  const { bannerAt, iconAt, delays } = timeline(bannerFrames, iconFrames);
  const pictures = [];
  for (let i = 0; i < delays.length; i++) pictures.push(await (await frame(bannerAt[i], iconAt[i])).png().toBuffer());
  const bytes = await sharp(pictures, { join: { animated: true } })
    .gif({ delay: delays, loop: 0, effort: 1, reuse: false, interFrameMaxError: 8 }).toBuffer();
  return { bytes, type: 'image/gif' };
}
