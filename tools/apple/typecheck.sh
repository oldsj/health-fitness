#!/bin/sh
# Type-checks the apps without Xcode. The macOS SDK also holds the iOS-style (Mac Catalyst)
# versions of UIKit, SwiftUI, HealthKit, WorkoutKit and WatchConnectivity, so:
#   - phone code is checked as iOS code, on Catalyst;
#   - watch code is checked the same way, with stubs for WatchKit. Code in `#if os(watchOS)`
#     is skipped, and anything that only watchOS lacks is not noticed;
#   - Handoff.swift is checked against macOS, where openInWorkoutApp() is declared.
# In the 27 SDK `@State` is a macro whose plugin comes only with Xcode, so the check runs on a
# copy that uses the older property wrapper instead.
# It proves types, not behavior. Only an Xcode build compiles for iOS and watchOS.
set -eu
cd "$(dirname "$0")/../../apple"

sdk=$(xcrun --sdk macosx --show-sdk-path)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

cp -R RunPlan/Sources/RunPlan "$out/RunPlan"
mkdir "$out/Probe"
cp -R Probe/Shared Probe/Phone Probe/Watch Probe/Logic/Sources/ProbeLogic Probe/Logic/Sources/LiftFilm "$out/Probe"
cp ../tools/apple/stubs/*.swift "$out"
find "$out/Probe" -name "*.swift" -exec sed -i "" "s/@State /@StateWrapper /" {} +

check() {
  platform=$1
  shift
  case $platform in
    catalyst) set -- -target arm64-apple-ios27.0-macabi -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" "$@" ;;
    macos) set -- -target arm64-apple-macos27.0 "$@" ;;
  esac
  swiftc -sdk "$sdk" -swift-version 6 -warnings-as-errors -parse-as-library -j 2 -I "$out/$platform" "$@"
}

module() {
  platform=$1 name=$2
  shift 2
  mkdir -p "$out/$platform"
  check "$platform" -emit-module -module-name "$name" -emit-module-path "$out/$platform/$name.swiftmodule" "$@"
}

cd "$out"
for platform in catalyst macos; do
  module "$platform" RunPlan RunPlan/*.swift
done
module catalyst ProbeLogic Probe/ProbeLogic/*.swift
module catalyst LiftFilm Probe/LiftFilm/*.swift
module catalyst WatchKit WatchKit.swift

check catalyst -typecheck -module-name Probe Probe/Shared/*.swift Probe/Phone/*.swift StateWrapper.swift
check macos -typecheck -module-name Handoff Probe/Watch/Handoff.swift
cp Handoff.swift Probe/Watch/Handoff.swift
check catalyst -typecheck -module-name ProbeWatch Probe/Shared/*.swift Probe/Watch/*.swift StateWrapper.swift
