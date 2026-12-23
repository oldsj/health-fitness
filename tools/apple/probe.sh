#!/bin/sh
# Builds the test app with real signing, or installs it. Called by `make probe-build`,
# `probe-phone` and `probe-watch`. IDs come from Local.xcconfig and Local.mk, never from here.
set -eu
cd "$(dirname "$0")/../../apple"

app=DerivedData/Build/Products/Debug-iphoneos/Probe.app

need_xcode() {
  if ! xcodebuild -version >/dev/null 2>&1; then
    echo "Xcode isn't ready. Install it, open it once, and accept the license." >&2
    exit 1
  fi
}

install_on() {
  name=$1 id=$2 path=$3
  if [ -z "$id" ]; then
    echo "The ID of the $name is missing in Local.mk. \`xcrun devicectl list devices\` shows it." >&2
    exit 1
  fi
  if [ ! -d "$path" ]; then
    echo "Nothing to install. Run \`make probe-build\` first." >&2
    exit 1
  fi
  xcrun devicectl device install app --device "$id" "$path"
}

need_xcode
case ${1:-} in
  build)
    if ! grep -q '^BUNDLE_ID_PREFIX' Config/Local.xcconfig 2>/dev/null ||
      ! grep -q '^DEVELOPMENT_TEAM' Config/Local.xcconfig ||
      grep -qE '^(BUNDLE_ID_PREFIX *= *com\.example|DEVELOPMENT_TEAM *= *TEAMID) *$' Config/Local.xcconfig; then
      echo "Copy Config/Local.xcconfig.example to Local.xcconfig and put the real team and prefix in it." >&2
      exit 1
    fi
    xcodebuild build -quiet -project App.xcodeproj -scheme Probe -configuration Debug \
      -destination 'generic/platform=iOS' -derivedDataPath DerivedData \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration
    ;;
  phone) install_on phone "${PHONE_ID:-}" "$app" ;;
  watch) install_on watch "${WATCH_ID:-}" "$app/Watch/ProbeWatch.app" ;;
  *)
    echo "usage: probe.sh build|phone|watch" >&2
    exit 2
    ;;
esac
