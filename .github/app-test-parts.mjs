// The app test files that one part of build.yml's app-tests runs (app/native/test/core.sh 2/5), one per line:
//   node .github/app-test-parts.mjs 2/5 app
// Whole files, longest first, each to the part with the least to do so far. A new test file gets its part by itself,
// and tests/build.test.mjs checks that every file is in exactly one. Leaving the split to `flutter test --total-shards`
// would have every part load and compile every file.
import { globSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

// Seconds on GitHub's machines, from four runs on Dec 23, 2026. Only the files that take far longer than the rest
// need a line, and only to keep the parts even. When one part of a run ends a minute after the others, a file is
// missing here: the site waits for the last part.
const slow = {
  'test/chat_motion_test.dart': 76,
  'test/link_room_test.dart': 68,
  'test/com_test.dart': 62,
  'test/com_banner_test.dart': 39,
  'test/gif_memory_test.dart': 35,
  'test/card_styles_test.dart': 33,
  'test/home_rebuild_test.dart': 28,
  'test/card_picker_rows_test.dart': 27,
  'test/story_file_test.dart': 25,
  'test/voice_people_test.dart': 25,
  'test/share_previews_test.dart': 20,
};
const usual = 3.9;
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
    console.error(`No app tests for part "${process.argv[2] ?? ''}" (expected something like 2/5)`);
    process.exit(1);
  }
  console.log(files.join('\n'));
}
