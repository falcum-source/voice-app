// Bind the pair to document IDs so a new page in either tab cannot inherit control.
const current = async () => (await chrome.storage.session.get('pair')).pair;
const tell = (pair, message) => chrome.tabs.sendMessage(pair.watch, message, {documentId:pair.owner});
async function closePair(pair) {
  await chrome.storage.session.remove('pair');
  await Promise.allSettled([
    tell(pair, {type:'closed'}),
    chrome.tabs.sendMessage(pair.source, {type:'detach'}),
  ]);
}
async function handle(message, sender) {
  const pair = await current();
  if (message.type === 'open') {
    const url = new URL(sender.url);
    if (pair || sender.frameId !== 0 || url.pathname !== '/watch' ||
        !['https://destinovacall.com','https://test.destinovacall.com'].includes(url.origin)) return false;
    const tab = await chrome.tabs.create({url:'https://www.youtube.com/'});
    const next = {watch:sender.tab.id, owner:sender.documentId, source:tab.id};
    await chrome.storage.session.set({pair:next});
    try {
      await tell(next, {type:'opened'});
      return true;
    } catch { await closePair(next); return false; }
  }
  if (!pair) return;
  if (message.type === 'stop' && sender.documentId === pair.owner) return closePair(pair);
  if (sender.tab.id !== pair.source || sender.documentId !== pair.document) return;
  if (message.type === 'stop') return closePair(pair);
  if (['playback','idle'].includes(message.type)) {
    try { await tell(pair, message); } catch { await closePair(pair); }
  }
}
// Serialize navigation and playback across service worker wakeups.
let pending = Promise.resolve();
function enqueue(fn) {
  pending = pending.then(fn).catch(() => false);
  return pending;
}
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  enqueue(() => handle(message, sender)).then(respond);
  return true;
});
chrome.tabs.onRemoved.addListener(id => enqueue(async () => {
  const pair = await current();
  if (pair && [pair.watch,pair.source].includes(id)) await closePair(pair);
}));
chrome.webNavigation.onCommitted.addListener(event => {
  if (event.frameId !== 0) return;
  enqueue(async () => {
    const pair = await current();
    if (!pair) return;
    if (event.tabId === pair.watch && event.documentId !== pair.owner) return closePair(pair);
    if (event.tabId !== pair.source || event.url === 'about:blank') return;
    if (!event.url.startsWith('https://www.youtube.com/')) return closePair(pair);
    pair.document = event.documentId;
    await chrome.storage.session.set({pair});
    try {
      await tell(pair, {type:'idle'});
      await chrome.scripting.executeScript({target:{tabId:pair.source,documentIds:[pair.document]},files:['source.js']});
    } catch { await closePair(pair); }
  });
});
