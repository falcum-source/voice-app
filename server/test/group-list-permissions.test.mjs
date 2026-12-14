import { test } from 'node:test';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('room grants stay scoped to the viewer and server, badges recheck roles after the voice wait', async t => {
  const db = openDatabase(':memory:');
  const voice = liveKit({});
  let revoke = false;
  voice.occupants = async rooms => {
    if (revoke) db.prepare("DELETE FROM member_roles WHERE role_id = 'role1'").run();
    return new Map(rooms.map(room => [room, ['other']]));
  };
  const server = createApp({ db, liveKit: voice }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port + '/api/';
  const { token, user } = await (await fetch(base+'signup', {
    method:'POST', headers:{'content-type':'application/json'},
    body:JSON.stringify({username:'viewer', email:'viewer@example.com', password:'password123'}),
  })).json();
  const run = (sql,...params) => db.prepare(sql).run(...params);
  run("INSERT INTO users(id,username,email,password,created_at) VALUES('other','other','other@example.com','x',1)");
  for (let i=0; i<6; i++) {
    const id = 'g'+i, role = 'role'+i;
    run("INSERT INTO groups(id,name,owner_id,invite_code,created_at,kind) VALUES(?,'Test',?,?,1,'server')",
      id,i===0 ? user.id : 'other', 'code'+i);
    run('INSERT INTO members(group_id,user_id,joined_at) VALUES(?,?,1)',id,user.id);
    run("INSERT INTO roles(id,group_id,name,color,position,created_at,permissions) VALUES(?,?,'Role',0,1,1,?)",
      role,id,i===2 ? 'admin' : i===3 ? 'manage_channels' : '');
    if (i>=1 && i<=4) run('INSERT INTO member_roles(role_id,group_id,user_id) VALUES(?,?,?)',role,id,user.id);
    run("INSERT INTO categories(id,group_id,name,position,created_at,view_roles) VALUES(?,?,'Private',1,1,?)",
      'cat'+i,id,i===4 ? '' : role);
    for (const table of ['rooms','channels']) {
      run("INSERT INTO "+table+"(id,group_id,name,created_at,category_id,view_roles) VALUES(?,?,'Private',1,?,?)",
        table+i,id,'cat'+i,i===1 || i===4 ? role : '');
    }
    run("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES(?,?,'other','@viewer hello',1)", 'msg'+i,'channels'+i);
  }
  async function check(voiceIds, badgeIds) {
    const response = await fetch(base+'groups',{headers:{authorization:'Bearer '+token}});
    assert.equal(response.status,200);
    const {groups} = await response.json();
    assert.equal(groups.length,6);
    for(const g of groups) {
      assert.equal(g.voice ?? 0,Number(voiceIds.includes(g.id)),g.id);
      assert.equal(g.unread,badgeIds.includes(g.id),g.id);
      assert.equal(g.mentions,Number(badgeIds.includes(g.id)),g.id);
      if (!g.unread) assert.equal(g.latest,undefined);
    }
  }
  const first = ['g0','g1','g2','g3'], remaining = ['g0','g2','g3'];
  async function checkInbox(expected) {
    const response = await fetch(base+'me/mentions',{headers:{authorization:'Bearer '+token}});
    assert.equal(response.status,200);
    const {messages} = await response.json();
    assert.deepEqual(messages.map(m => m.groupId).sort(),expected);
    assert.ok(messages.every(m => m.channelName === 'Private' && m.reason === 'mention'));
  }
  await check(first,first);
  await checkInbox(first);
  revoke = true;
  await check(first,remaining);
  await checkInbox(remaining);
  await check(remaining,remaining);
  // An audit channel is visible to a moderator only if the category allows it.
  run("UPDATE channels SET kind='audit' WHERE group_id='g4'");
  run("UPDATE roles SET permissions='kick' WHERE id='role4'");
  run("UPDATE channels SET view_roles='' WHERE group_id='g4'");
  await checkInbox(remaining);
  run("UPDATE categories SET view_roles=NULL WHERE id='cat4'");
  await checkInbox([...remaining,'g4']);
  run("UPDATE roles SET permissions='' WHERE id='role4'");
  await checkInbox(remaining);
});
