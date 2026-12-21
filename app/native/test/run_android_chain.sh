#!/bin/bash
# Linux, JDK with JAVA_HOME set. No phone, Android SDK or DeepFilterNet models required.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
src=../android/app/src/main
java_src=$src/java/com/destinovacall/app
mkdir -p "$out"/{missing,fallback,rust}
echo 'package android.util; public class Log { public static int w(String tag, String msg) { return 0; } }' > "$out/Log.java"
javac -d "$out" "$out/Log.java" "$java_src/MicChain.java" "$java_src/MicCleanupNative.java" "$java_src/ScreenAudioRing.java" test/RunAndroidChain.java test/RunScreenAudio.java
rustc -O --edition 2021 --crate-type staticlib dfn/src/mic_chain.rs -o "$out/chain.a"
cc -O2 -fPIC -DDISABLE_DEBUG_FLOAT -c rnnoise2_all.c -o "$out/noise.o"
# The full Rust cleanup build excludes the C fallback headers. Compile it
# independently so missing declarations also fail on a host without models.
c++ -std=c++17 -fsyntax-only -DDESTINOVA_DFN -DDESTINOVA_RUST_CHAIN \
  -I. -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux" "$src/cpp/mic_cleanup_jni.cpp"
for mode in missing fallback rust; do
  if [[ $mode != missing ]]; then
    extra=()
    if [[ $mode == rust ]]; then extra=(-DDESTINOVA_RUST_CHAIN "$out/chain.a"); fi
    c++ -std=c++17 -O2 -fPIC -shared -I. -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux" \
      "$src/cpp/mic_cleanup_jni.cpp" "$out/noise.o" "${extra[@]}" -lpthread -ldl -lm -o "$out/$mode/libdestinova_mic.so"
  fi
  java -Xcheck:jni -Djava.library.path="$out/$mode" -cp "$out" com.destinovacall.app.RunAndroidChain "$mode"
  java -Xcheck:jni -Djava.library.path="$out/$mode" -cp "$out" com.destinovacall.app.RunScreenAudio "$mode"
  if [[ ${BENCH_SCREEN:-0} == 1 ]]; then
    java -Djava.library.path="$out/$mode" -cp "$out" com.destinovacall.app.RunScreenAudio "$mode" bench
  fi
done
c++ -O2 -std=c++17 test/run_model_lifetime.cpp "$out/noise.o" -lpthread -lm -o "$out/check_lifetime"
"$out/check_lifetime"
