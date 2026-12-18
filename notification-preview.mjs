const segmenter = new Intl.Segmenter('en', { granularity: 'grapheme' });

export function notificationPreview(text) {
  if (text.length <= 120) return text;
  let n = 0;
  for (const { index } of segmenter.segment(text)) {
    if (++n > 120 || index >= 1024) return text.slice(0, index) + '…';
  }
  return text;
}
