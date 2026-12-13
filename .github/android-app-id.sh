#!/usr/bin/env bash
# The Android app's id and code package: com.destinovacall.app (the same as the iPhone app's bundle ID; the test app
# adds .test). It was com.falcum.destinova until Dec 2026. The Google Play build ("play" job in build.yml) runs this on
# an older release's app code, so the Play app always has the new id. On code that already has it, it changes nothing.
set -euo pipefail
cd "$(dirname "$0")/../app/android/app"
for lang in kotlin java; do
  from="src/main/$lang/com/falcum/destinova"
  [ -d "$from" ] || continue
  mkdir -p "src/main/$lang/com/destinovacall/app"
  mv "$from"/* "src/main/$lang/com/destinovacall/app/"
  moved=1
  rmdir "$from" && rmdir --ignore-fail-on-non-empty "src/main/$lang/com/falcum"
done
# Only old code (that still has the old package folder) is rewritten: the new code names the old id on purpose (to
# offer removing the old copy: MainActivity's oldAppId, AndroidManifest.xml's <queries>).
if [ -n "${moved:-}" ]; then
  grep -rlE 'com\.falcum\.destinova|Java_com_falcum_destinova_' build.gradle.kts src/main | while read -r f; do
    sed -i 's/com\.falcum\.destinova/com.destinovacall.app/g; s/Java_com_falcum_destinova_/Java_com_destinovacall_app_/g' "$f"
  done
fi
if grep -rqE 'applicationId = "com\.falcum|namespace = "com\.falcum|^package com\.falcum|Java_com_falcum_' build.gradle.kts src/main; then
  grep -rnE 'applicationId = "com\.falcum|namespace = "com\.falcum|^package com\.falcum|Java_com_falcum_' build.gradle.kts src/main >&2
  echo "::error::The Android app still has com.falcum.destinova as its id." >&2
  exit 1
fi
echo "Android app id: com.destinovacall.app"
