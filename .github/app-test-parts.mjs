// The app test files that one part of build.yml's app-tests runs (app/native/test/core.sh 2/4), one per line:
//   node .github/app-test-parts.mjs 2/4 app
// Whole files, longest first, each to the part with the least to do so far. A new test file gets its part by itself,
// and tests/build.test.mjs checks that every file is in exactly one. Leaving the split to `flutter test --total-shards`
// would have every part load and compile every file.
import { globSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

// Seconds on GitHub's machines, from six runs in Dec 2026. Only the files that take far longer than the rest need
// a line, and only to keep the parts even.
const slow = {
  'test/com_test.dart': 58,
  'test/card_styles_test.dart': 21,
  'test/chat_composer_test.dart': 14,
  'test/settings_layout_test.dart': 11,
  'test/chat_unread_test.dart': 8,
  'test/language_test.dart': 7,
  'test/profile_card_test.dart': 7,
};
const usual = 2.6;
// The first part also has the checks that can't be split (analyze, the GIF and core comparisons, the chat's memory):
// about 55 seconds, in which two test files at a time would have run.
const firstPartOther = 110;

export function appTestParts(count, dir = 'app') {
  const parts = Array.from({ length: count }, (_, i) => ({ seconds: i === 0 && count > 1 ? firstPartOther : 0, files: [] }));
  const files = globSync('test/**/*_test.dart', { cwd: dir }).map(file => file.replaceAll('\\', '/')).sort();
  const seconds = file => slow[file] ?? usual;
  for (const file of files.sort((a, b) => seconds(b) - seconds(a))) {
    const part = parts.reduce((least, one) => one.seconds < least.seconds ? one : least);
    part.seconds += seconds(file);
    part.files.push(file);
  }
  return parts;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const [, part, count] = process.argv[2]?.match(/^([1-9]\d*)\/([1-9]\d*)$/) ?? [];
  const files = +part <= +count ? appTestParts(+count, process.argv[3]).at(part - 1).files : [];
  // Never nothing: flutter test without files would run them all.
  if (!files.length) {
    console.error(`No app tests for part "${process.argv[2] ?? ''}" (expected something like 2/4)`);
    process.exit(1);
  }
  console.log(files.join('\n'));
}
