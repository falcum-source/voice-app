import { test } from 'node:test';
import assert from 'node:assert/strict';
import { openDatabase } from '../db.mjs';
import { createChat } from '../chat.mjs';

test('server dots share permission checks only within a listing and preserve channel counts', t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  db.exec(`
    INSERT INTO users(id,username,email,password,created_at) VALUES ('u','reader','u','',0),('a','sender','a','',0);
    INSERT INTO groups(id,name,owner_id,invite_code,created_at) VALUES ('g','test','a','code',0);
    INSERT INTO channels(id,group_id,name,created_at,view_roles) VALUES
      ('private','g','private',0,'role'), ('open','g','open',1,NULL), ('other','g','other',2,NULL);
    INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES ('secret','private','a','@reader',1);
  `);
  let manager = false;
  let checks = 0;
  const chat = createChat({ db, now: Date.now, can: () => { checks++; return manager; } });
  assert.equal(chat.unreadOf('g', 'u').unread, false);
  assert.equal(checks, 1);
  manager = true;
  assert.equal(chat.unreadOf('g', 'u').mentions, 1);
  manager = false;
  const add = db.prepare("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES (?,'open','a',?,1)");
  for (let i = 0; i < 110; i++) add.run('m' + i, i === 109 ? '@reader' : 'hello');
  assert.equal(chat.unreadOf('g', 'u').mentions, 1);
  assert.equal(chat.channelsFor('g', 'u').find(c => c.id === 'open').unread, 100);
  db.exec("INSERT INTO channel_reads(channel_id,user_id,seq,at) SELECT 'open','u',max(seq),0 FROM messages");
  assert.equal(chat.unreadOf('g', 'u').unread, false);
});

test('mention index keeps edited role pings, deduplicates tags and respects muted replies', t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  db.exec(`
    INSERT INTO users(id,username,email,password,created_at) VALUES ('u','reader','u','',0),('a','sender','a','',0);
    INSERT INTO groups(id,name,owner_id,invite_code,created_at) VALUES ('g','test','a','code',0);
    INSERT INTO channels(id,group_id,name,created_at) VALUES ('c','g','test',0);
    INSERT INTO messages(id,channel_id,user_id,text,created_at,reply_to,no_reply_ping) VALUES
      ('mine','c','u','first',1,NULL,0),
      ('reply','c','a','answer',2,'mine',0),
      ('quiet','c','a','quiet',3,'mine',1),
      ('role','c','a','@everyone @reader',4,NULL,0),
      ('plain','c','a','hello',5,NULL,0);
    INSERT INTO message_pings(message_id,user_id) VALUES ('role','u');
  `);
  const chat = createChat({ db, now: Date.now, can: () => false });
  const counts = () => {
    const { mentions, tags } = chat.unreadOf('g', 'u');
    return [mentions, tags];
  };
  assert.deepEqual(counts(), [2, 1]);
  db.exec("UPDATE messages SET text='changed', edited_at=6 WHERE id='role'");
  assert.deepEqual(counts(), [2, 1]);
  db.exec("UPDATE messages SET text='@reader', edited_at=7 WHERE id='plain'");
  assert.deepEqual(counts(), [3, 2]);
  db.exec("UPDATE messages SET deleted=1 WHERE id='role'");
  assert.deepEqual(counts(), [2, 1]);
});

test('room permissions reuse a snapshot only until the next listing', t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  db.exec(`
    INSERT INTO users(id,username,email,password,created_at) VALUES ('u','reader','u','',0);
    INSERT INTO groups(id,name,owner_id,invite_code,created_at) VALUES ('g','test','u','code',0);
    INSERT INTO roles(id,group_id,name,color,position,created_at) VALUES ('r','g','Crew',1,1,0);
    INSERT INTO member_roles(role_id,group_id,user_id) VALUES ('r','g','u');
  `);
  const group = { kind: 'server', id: 'g' };
  const room = { view_roles: 'r', join_roles: 'r' };
  let checks = 0;
  const chat = createChat({ db, now: Date.now, can: () => { checks++; return false; } });
  const snapshot = {};
  assert.equal(chat.seesPlace(room, group, 'u', snapshot), true);
  assert.equal(chat.joinsRoom(room, group, 'u', snapshot), true);
  assert.equal(chat.joinsRoom({ ...room, join_roles: '' }, group, 'u', snapshot), false);
  assert.equal(checks, 1);
  db.exec("DELETE FROM member_roles WHERE user_id = 'u'");
  assert.equal(chat.joinsRoom(room, group, 'u'), false);
  assert.equal(checks, 2);
});

test('of COM\'s chats only the party\'s lights the server up, while mentions count in all of them', t => {
  const db = openDatabase(':memory:');
  t.after(() => db.close());
  db.exec(`
    INSERT INTO users(id,username,email,password,created_at) VALUES ('u','reader','u','',0),('a','sender','a','',0);
    INSERT INTO groups(id,name,owner_id,invite_code,created_at) VALUES ('g','test','a','code',0);
    INSERT INTO channels(id,group_id,name,created_at,kind) VALUES
      ('eu','g','eu',0,'com-chat-eu'), ('match','g','match',1,'com-chat-match'), ('party','g','party',2,'com-chat-party');
  `);
  const chat = createChat({ db, now: Date.now, can: () => false, canJoinTeam: () => true });
  const write = (id, channel, text) =>
    db.prepare("INSERT INTO messages(id,channel_id,user_id,text,created_at) VALUES (?,?,'a',?,1)").run(id, channel, text);
  const dot = () => {
    const { unread, mentions } = chat.serverBadges(['g'], 'u').get('g');
    return [unread, mentions];
  };
  write('1', 'eu', 'hello');
  write('2', 'match', 'hello');
  assert.deepEqual(dot(), [false, 0]);
  write('3', 'eu', '@reader');
  assert.deepEqual(dot(), [false, 1]);
  write('4', 'party', 'hello');
  assert.deepEqual(dot(), [true, 1]);
  assert.equal(chat.unreadIn('party', 'u'), 1);
});
