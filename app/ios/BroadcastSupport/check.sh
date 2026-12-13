#!/bin/sh
# Run with a clean HaishinKit.swift 1.9.9 checkout as the first argument.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R "$1/Sources" "$work/"
python3 patch.py "$work"
python3 patch.py "$work"
swiftc -frontend -parse ../Broadcast/SampleHandler.swift ../Broadcast/ReplayBuffer.swift ../Runner/AppDelegate.swift ../Runner/ReplayExport.swift ../CallActivity/*.swift "$work/Sources/Extension/VTCompressionSession+Extension.swift" "$work"/Sources/Codec/*.swift "$work"/Sources/RTMP/*.swift
{
  echo 'import Foundation'
  echo 'struct Stamp { var seconds: Double; var isValid = true }'
  echo 'public struct CMSampleBuffer { let presentationTimeStamp, decodeTimeStamp: Stamp }'
  sed -n '/^struct BroadcastCadence {/,/^}/p; /^struct BroadcastBacklog {/,/^}/p; /^struct ScreenMotion {/,/^}/p; /^func compactBroadcast(/,/^}/p' ../Broadcast/SampleHandler.swift
  sed -n '/^struct ReplayWindow {/,/^}/p' ../Broadcast/ReplayBuffer.swift
  cat Meter.swift
  echo 'extension Stamp: Equatable {}'
  sed -n '/    func getCompositionTime/,/^    }/p' "$work/Sources/RTMP/RTMPTimestamp.swift"
  cat Tests.swift
} > "$work/main.swift"
swiftc -module-cache-path "$work/cache" "$work/main.swift" -o "$work/check"
"$work/check"
