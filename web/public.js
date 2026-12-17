document.getElementById('year').textContent = new Date().getFullYear();
try {
  if (localStorage.getItem('flutter.token')) document.getElementById('open').textContent = 'Open app';
} catch { /* Storage is optional. */ }

const others = document.getElementById('others');
if (others) {
  const agent = navigator.userAgent;
  const ios = /iPhone|iPad|iPod/.test(agent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const device = ios ? 'ios' : /Android/.test(agent) ? 'android' : /Windows/.test(agent) ? 'windows' : null;
  if (device) {
    const cards = document.querySelectorAll('.installer');
    const showPlatforms = all => {
      cards.forEach(card => { card.hidden = !all && card.id !== device; });
      others.setAttribute('aria-expanded', String(all));
      others.textContent = all ? 'My platform only' : 'Other platforms';
    };
    others.hidden = false;
    showPlatforms(false);
    others.addEventListener('click', () => showPlatforms(others.getAttribute('aria-expanded') === 'false'));
  }

  // Releases may be hosted on GitHub. Keep local links when the manifest is unavailable.
  fetch('/downloads/latest.json')
    .then(response => response.ok ? response.json() : null)
    .then(release => {
      if (!release) return;
      for (const platform of ['windows', 'android']) {
        const path = release[platform]?.url;
        if (!path) continue;
        const url = new URL(path, location.origin);
        if (url.protocol !== 'https:' && url.origin !== location.origin) continue;
        document.querySelector('#' + platform + ' .primary').href = url.href;
      }
      const version = release.name || release.version;
      if (version) document.getElementById('version').textContent = ' · Version ' + version;
    })
    .catch(() => { /* Keep the default links. */ });
}
