# 11. Local search and attachment processing

## Local message search

When the search panel requests results for a DM or group chat with at least 256 loaded messages, it prepares filters in small batches while the server works. Rust records hashed UTF-16 pairs in 32 bytes per indexed row. Dart still lowercases the text and checks exact substring matches, so collisions can only incur extra comparisons. Short rows, edits, older native libraries, missing WebAssembly and unfinished batches all work with the same exact check. The index is optional, capped at 8,192 rows and never written to disk or sent to the server. Weak keys allow replaced messages to be collected.

The reproducible benchmark in [search_bench.dart](../app/native/test/search_bench.dart) measured 15 queries over 4,096 synthetic multilingual messages. In two runs of the Linux Dart VM during concurrent builds, the median search batches dropped from 231 to 81 ms and from 163 to 74 ms. Preparing the cache and filters took 180 and 351 ms elapsed, including time yielded between batches. These are warm repeated-query improvements. A one-off query can cost more overall. The UI never waits for indexing to finish.

## Pictures and video

Native clipboard image preparation reads dimensions from the image descriptor before resizing. This skips a full-size decode just to measure a screenshot. Codecs and images are released even if PNG conversion throws. The web path keeps its existing size lookup.

Encrypted video uploads can reuse the scaled JPEG returned by Android and iOS, avoiding a full Dart decode and second lossy encode. Posters outside the 640-pixel size bound or encrypted 1 MiB cap take the old path. The browser uses asynchronous JPEG Blob encoding instead of creating and decoding a base64 string. These changes do not change the encrypted upload format. Original platform JPEGs may differ in size from re-encoded ones.

## Verification

Native, JavaScript and WebAssembly core tests passed, including UTF-16, malformed lengths, null characters, surrogate units and edits. The updated browser poster code compiled for WebAssembly. Poster boundary checks are in [video_cache_test.dart](../app/test/video_cache_test.dart). Live device thumbnail extraction, clipboard handling and browser playback still need hardware checks.
