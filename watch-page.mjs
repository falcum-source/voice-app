export const watchPage = String.raw`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Watch together · Destinova</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#10121b;color:#f5f6ff;font:16px/1.5 system-ui}
main{width:min(94%,1100px);margin:5vh auto}small{color:#aba5ff;letter-spacing:.15em;font-weight:700}
h1{font-size:clamp(24px,4vw,36px);margin:6px 0}p{color:#c2c6db}
form{padding:24px;background:#1c2030;border-radius:18px}label{display:block;font-weight:600}
input,button{padding:13px 16px;font:inherit;border:0;border-radius:10px;margin:10px 0}
input{width:100%;background:#10121b;color:white;border:1px solid #49506a}
button{background:#6554d9;color:white;font-weight:600;cursor:pointer}button:hover{background:#7866ee}
iframe{width:100%;height:100%;border:0}#stage{aspect-ratio:16/9;min-height:210px;background:black}
#notice{color:#ffcb98}
#browse:not([data-installed]),#browse[hidden]+#setup,#browse[data-installed]+#setup{display:none}
#setup{margin:18px 0;padding:16px;background:#1c2030;border-radius:14px}
#instructions{margin-top:16px}
dialog{width:min(440px,92vw);background:#1c2030;color:inherit;padding:24px;border:1px solid #474e69;border-radius:18px}
dialog::backdrop{background:#050611bc}
dialog h2{margin:0 0 12px;font-size:22px}
#cancel{background:#343951;margin-right:8px}
a{display:inline-block;background:#6554d9;color:white;font-weight:600;padding:12px 16px;border-radius:10px;text-decoration:none}
li{margin:8px 0}code{color:#c5bbff;overflow-wrap:anywhere}
</style>
<main><small>DESTINOVA / VOICE</small><h1>Watch together</h1>
<p id="status" role="status">Connecting to your call…</p>
<form hidden><label>YouTube video or live stream<input required type="url" placeholder="https://www.youtube.com/watch?v=…" autocomplete="off"></label>
<button>Host with a link</button><p>Each person streams directly from YouTube. Ask friends to open Watch together in this call.</p></form>
<button hidden id="browse">Follow Host · Open YouTube</button>
<section id="setup">
<button id="hostTab" aria-haspopup="dialog">Host from YouTube</button>
<dialog id="confirmDownload" aria-labelledby="downloadTitle" aria-describedby="downloadInfo">
<h2 id="downloadTitle">Download Follow Host?</h2>
<p id="downloadInfo">This extension lets your friends follow videos you open in a linked YouTube tab. You’ll need to install it manually in desktop Chrome or Edge. You can also host with a link without installing anything.</p>
<button id="cancel" autofocus>Cancel</button>
<a id="download" href="/watch/Follow-Host.zip" download>Download ZIP</a>
</dialog>
<p>Only the host needs this extension to switch videos automatically. Use desktop Chrome or Edge on Windows, macOS or Linux. On mobile, paste a link to host or join as a viewer.</p>
<div id="instructions" hidden role="status">
<strong>Install Follow Host to continue</strong>
<p>If the download didn’t start, use the button above to try again.</p>
<ol>
<li>Extract the ZIP and keep the folder on your computer.</li>
<li>Open <code>chrome://extensions</code> or <code>edge://extensions</code> in a new tab and enable <strong>Developer mode</strong>.</li>
<li>Choose <strong>Load unpacked</strong> and select the folder containing <code>manifest.json</code>.</li>
<li>Reopen Watch together from your call in this browser and select <strong>Follow Host · Open YouTube</strong>.</li>
</ol>
<p>Keep the watch page open. Videos in the linked YouTube tab share automatically, including autoplay. Use a separate tab for private browsing.</p>
</div></section>
<button hidden id="stop">Stop sharing this tab</button>
<div hidden id="stage"><div id="player"></div></div>
<p id="notice" role="alert"></p>
<button hidden id="resume">Join playback</button>
<button hidden id="end">End for everyone</button>
</main>
<script>
const $ = selector => document.querySelector(selector);
const promptDownload = $('#confirmDownload');
$('#hostTab').onclick = () => promptDownload.showModal();
$('#cancel').onclick = () => promptDownload.close();
$('#download').onclick = () => {
  promptDownload.close();
  $('#instructions').hidden = false;
  $('#hostTab').textContent = 'Download Follow Host again';
};
const ticket = location.hash.slice(1);
history.replaceState(null, '', location.pathname);
let state = {}, received, player, ready = false, online = false, blocked = false;
let browsing = false, shared = false;
function stopBrowsing() {
  if (!browsing) return;
  browsing = false;
  document.dispatchEvent(new CustomEvent('follow-stop'));
  if (shared || state.mine) control({action:'end'});
  shared = false;
  $('#stop').hidden = true;
  if (!state.video) render({});
}
document.addEventListener('follow-update', event => {
  const update = JSON.parse(event.detail);
  if (update.type === 'closed') return stopBrowsing();
  if (update.type === 'opened') {
    browsing = true;
    if (!online || (state.video && !state.mine)) return stopBrowsing();
    if (state.mine) control({action:'idle'});
    render(state, true);
    return;
  }
  if (!browsing || !online) return;
  if (update.type === 'idle' && shared) control({action:'idle'});
  if (update.type === 'playback') {
    shared = true;
    const {video, position, playing, rate} = update;
    control({action:'follow', video, position, playing, rate});
  }
});
$('#stop').onclick = stopBrowsing;
let queue = Promise.resolve();
const post = (path, body = {}, signal) => fetch('/api/watch/' + path, {
  method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ticket,...body}), signal
});
function control(body) {
  queue = queue.then(async () => {
    const response = await post('control', body, AbortSignal.timeout(6000));
    if (!response.ok) throw Error();
  }).catch(() => { $('#notice').textContent = 'Could not sync that change. Check your connection and try again.'; });
}
$('form').onsubmit = event => {
  event.preventDefault();
  const url = new URL($('input').value);
  const parts = url.pathname.split('/');
  const id = url.hostname === 'youtu.be' ? parts[1] :
    /^(www\.|m\.|music\.)?youtube\.com$/.test(url.hostname) ?
      (['live','shorts','embed'].includes(parts[1]) ? parts[2] : url.searchParams.get('v')) : '';
  if (!id || !/^[\w-]{11}$/.test(id)) {
    $('#notice').textContent = 'Paste a YouTube video or live stream link.';
    return;
  }
  control({action:'start', video:id});
};
$('#end').onclick = () => control({action:'end'});
$('#resume').onclick = () => {
  blocked = false;
  $('#resume').hidden = true;
  player.playVideo();
};
function report() {
  if (!online || !ready || !state.mine) return;
  const mode = player.getPlayerState();
  if (mode < 0 || mode === 5) return;
  const position = Math.max(0,player.getCurrentTime()), rate = player.getPlaybackRate();
  if (mode !== 1 && !state.playing && Math.abs(state.position-position) < .1 && rate === state.rate) return;
  control({action:'sync', playing:mode === 1, position, rate});
}
function follow() {
  if (!ready || state.mine || !online) return;
  const mode = player.getPlayerState();
  const target = state.position + (state.playing ? (performance.now()-received)*state.rate/1000 : 0);
  if (player.getPlaybackRate() !== state.rate) player.setPlaybackRate(state.rate);
  if (mode !== 3 && Math.abs(player.getCurrentTime()-target) > (state.playing ? 1.25 : .35)) player.seekTo(target,true);
  if (!state.playing) {
    if (mode === 1 || mode === 3) player.pauseVideo();
    $('#resume').hidden = true;
    blocked = false;
  } else if (mode !== 1 && mode !== 3 && !blocked) player.playVideo();
}
function mount() {
  if (browsing || !state.video || player || !window.YT?.Player) return;
  player = new YT.Player('player', {
    videoId:state.video, playerVars:{playsinline:1,origin:location.origin},
    events:{
      onReady:() => { ready = true; follow(); },
      onStateChange:e => {
        if (e.data === 1) { blocked = false; $('#resume').hidden = true; }
        if (state.mine) report();
        else if (e.data === 1 && !state.playing) follow();
      },
      onPlaybackRateChange:report,
      onAutoplayBlocked:() => { blocked = true; $('#resume').hidden = false; },
      onError:() => { $('#notice').textContent = 'YouTube cannot play this video here. It may be private, restricted or unavailable for embedding.'; }
    }
  });
}
window.onYouTubeIframeAPIReady = mount;
function render(next, reset = false) {
  if (browsing && next.video && !next.mine) {
    shared = false;
    browsing = false;
    document.dispatchEvent(new CustomEvent('follow-stop'));
  }
  if (reset || next.video !== state.video || next.mine !== state.mine) {
    ready = blocked = false;
    player?.destroy();
    player = null;
    $('#stage').innerHTML = '<div id="player"></div>';
    $('#notice').textContent = '';
    $('#resume').hidden = true;
  }
  state = next;
  received = performance.now();
  $('#browse').hidden = browsing || !online || (!!state.video && !state.mine);
  if ($('#browse').hidden && promptDownload.open) promptDownload.close();
  $('#stop').hidden = !browsing;
  $('form').hidden = browsing || !!state.video || !online;
  if (browsing) {
    $('#stage').hidden = $('#end').hidden = true;
    $('#status').textContent = 'Follow Host is on. Keep this page open. Videos opened in the linked YouTube tab, including autoplay, will be shared.';
    return;
  }
  $('#stage').hidden = !state.video;
  $('#end').hidden = !state.mine;
  $('#status').textContent = !state.video ? 'Start a video or wait for someone else to host.' :
    state.mine ? 'You’re hosting. Use the YouTube controls to play, pause or seek for everyone.' :
    state.host + ' is hosting · ' + (state.playing ? 'Playing' : 'Paused');
  mount();
  follow();
}
setInterval(() => state.mine ? report() : follow(), 2000);
async function connect() {
  const controller = new AbortController();
  let timeout;
  try {
    const reset = () => {
      clearTimeout(timeout);
      timeout = setTimeout(() => controller.abort(), 25000);
    };
    reset();
    const response = await post('events', {}, controller.signal);
    if (response.status === 403) {
      render({});
      $('#status').textContent = 'Reopen Watch together from your call to join.';
      return;
    }
    if (!response.ok) throw Error();
    const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
    let buffer = '';
    while (true) {
      const {value,done} = await reader.read();
      if (done) break;
      reset();
      const messages = (buffer + value).split('\n\n');
      buffer = messages.pop();
      for (const message of messages) {
        if (!message.startsWith('data: ')) continue;
        online = true;
        render(JSON.parse(message.slice(6)));
      }
    }
  } catch {} finally { clearTimeout(timeout); controller.abort(); }
  online = false;
  if (promptDownload.open) promptDownload.close();
  stopBrowsing();
  $('#browse').hidden = true;
  if (ready) player.pauseVideo();
  $('form').hidden = $('#end').hidden = true;
  $('#status').textContent = 'Playback paused. Reconnecting…';
  setTimeout(connect, 1500);
}
connect();
</script>
<script src="https://www.youtube.com/iframe_api" onerror="document.querySelector('#notice').textContent='YouTube could not load. Reopen Watch together to retry.'"></script>
</html>`;
