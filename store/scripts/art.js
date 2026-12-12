const { chromium } = require('playwright');
const [,, root, out] = process.argv;
const arts = [ // name, css width, height, scale, kind
  ['box-art-1x1', 1080, 1080, 2, 'box'],
  ['poster-art-2x3', 720, 1080, 2, 'poster'],
  ['super-hero-art-16x9', 1920, 1080, 2, 'hero'],
];
(async () => {
  const b = await chromium.launch();
  for (const [name, w, h, dsf, kind] of arts) {
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: dsf, reducedMotion: 'reduce' });
    await p.goto(root + '/features.html', { waitUntil: 'networkidle' });
    await p.waitForTimeout(800);
    await p.evaluate(([w, h, kind]) => {
      const scr = document.querySelector('#notifications .mode[data-mode=win]').cloneNode(true);
      const ov = document.querySelector('#overlay .ov').cloneNode(true);
      scr.querySelector('.toast').classList.add('show'); scr.prepend(ov); scr.className = 'screen'; scr.removeAttribute('data-mode'); scr.style.cssText = 'display:block;aspect-ratio:16/10';
      document.body.innerHTML = '';
      const st = document.createElement('style'); st.textContent = `
        html,body{width:${w}px;height:${h}px;overflow:hidden;margin:0}
        body{background:radial-gradient(${w*.8}px ${h*.7}px at 15% 0%,rgba(201,245,105,.20),transparent 65%),
          radial-gradient(${w}px ${h*.8}px at 100% 100%,rgba(99,102,241,.24),transparent 65%),#121316;
          display:flex;align-items:center;justify-content:center;flex-direction:column}
        .logo{width:${kind==='poster'?300:380}px;height:${kind==='poster'?300:380}px;border-radius:22%;box-shadow:0 40px 120px rgba(201,245,105,.25)}
        .name{font-size:${kind==='poster'?84:96}px;font-weight:800;letter-spacing:-.03em;margin-top:44px}
        .tl{font-size:34px;color:var(--muted);margin-top:14px;text-align:center;line-height:1.35}
        .sha{filter:drop-shadow(0 40px 60px rgba(0,0,0,.5));position:absolute;right:5%;top:50%;transform:translateY(-50%);width:62%;zoom:1}
        .sha .screen{width:100%;box-shadow:none!important}
        .sha .toast{width:60%} .sha .ov{zoom:1.6} .sha .toast{zoom:1.6}`;
      document.head.appendChild(st);
      if (kind === 'hero') {
        const d = document.createElement('div'); d.className = 'sha'; d.appendChild(scr); document.body.appendChild(d);
      } else {
        document.body.innerHTML += `<img class="logo" src="/icons/Icon-512.png"><div class="name">Destinova</div>` +
          (kind === 'poster' ? `<div class="tl">Voice chat that keeps<br>your game loud</div>` : '');
      }
    }, [w, h, kind]);
    await p.waitForTimeout(800);
    await p.screenshot({ path: `${out}/${name}.png` });
    await p.close();
  }
  await b.close();
})();
