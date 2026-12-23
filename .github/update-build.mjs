// Records that a platform's build has gone out, for its update post (see server/server.mjs and chat.mjs shareUpdate).
// Run by the deploy jobs once that platform's build is published:
//   node update-build.mjs <update-builds.json> <web|windows|android|ios> <version> <update-notes.md> [<from.json>]
// Sets that platform's entry ({ id, version, text, build } from the notes that build was made with) in update-builds.json,
// keeping the other platforms' (taken from <from.json> when given, e.g. the deploy branch's copy before it's replaced).
// Without notes (no file, or no <!-- id: ... --> line) the platform's entry is left as it was.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';

const [out, platform, version, notesFile, from = out] = process.argv.slice(2);
if (!out || !['web', 'windows', 'android', 'ios'].includes(platform) || !version || !notesFile) {
  console.error('Usage: node update-build.mjs <update-builds.json> <web|windows|android|ios> <version> <update-notes.md> [<from.json>]');
  process.exit(1);
}
let builds = {};
try { if (existsSync(from)) builds = JSON.parse(readFileSync(from, 'utf8')) ?? {}; } catch (error) { console.log(`${from} unreadable (${error.message}), starting afresh.`); }
const file = existsSync(notesFile) ? readFileSync(notesFile, 'utf8') : '';
const id = /^\s*<!--\s*id:\s*(.+?)\s*-->/.exec(file)?.[1];
const text = file.replace(/^\s*<!--[\s\S]*?-->/, '').trim();
// The build number (the run number the apps are built with): an app's post only reaches apps with that build or a
// newer one (see server/chat.mjs viewerHasBuild). The website's has none.
const build = Number.parseInt(process.env.UPDATE_BUILD || process.env.GITHUB_RUN_NUMBER || '', 10);
// HOLD_UPDATE=1 (a live release): the post is held, only shown to the owners, admins and chosen people until an owner
// greenlights the platform (see server/releases.mjs).
const held = process.env.HOLD_UPDATE === '1';
// An older build that comes out after a newer one (a release's iPhone app can still be looking for a Mac when the next
// release's is out, see ios-own-run in build.yml) says nothing: people would hear of the old version last, and at once
// where the newer one is greenlit already.
const newer = builds[platform]?.build > build && builds[platform].build;
if (newer) console.log(`Build ${newer} for ${platform} is out already, so build ${build} changes nothing.`);
else if (id && text) builds[platform] = { id, version, text, ...(platform !== 'web' && Number.isSafeInteger(build) && { build }), ...(held && { held }) };
else console.log(`No update notes in ${notesFile}: ${platform}'s entry stays as it was.`);
writeFileSync(out, JSON.stringify(builds, null, 2) + '\n');
console.log(`${platform}: ${builds[platform] ? `${builds[platform].id} (${builds[platform].version})${builds[platform].held ? ', held' : ''}` : 'none'}`);
