(() => {
  const badge = document.createElement('button');
  badge.style.cssText = 'position:fixed;bottom:18px;left:18px;z-index:2147483647;border:1px solid #9891ff;border-radius:20px;padding:10px 16px;background:#282051;color:white;font:600 14px system-ui;cursor:pointer';
  badge.textContent = 'Destinova · Waiting for a video · Stop sharing';
  document.documentElement.append(badge);
  const events = new AbortController();
  function detach() {
    clearInterval(timer);
    events.abort();
    badge.remove();
    chrome.runtime.onMessage.removeListener(receive);
  }
  function receive(message) { if (message.type === 'detach') detach(); }
  chrome.runtime.onMessage.addListener(receive);
  const send = message => chrome.runtime.sendMessage(message).catch(detach);
  badge.onclick = () => { send({type:'stop'}); detach(); };
  let last, at = 0;
  function sample() {
    const url = new URL(location.href);
    const short = url.pathname.startsWith('/shorts/');
    const id = url.pathname === '/watch' ? url.searchParams.get('v') :
      short || url.pathname.startsWith('/live/') ? url.pathname.split('/')[2] : null;
    const root = short ? document.querySelector('ytd-reel-video-renderer[is-active]') :
      document.querySelector('ytd-watch-flexy') || document;
    const video = root?.querySelector(short ? 'video' : '#movie_player video.html5-main-video');
    const loaded = root?.getAttribute?.('video-id');
    if (!id || !/^[\w-]{11}$/.test(id) || (loaded && loaded !== id) || !video ||
        !video.readyState || video.closest('.ad-showing,.ad-interrupting') || !Number.isFinite(video.currentTime)) {
      if (last) send({type:'idle'});
      last = null;
      badge.textContent = 'Destinova · Waiting for a video · Stop sharing';
      return;
    }
    const now = performance.now();
    const playing = !video.paused && !video.ended && !video.seeking && video.readyState >= 3;
    const position = Math.max(0,video.currentTime), rate = video.playbackRate;
    const elapsed = (now-at)/1000;
    if (last && last.video === id && last.playing === playing && last.rate === rate &&
        Math.abs(position-last.position-(playing ? elapsed*rate : 0)) < .4 && (!playing || elapsed < 3)) return;
    at = now;
    last = {type:'playback',video:id,playing,position,rate};
    badge.textContent = 'Destinova · Sharing this video · Stop sharing';
    send(last);
  }
  const timer = setInterval(sample, 500);
  for (const name of ['play','pause','seeked','playing','ratechange','yt-navigate-finish']) {
    document.addEventListener(name, sample, {capture:true,signal:events.signal});
  }
  sample();
})();
