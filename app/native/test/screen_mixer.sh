#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
src=android/app/src/main
jdk=${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}
java -m jdk.compiler/com.sun.tools.javac.Main -d "$out" "$src/java/com/destinovacall/app/ScreenMixer.java" native/test/ScreenMixerTest.java
rustc --edition 2021 --test native/dfn/src/stereo.rs -o "$out/stereo"
"$out/stereo"
printf '#[path="%s/native/dfn/src/screen_sound.rs"] mod screen_sound;
#[path="%s/native/dfn/src/stereo.rs"] mod stereo;
' "$PWD" "$PWD" > "$out/sound.rs"
rustc --edition 2021 --crate-type staticlib -O "$out/sound.rs" -o "$out/sound.a"
for rust in false true; do
  flags=()
  if [[ $rust == true ]]; then flags=(-DDESTINOVA_DFN "$out/sound.a"); fi
  c++ -std=c++17 -O2 -shared -fPIC -I"$jdk/include" -I"$jdk/include/linux" "$src/cpp/screen_sound_jni.cpp" "${flags[@]}" -ldl -lpthread -o "$out/libdestinova_mic.so"
  java -Xcheck:jni -Djava.library.path="$out" -cp "$out" com.destinovacall.app.ScreenMixerTest "$rust"
done
