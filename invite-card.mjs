// The picture an invite link shows when it's shared in another app (Discord, WhatsApp, ...): the card the app shows
// for an invite (app/lib/ui/app_links.dart), drawn bigger: the banner, the server's picture, its name,
// "● 3 Online ● 6 Members" and a Join button in the server's colours. The words "You're invited to …" are the link's
// title, above the picture. A GIF banner or server picture moves in it too (an animated GIF, drawn a bit smaller).
// Drawn with sharp (an optional package): without it, the link shows the banner as before.
import { core } from './core.mjs';
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const BG = '#191B20', MUTED = '#B6BBC5', ACCENT = '#C9F569', ACCENT_INK = '#182509';
const FONTS = { bold: fileURLToPath(new URL('./fonts/Inter-Bold.ttf', import.meta.url)),
  semibold: fileURLToPath(new URL('./fonts/Inter-SemiBold.ttf', import.meta.url)) };
// The colours of letter pictures, as Avatar.colorFor in the app.
const LETTER_COLOURS = ['#8B5CF6', '#3B82F6', '#10B981', '#F59E0B', '#EF4444', '#EC4899', '#14B8A6'];
// A moving card: at most this many frames (about 6 seconds of a GIF), so it stays quick to draw and small to send.
const MAX_FRAMES = 150;
// Reading a moving picture and putting the card together holds frames unpacked: at most this many pixels of the picture at
// a time, and this many bytes of the card (a longer one is packed frame by frame, which takes more work).
const READ_PIXELS = 5e6;
const MAX_UNPACKED = 128 * 1024 * 1024;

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

// A picture's frames (one for a still picture), cut to [w]×[h] (cover) with rounded corners, as pictures to lay on the
// card, and how long each shows. null if it can't be read.
async function frames(sharp, bytes, w, h, r, moving) {
  try {
    const input = Buffer.from(bytes);
    const meta = await sharp(input).metadata();
    const count = moving ? Math.min(meta.pages ?? 1, MAX_FRAMES) : 1;
    if (count === 1) {
      return { delays: [], pictures: [{ input: await sharp(input).resize(w, h, { fit: 'cover' })
        .composite([{ input: rounded(w, h, r), blend: 'dest-in' }]).png().toBuffer() }] };
    }
    const raw = { width: w, height: h, channels: 4 };
    const mask = { input: await sharp(rounded(w, h, r)).ensureAlpha().raw().toBuffer(), raw, blend: 'dest-in' };
    // To get to a frame of a GIF, all the ones before it are drawn first, so several are read at a time. Each is still made
    // smaller by itself, or their edges would run into each other.
    const some = Math.max(1, Math.min(15, Math.floor(READ_PIXELS / (meta.width * (meta.pageHeight ?? meta.height)))));
    const out = [];
    for (let page = 0; page < count; page += some) {
      const pages = Math.min(some, count - page);
      const { data, info } = await sharp(input, { page, pages }).raw().toBuffer({ resolveWithObject: true });
      const size = data.length / pages, whole = { width: info.width, height: info.height / pages, channels: info.channels };
      for (let i = 0; i < pages; i++) {
        out.push({ raw, input: await sharp(data.subarray(i * size, (i + 1) * size), { raw: whole }).resize(w, h, { fit: 'cover' })
          .composite([mask]).raw().toBuffer() });
      }
    }
    return { pictures: out, delays: (meta.delay ?? []).slice(0, count).map(d => (d > 10 ? d : 100)) };
  } catch { return null; }
}

// The card's frames when the banner and the server's picture move at their own speeds: for each card frame, which frame
// of each picture shows and for how long (ms). It runs until both pictures end together (when that's within
// 12 seconds), else for the longer one's length. Rust merges the two schedules in core/timeline.rs.
export function timeline(banner, icon) {
  const count = p => p?.pictures?.length > 1 ? p.pictures.length : 0;
  const split = count(banner), n = split + count(icon);
  const input = core.card_delays(n);
  const delays = new Uint32Array(core.memory.buffer, input, n);
  for (let i = 0; i < n; i++) {
    delays[i] = Math.max(20, (i < split ? banner.delays?.[i] : icon.delays?.[i - split]) ?? 100);
  }
  const length = core.card_schedule(split);
  const frames = new Uint32Array(core.memory.buffer, core.card_frames(), 3 * length);
  const column = offset => Array.from({ length }, (_, i) => frames[i * 3 + offset]);
  return { bannerAt: column(0), iconAt: column(1), delays: column(2) };
}

const pagesOf = async (sharp, bytes) => {
  try { return bytes ? (await sharp(Buffer.from(bytes)).metadata()).pages ?? 1 : 1; } catch { return 1; }
};

/// The card, or null without sharp: { bytes, type } (a PNG, or a GIF when the banner or picture moves).
/// [banner] and [icon]: the pictures' bytes, if the server has them. [button]: { color, effect } as the owner styled it.
export async function inviteCard({ name, online = null, members, banner = null, icon = null, button = {}, unpacked = MAX_UNPACKED }) {
  const sharp = await sharpLoaded;
  if (!sharp) return null;
  const moving = (await pagesOf(sharp, banner)) > 1 || (await pagesOf(sharp, icon)) > 1;
  const S = moving ? 1.5 : 3; // the app's card is 400 wide
  const u = n => Math.round(n * S);
  const W = u(400), PAD = u(14), BANNER_H = u(110), ICON = u(52), BTN_H = u(40), BTN_MIN = u(84);

  const layers = [];
  let y = PAD;
  let bannerFrames = banner && await frames(sharp, banner, W - 2 * PAD, BANNER_H, u(8), moving);
  const bannerTop = y;
  if (bannerFrames) y += BANNER_H + u(12);
  const rowTop = y;
  // The server's picture, else its first letters on a colour.
  let iconFrames = icon && await frames(sharp, icon, ICON, ICON, Math.round(ICON * .26), moving);
  if (!iconFrames) {
    const colour = LETTER_COLOURS[[...String(name)].join('').split('').reduce((a, c) => a + c.charCodeAt(0), 0) % LETTER_COLOURS.length];
    const letters = await text(sharp, [...String(name).trim()].slice(0, 2).join('').toUpperCase() || '?',
      { size: Math.round(ICON * .34), colour: '#FFFFFF' });
    iconFrames = { delays: [], pictures: [{ input: await sharp(rounded(ICON, ICON, Math.round(ICON * .26), colour))
      .composite([{ input: letters.data, left: Math.round((ICON - letters.width) / 2), top: Math.round((ICON - letters.height) / 2) }])
      .png().toBuffer() }] };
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
  const card = sharp(rounded(W, H, u(12), BG));
  const moved = (b, c) => [...(bannerFrames ? [{ ...bannerFrames.pictures[b], left: PAD, top: bannerTop }] : []),
    { ...iconFrames.pictures[c], left: PAD, top: rowTop }];
  // Each moving picture keeps its own speed: the card's frames change whenever either picture's frame does.
  if (![bannerFrames, iconFrames].some(f => f && f.pictures.length > 1)) {
    return { bytes: await card.composite([...moved(0, 0), ...layers]).png().toBuffer(), type: 'image/png' };
  }
  const { bannerAt, iconAt, delays } = timeline(bannerFrames, iconFrames);
  // What stands still is drawn once, and only the pictures again for each frame. (A name in letters tall enough to reach
  // over the banner stays on top of it, with whatever comes after it.)
  const overlaps = layers.findIndex(l => l.left < PAD + ICON || (bannerFrames && l.top < bannerTop + BANNER_H));
  const onTop = overlaps < 0 ? [] : layers.splice(overlaps);
  const still = await card.composite(layers).ensureAlpha().raw().toBuffer(), raw = { width: W, height: H, channels: 4 };
  const frame = i => sharp(still, { raw }).composite([...moved(bannerAt[i], iconAt[i]), ...onTop]);
  let input, options;
  if (still.length * delays.length <= unpacked) {
    input = Buffer.allocUnsafe(still.length * delays.length);
    options = { raw: { ...raw, height: H * delays.length, pageHeight: H } };
    for (let i = 0; i < delays.length; i++) (await frame(i).raw().toBuffer()).copy(input, i * still.length);
  } else {
    input = [];
    options = { join: { animated: true } };
    for (let i = 0; i < delays.length; i++) input.push(await frame(i).png().toBuffer());
  }
  bannerFrames = iconFrames = null; // tens of MB, not needed while the GIF is written
  const bytes = await sharp(input, options)
    .gif({ delay: delays, loop: 0, effort: 1, reuse: false, interFrameMaxError: 8 }).toBuffer();
  return { bytes, type: 'image/gif' };
}
