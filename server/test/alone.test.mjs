// Someone alone in a server's voice room past the limit is taken out by the server (for apps that don't leave by
// themselves); "Stay" starts their time again; calls and rooms with others are left alone.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aloneWatch } from '../alone.mjs';

function setup(ownsRoom) {
  let t = 0;
  const inRoom = new Map([['room_a', ['u1']], ['room_b', ['u2', 'u3']], ['call_c', ['u4']]]);
  const removed = [];
  const liveKit = {
    ready: true,
    rooms: async () => [...inRoom.keys()],
    participants: async room => inRoom.get(room) ?? [],
    removeParticipant: async (room, id) => { removed.push([room, id]); inRoom.set(room, inRoom.get(room).filter(x => x !== id)); },
  };
  const told = [];
  const watch = aloneWatch({ liveKit, ownsRoom, limitMs: 1000, now: () => t, onRemoved: (room, id) => told.push([room, id]) });
  return { liveKit, watch, inRoom, removed, told, at: ms => { t = ms; } };
}

test('alone past the limit: taken out; rooms with others and calls stay', async () => {
  const { watch, removed, told, at } = setup();
  await watch.check();
  at(999); await watch.check();
  assert.deepEqual(removed, []);
  at(1000); await watch.check();
  assert.deepEqual(removed, [['room_a', 'u1']]);
  assert.deepEqual(told, [['room_a', 'u1']]);
  at(5000); await watch.check();
  assert.equal(removed.length, 1);
});

test('Stay starts the time again', async () => {
  const { watch, removed, at } = setup();
  await watch.check();
  at(800); watch.stay('room_a', 'u1'); watch.stay('room_a', 'someone else');
  at(1500); await watch.check();
  assert.deepEqual(removed, []);
  at(1800); await watch.check();
  assert.deepEqual(removed, [['room_a', 'u1']]);
});

test('someone joining, or a different person alone, starts the time again', async () => {
  const { watch, inRoom, removed, at } = setup();
  await watch.check();
  at(500); inRoom.set('room_a', ['u1', 'u5']); await watch.check();
  at(600); inRoom.set('room_a', ['u5']); await watch.check();
  at(1500); await watch.check();
  assert.deepEqual(removed, []);
  at(1600); await watch.check();
  assert.deepEqual(removed, [['room_a', 'u5']]);
});

test('the other site cannot disconnect someone who chose Stay on their own site', async () => {
  const { watch, inRoom, removed, at } = setup(name => name === 'room_a');
  inRoom.set('room_foreign', ['u5']);
  await watch.check();
  at(1000); await watch.check();
  assert.deepEqual(removed, [['room_a', 'u1']]);
});

test('a brief visit between checks resets the idle timer', async () => {
  const { watch, removed, at } = setup();
  await watch.check();
  at(900); watch.reset('room_a');
  at(1000); await watch.check();
  assert.deepEqual(removed, []);
  at(2000); await watch.check();
  assert.deepEqual(removed, [['room_a', 'u1']]);
});

test('failed removal retries next check without announcing a departure', async () => {
  const { liveKit, watch, told, at } = setup();
  const remove = liveKit.removeParticipant;
  await watch.check();
  at(1000);
  liveKit.removeParticipant = async () => false;
  await watch.check();
  assert.deepEqual(told, []);
  liveKit.removeParticipant = remove;
  at(1100);
  await watch.check();
  assert.deepEqual(told, [['room_a', 'u1']]);
});
