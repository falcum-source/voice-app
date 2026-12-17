import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';

test('watch party requires voice presence, syncs late arrivals and protects host controls', async t => {
  const people = [];
  const app = createApp({ db:openDatabase(':memory:'), mail:{ready:false,trustTestOwners:true},
    liveKit:{ ready:true, participants:async () => people, occupants:async names => new Map(names.map(n => [n,people])) } });
  const server = app.listen(0);
  t.after(() => { server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  const page = await (await fetch(base + '/watch')).text();
  assert.match(page, /href="\/watch\/Follow-Host.zip" download/);
  const download = await fetch(base + '/watch/Follow-Host.zip');
  assert.equal(download.status,200);
  assert.match(download.headers.get('content-disposition'), /attachment; filename="Follow-Host.zip"/);
  assert.equal(download.headers.get('content-type'),'application/zip');
  const zip = Buffer.from(await download.arrayBuffer());
  assert.equal(zip.readUInt32LE(),0x04034b50);
  for (const name of ['manifest.json','bridge.js','source.js','worker.js','README.md']) assert.ok(zip.includes(name));
  const post = (path, body, token) => fetch(base + '/api/' + path, {
    method:'POST', headers:{'content-type':'application/json', authorization:'Bearer ' + token}, body:JSON.stringify(body),
  });
  const signup = name => post('signup', { username:name, email:name+'@example.com', password:'password123' }).then(r => r.json());
  const a = await signup('watchalice'), b = await signup('watchbob');
  const {group} = await (await post('groups', {name:'Movie night'}, a.token)).json();
  await post('groups/join', {code:group.inviteCode}, b.token);
  const path = 'rooms/' + group.rooms[0].id + '/watch';
  assert.equal((await post(path, {}, a.token)).status,403);
  people.push(a.user.id,b.user.id);
  async function join(user) {
    const {ticket} = await (await post(path, {}, user.token)).json();
    const reader = (await post('watch/events', {ticket})).body.getReader();
    return {
      read:async () => JSON.parse(new TextDecoder().decode((await reader.read()).value).slice(6)),
      control:async body => (await post('watch/control', {ticket,...body})).status,
    };
  }
  const host = await join(a);
  assert.deepEqual(await host.read(),{});
  assert.equal(await host.control({action:'start', video:'invalid'}),400);
  assert.equal(await host.control({action:'start', video:'abcdefghijk'}),200);
  assert.equal((await host.read()).mine,true);
  const update = {action:'sync',playing:true,position:42,rate:1};
  assert.equal(await host.control(update),200);
  const guest = await join(b);
  const state = await guest.read();
  assert.equal(state.mine,false);
  assert.ok(state.position >= 42);
  assert.equal(await guest.control(update),403);
  assert.equal(await guest.control({action:'end'}),403);
  assert.equal(await host.control({...update,playing:false,position:75}),200);
  const paused = await guest.read();
  assert.equal(paused.position,75);
  assert.equal(paused.playing,false);
  const next = {...update,action:'follow',video:'12345678901'};
  assert.equal(await guest.control(next),403);
  assert.equal(await host.control({...next,video:'bad'}),400);
  assert.equal(await host.control(next),200);
  const switched = await guest.read();
  assert.equal(switched.video,next.video);
  assert.equal(switched.playing,true);
  assert.equal(await guest.control({action:'idle'}),403);
  assert.equal(await host.control({action:'idle'}),200);
  assert.equal((await guest.read()).playing,false);
  assert.equal(await host.control({action:'end'}),200);
  assert.deepEqual(await guest.read(),{});
  assert.equal(await guest.control(next),200);
  assert.equal((await guest.read()).mine,true);
});

test('viewer player follows host time, corrects drift and pauses locally', async () => {
  const { runInNewContext } = await import('node:vm');
  const { watchPage } = await import('../watch-page.mjs');
  const script = watchPage.split('<script>')[1].split('</script>')[0];
  let mode = 5, time = 0, now = 0, events;
  const player = {
    getPlayerState:() => mode, getCurrentTime:() => time, getPlaybackRate:() => 1,
    seekTo:value => { time = value; }, playVideo:() => { mode = 1; }, pauseVideo:() => { mode = 2; },
  };
  const page = {
    document:{addEventListener() {},querySelector:() => ({})}, location:{hash:'#ticket'}, history:{replaceState() {}},
    performance:{now:() => now}, setInterval() {}, window:{},
    YT:{ Player:function (_, options) { events = options.events; return player; } },
  };
  page.window.YT = page.YT;
  runInNewContext(script.replace('connect();', ''), page);
  runInNewContext('online = true', page);
  const state = {video:'abcdefghijk', playing:true, position:60, rate:1, mine:false};
  page.render(state);
  now = 2000;
  events.onReady();
  assert.equal(time,62);
  assert.equal(mode,1);
  time = 125;
  page.follow();
  assert.equal(time,62);
  page.render({...state,playing:false,position:72});
  assert.equal(mode,2);
  assert.equal(time,72);
});
