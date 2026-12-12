const { chromium } = require('playwright');
const [,, root, out, only] = process.argv;
// id, headline (short, Store-style), sub, mode button to click, wait ms
const shots = [
  ['game-sound', 'Your game sound stays loud', 'Voice that never turns your game down.', null, 3500],
  ['overlay', 'See who’s talking, in game', 'An overlay that never shows up in your streams.', null, 1500],
  ['notifications', 'Messages and calls over your game', 'Answer without leaving the match.', 'win', 4500],
  ['chat-box', 'Chat over your game', 'DMs and channels in a box on top. One shortcut.', null, 4200],
  ['search', 'Find anything, fast', 'Ctrl+F, type a few letters, Enter.', 'pc', 5200],
  ['screen-sharing', 'Share your screen in 1080p60', 'Your game, a window or your camera, with sound.', 'share', 4000],
  ['cards', 'Your own profile card', 'Click anyone to see their picture, banner, mutual servers and friends.', null, 2500],
  ['appearance', 'Make it yours', 'Frosted glass, themes and colours.', null, 2500],
  ['voice', 'Voice the way you like it', '', null, 2500],
  ['more', 'Servers, chats and the fun stuff', '', null, 1500],
];
(async () => {
  const b = await chromium.launch();
  for (const [id, head, sub, mode, wait] of shots) {
    if (only && !only.split(',').includes(id)) continue;
    const p = await b.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 2, reducedMotion: 'reduce' });
    await p.goto(root + '/features.html', { waitUntil: 'networkidle' });
    await p.evaluate(([id, head, sub]) => {
      const s = document.getElementById(id);
      document.querySelectorAll('body > *').forEach(e => { if (!e.contains(s) && e.tagName !== 'SCRIPT') e.style.display = 'none'; });
      let n = s.parentElement; while (n && n !== document.body) { [...n.children].forEach(c => { if (c !== s && !c.contains(s)) c.style.display = 'none'; }); n = n.parentElement; }
      s.querySelector('h2').textContent = head;
      const ps = s.querySelectorAll('.wrap > div:first-child p'); ps.forEach((x, i) => { if (i) x.remove(); });
      if (ps[0]) ps[0].textContent = sub || ps[0].textContent;
      if (!sub && ps[0] && ps[0].textContent.length > 170) ps[0].textContent = ps[0].textContent.replace(/^(.{0,170}[.!]).*$/s, '$1');
      const brand = document.createElement('div'); brand.className = 'st-brand';
      brand.innerHTML = '<img src="/icons/Icon-192.png"><span>Destinova</span>';
      s.querySelector('.wrap > div:first-child').prepend(brand);
      const st = document.createElement('style'); st.textContent = `
        html,body{width:1920px;height:1080px;overflow:hidden;scroll-behavior:auto}
        body{background:radial-gradient(900px 700px at 0% 0%,rgba(201,245,105,.14),transparent 65%),radial-gradient(1000px 800px at 100% 100%,rgba(99,102,241,.16),transparent 65%),#121316}
        #${id}{border:0!important;padding:0!important;height:1080px;display:flex;align-items:center}
        #${id} .wrap{max-width:none!important;width:100%;padding:0 110px!important;display:grid!important;grid-template-columns:560px 1fr!important;gap:90px!important}
        #${id} .visual{order:2!important;zoom:1.9}
        #cards .visual{zoom:2.4}
        #${id} .visual.tiles{zoom:1.5}
        #${id} .tags,#${id} .how,#${id} .modes,#${id} .steps,#${id} .keys{display:none!important}
        #${id} h2{font-size:78px!important;line-height:1.04!important;letter-spacing:-.025em;margin:0 0 26px!important}
        #${id} .wrap > div:first-child p{font-size:28px!important;line-height:1.45;color:var(--muted)}
        .st-brand{display:flex;align-items:center;gap:14px;font-weight:700;font-size:26px;margin-bottom:38px}
        .st-brand img{width:52px;height:52px;border-radius:13px}`;
      document.head.appendChild(st);
    }, [id, head, sub]);
    if (mode) await p.evaluate(([id, m]) => document.querySelector(`#${id} .modes button[data-mode="${m}"]`)?.click(), [id, mode]);
    await p.waitForTimeout(1800);
    await p.screenshot({ path: `${out}/${id}.png` });
    await p.close();
  }
  await b.close();
})();
