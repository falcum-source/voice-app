#!/usr/bin/env bash
# Fixes a crash in flutter_webrtc 1.7.0 on the iPhone/iPad when the app's screen is closed (swiped away, or iOS
# discards it) after a call: -detachFromEngineForRegistrar: walks each call's data channels with
# `for (RTCDataChannel* dataChannel in peerConnection.dataChannels)`, but that's a dictionary, so it gets the channel
# ids (strings) and sets eventSink on a string: "unrecognized selector", SIGABRT (TestFlight 0.1.3 build 1173).
# Now it walks the dictionary's values. Run in app/ after `flutter pub get`. If flutter_webrtc's code has changed
# (e.g. fixed upstream), it says so and leaves it as it is.
set -euo pipefail
root=$(python3 -c 'import json,sys,urllib.parse as u
for p in json.load(open(".dart_tool/package_config.json"))["packages"]:
    if p["name"]=="flutter_webrtc": print(u.unquote(u.urlparse(p["rootUri"]).path))')
bad='for (RTCDataChannel* dataChannel in peerConnection.dataChannels) {'
good='for (RTCDataChannel* dataChannel in peerConnection.dataChannels.allValues) {'
patched=0
for f in "$root/ios/flutter_webrtc/Sources/flutter_webrtc/FlutterWebRTCPlugin.m" "$root/common/darwin/Classes/FlutterWebRTCPlugin.m"; do
  [ -f "$f" ] || continue
  if grep -qF "$bad" "$f"; then
    BAD="$bad" GOOD="$good" perl -0pi -e 's/\Q$ENV{BAD}\E/$ENV{GOOD}/g' "$f"
    echo "Patched $f"
    patched=1
  elif grep -qF "$good" "$f"; then
    patched=1
  fi
done
if [ "$patched" = 0 ]; then
  echo "::warning::flutter_webrtc's detachFromEngineForRegistrar has changed: not patched (check it's fixed upstream)."
fi

# Check packet boundaries against Apple's CFNetwork on the iOS build host, and whether decoding a shared screen's frames
# without converting their colours gives the same picture. If it doesn't, they're decoded as before, with a warning.
light=
if [ "$(uname -s)" = Darwin ]; then
  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  xcrun --sdk macosx clang ios/BroadcastSupport/frame_reader_test.c \
    -framework CoreFoundation -framework CFNetwork -o "$temp/frame-test"
  "$temp/frame-test"
  if xcrun --sdk macosx clang -fobjc-arc ios/BroadcastSupport/frame_image_test.m \
      -framework Foundation -framework CoreGraphics -framework CoreImage -framework CoreVideo -framework ImageIO \
      -o "$temp/image-test" && "$temp/image-test"; then
    light=--light
  else
    echo "::warning::iPhone screen sharing keeps the slower picture decoding: frame_image_test.m didn't pass on this Mac."
  fi
fi

# Apply the broadcast reader fix for both CocoaPods and Swift Package Manager.
test -n "$root"
python3 ios/BroadcastSupport/patch_frame_reader.py "$root" $light
