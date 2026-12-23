// Run from the repository root. CI passes the pre-push or PR base.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const dir = root + 'app/lib/l10n/';
const locales = ['de', 'en', 'es', 'fr', 'it', 'nl', 'pt', 'tr'];
const catalog = locale => JSON.parse(readFileSync(dir + 'app_' + locale + '.arb', 'utf8'));
const keys = messages => Object.keys(messages).filter(key => !key.startsWith('@')).sort();
const placeholders = text => [...new Set([...text.matchAll(/\{(\w+)\s*[,}]/g)].map(m => m[1]))].sort();

// gen-l10n substitutes the template's English text when a locale omits a key.
// Only explicitly deferred messages can use this fallback on TEST.
function checkMessages(english, messages, locale, release) {
  assert.equal(messages['@@locale'], locale);
  for (const key of keys(english)) {
    const label = locale + '.' + key;
    if (!release && !Object.hasOwn(messages, key) && english['@' + key]?.['x-pendingTranslation'] === true) continue;
    assert.ok(typeof messages[key] === 'string' && messages[key].trim(), label + ' is missing or empty');
    assert.deepEqual(placeholders(messages[key]), placeholders(english[key]), label);
  }
  for (const key of keys(messages)) assert.ok(Object.hasOwn(english, key), locale + '.' + key + ' has no English source');
}

test('only marked, missing messages may fall back to English on TEST', () => {
  const en = { title: 'Play', invite: 'Invite {name}', '@invite': { 'x-pendingTranslation': true } };
  const fr = { '@@locale': 'fr', title: 'Jouer' };
  checkMessages(en, fr, 'fr', false);
  assert.throws(() => checkMessages(en, fr, 'fr', true), /fr.invite/);
  assert.throws(() => checkMessages(en, { '@@locale': 'fr' }, 'fr', false), /fr.title/);
  assert.throws(() => checkMessages(en, { ...fr, invite: '' }, 'fr', false), /fr.invite/);
  assert.throws(() => checkMessages(en, { ...fr, invite: 'Inviter {who}' }, 'fr', false), /fr.invite/);
  assert.throws(() => checkMessages(en, { ...fr, extra: 'Autre' }, 'fr', false), /fr.extra/);
  checkMessages(en, { ...fr, invite: 'Inviter {name}' }, 'fr', true);
});

test('catalogs cover non-deferred messages and preserve all placeholders', () => {
  const english = catalog('en');
  assert.deepEqual(readdirSync(dir).filter(f => f.endsWith('.arb')).sort(), locales.map(l => 'app_' + l + '.arb'));
  for (const locale of locales) {
    checkMessages(english, catalog(locale), locale, process.env.RELEASE === 'true');
  }
});

// Check common visible literal positions, including multiline widgets. Compare
// occurrences, not line numbers, so reformatting older screens doesn't fail CI.
// Indirect strings and platform-specific UI still need review (AGENTS.md).
function visibleLiterals(source) {
  const found = [];
  source = source.replace(/^\s*\/\/.*$/gm, match => match.replace(/[^\n]/g, ' '));
  const literal = /\b(?:(?:Text|SelectableText|SettingsSection)\s*\(|(?:title|subtitle|tooltip|label|labelText|hintText|helperText|errorText|semanticLabel|semanticsLabel|message|action|text)\s*:|(?:showMessage|showError)\s*\(\s*context\s*,)\s*(?:[\w.]+\s*\?\s*)?(['"])((?:\$\{[^}\n]*\}|\\.|(?!\1)[^\n\\])+)\1/g;
  for (const match of source.matchAll(literal)) {
    const value = match[2];
    if (!/\p{L}/u.test(value.replace(/\$\{[^}]*\}|\$\w+|\\[nrt]/g, '')) || /^https?:/.test(value)) continue;
    const line = source.slice(0, match.index).split('\n').length;
    found.push({ line, value });
  }
  return found;
}

test('detect hard-coded labels and ignore data-only interpolation', () => {
  assert.deepEqual(visibleLiterals("Text(\n 'Hello $name'), tooltip: 'Open', Text('$user'), Text(context.l10n.name)")
    .map(x => x.value), ['Hello $name', 'Open']);
  assert.deepEqual(visibleLiterals("Icon(Icons.add, semanticLabel: 'Invite'), showError(context, 'Try again')")
    .map(x => x.value), ['Invite', 'Try again']);
});

const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 8 * 1024 * 1024 });
test('new Flutter labels use the translation catalogs', () => {
  // Without a base: everything since main, also what's committed already (as the build checks it).
  const sinceMain = () => { try { return git('merge-base', 'HEAD', 'origin/main').trim(); } catch { return 'HEAD'; } };
  const base = process.env.TRANSLATION_BASE || sinceMain();
  assert.match(base, /^(HEAD|[0-9a-f]{40})$/);
  const scope = ['--', 'app/lib'];
  const paths = [
    ...git('diff', '--name-only', '--no-renames', '-z', base, ...scope).split('\0'),
    ...git('ls-files', '--others', '--exclude-standard', '-z', ...scope).split('\0'),
  ];
  const existing = new Set(git('ls-tree', '-r', '--name-only', '-z', base, ...scope).split('\0'));
  const missed = [];
  for (const path of paths) {
    if (!path.endsWith('.dart') || !existsSync(root + path)) continue;
    const before = existing.has(path) ? git('show', base + ':' + path) : '';
    const counts = new Map();
    for (const { value } of visibleLiterals(before)) counts.set(value, (counts.get(value) ?? 0) + 1);
    const source = readFileSync(root + path, 'utf8');
    for (const { line, value } of visibleLiterals(source)) {
      if (counts.get(value)) counts.set(value, counts.get(value) - 1);
      else missed.push(path + ':' + line + ' ' + value);
    }
  }
  assert.deepEqual(missed, [], 'Use context.l10n and mark new app_en.arb messages with x-pendingTranslation on TEST');
});
