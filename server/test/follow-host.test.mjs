import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const load = (name, context) => runInNewContext(readFileSync(new URL('../../follow-host/' + name + '.js', import.meta.url), 'utf8'), context);

test('only the linked YouTube document can publish, until the host stops', async () => {
  let receive, committed, pair;
  const messages = [], injections = [];
  const chrome = {
    runtime:{onMessage:{addListener(fn) { receive = fn; }}},
    storage:{session:{get:() => ({pair}), set:data => { pair = data.pair; }, remove:() => { pair = null; }}},
    tabs:{create:() => ({id:2}), update() {}, onRemoved:{addListener() {}},
      sendMessage:(id, message) => { messages.push([id,message.type]); }},
    scripting:{executeScript:opts => injections.push(opts.target.tabId)},
    webNavigation:{onCommitted:{addListener(fn) { committed = fn; }}},
  };
  load('worker',{chrome,URL});
  const send = (type,id,documentId) => new Promise(resolve => receive({type},
    {frameId:0,tab:{id},documentId,url:'https://destinovacall.com/watch'},resolve));
  assert.equal(await send('open',1,'watch'),true);
  const visit = (tabId,documentId) => committed({frameId:0,tabId,documentId,url:'https://www.youtube.com/'});
  visit(3,'private');
  visit(2,'first');
  await send('playback',3,'private');
  visit(2,'second');
  await send('playback',2,'first');
  await send('playback',2,'second');
  await send('stop',1,'watch');
  await send('playback',2,'second');
  assert.deepEqual(injections,[2,2]);
  assert.deepEqual(messages,[[1,'opened'],[1,'idle'],[1,'idle'],[1,'playback'],[1,'closed'],[2,'detach']]);
});

test('YouTube navigation shares only playback and pauses on ads or search', () => {
  const messages = [], badge = {style:{},remove() {}};
  let sample, ad = false;
  const video = {currentTime:12,playbackRate:1,readyState:4,paused:false,closest:() => ad};
  const location = {href:'https://www.youtube.com/watch?v=abcdefghijk&list=private'};
  load('source',{URL,AbortController,location,performance,
    setInterval(fn) { sample = fn; },clearInterval() {},
    document:{createElement:() => badge,documentElement:{append() {}},addEventListener() {},
      querySelector:selector => selector.includes('video') ? video : null},
    chrome:{runtime:{onMessage:{addListener() {},removeListener() {}},sendMessage:async m => messages.push(JSON.parse(JSON.stringify(m)))}},
  });
  assert.deepEqual(messages[0],{type:'playback',video:'abcdefghijk',position:12,rate:1,playing:true});
  video.paused = true;
  sample();
  assert.equal(messages.at(-1).playing,false);
  video.currentTime = 87;
  sample();
  assert.equal(messages.at(-1).position,87);
  ad = true;
  sample();
  assert.deepEqual(messages.at(-1),{type:'idle'});
  ad = false;
  location.href = 'https://www.youtube.com/watch?v=12345678901';
  sample();
  assert.equal(messages.at(-1).video,'12345678901');
  location.href = 'https://www.youtube.com/results?search_query=private';
  sample();
  assert.deepEqual(messages.at(-1),{type:'idle'});
  assert.ok(!JSON.stringify(messages).includes('private'));
});
