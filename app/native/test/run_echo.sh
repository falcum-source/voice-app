#!/bin/bash
set -euo pipefail
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
base=$(dirname "$0")
rustc -O --edition 2021 --test "$base/../dfn/src/screen_echo.rs" -o "$out/check_echo"
"$out/check_echo"
rustc -O --edition 2021 --cfg test --crate-type staticlib "$base/../dfn/src/screen_echo.rs" -o "$out/echo.a"
cc -O3 "$base/run_echo.c" "$out/echo.a" -lm -ldl -lpthread -o "$out/run_echo"
if [ "$#" -eq 0 ]; then
  words="Hello, can you hear me? I am watching your screen right now. Go left, there is someone behind the wall. Nice shot! Wait, do not go in there yet. Okay, now push. That was close. I think we can win this round if we stay together. Did you see that? He jumped right over you."
  ffmpeg -loglevel error -f lavfi -i "flite=text='$words':voice=slt" -ar 48000 -ac 1 -f s16le "$out/one.raw"
  cat "$out/one.raw" "$out/one.raw" "$out/one.raw" > "$out/voice.raw"
  truncate -s 3840000 "$out/voice.raw"
  set -- "$out/voice.raw"
fi
"$out/run_echo" "$@"
