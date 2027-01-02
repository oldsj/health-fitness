#!/bin/sh
# Puts the real app on an iPhone and its Apple Watch without TestFlight. Called by `make device-build`
# and `make device-install`. Nothing is uploaded, and no app or data is ever removed.
#   device.sh build     build it, signed for development. Needs no device
#   device.sh install   register what is plugged in, sign for it, install on the phone and then the watch
#
# It is the real app with its real ID, so it goes over the one that is there and keeps its data. With COPY=test it is the
# test copy: another app with its own ID, name, icon and invented data, which leaves the real one and Health alone. IDs
# come from Local.xcconfig and none is printed. The same App Store Connect key as for uploads signs in.
set -eu
cd "$(dirname "$0")/../../apple"
PATH=/usr/bin:/bin:$PATH
export PATH

stop() {
  echo "$1" >&2
  exit 1
}
action=${1:-}
case $action in build | install) ;; *) echo "usage: device.sh build|install" >&2 && exit 2 ;; esac
xcodebuild -version >/dev/null 2>&1 || stop "Xcode isn't ready. Install it, open it once, and accept the license."

keys=${ASC_KEY_DIR:-$HOME/.appstoreconnect/private_keys}
ids=${ASC_ENV_FILE:-$HOME/.config/health-fitness/app-store-connect.env}
[ -f "$ids" ] || stop "The App Store Connect key isn't set up. docs/architecture.md says how."
from_ids() { sed -n "s/^$1=//p" "$ids" | head -1 | tr -d "\"' \r"; }
key_id=$(from_ids ASC_KEY_ID)
issuer=$(from_ids ASC_ISSUER_ID)
case $key_id in "" | *[!A-Z0-9]*) stop "ASC_KEY_ID is missing or wrong in app-store-connect.env." ;; esac
case $issuer in "" | *[!0-9a-fA-F-]*) stop "ASC_ISSUER_ID is missing or wrong in app-store-connect.env." ;; esac
key_file=$keys/AuthKey_$key_id.p8
[ -f "$key_file" ] || stop "The key file for ASC_KEY_ID isn't in the private_keys folder."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The test copy is as fast as the real app, or its rules would take seconds on a phone.
case ${COPY:-} in
'') kind=Release data=DerivedData/Device fast='' ;;
test) kind=Debug data=DerivedData/DeviceTest fast='SWIFT_OPTIMIZATION_LEVEL=-O ENABLE_DEBUG_DYLIB=NO ENABLE_TESTABILITY=NO' ;;
*) stop "COPY is test, or left out for the real app." ;;
esac
app=$data/Build/Products/$kind-iphoneos/App.app
number=$data/build-number

xcodebuild -project App.xcodeproj -target App -configuration "$kind" -showBuildSettings \
  >"$work/settings" 2>"$work/log" || stop "Xcode can't read the project. Run \`make project\`."
setting() { sed -n "s/^ *$1 = //p" "$work/settings" | head -1; }
team=$(setting DEVELOPMENT_TEAM)
prefix=$(setting BUNDLE_ID_PREFIX)
id=$(setting PRODUCT_BUNDLE_IDENTIFIER)
case $team in "" | TEAMID) stop "The team is missing. Put it in apple/Config/Local.xcconfig." ;; esac
case $prefix in "" | com.example*) stop "The bundle ID prefix is missing. Put it in apple/Config/Local.xcconfig." ;; esac

# Takes the real IDs out of what a tool says.
clean() {
  sed -E -e "s/$key_id/KEYID/g" -e "s/$issuer/ISSUERID/g" -e "s/$team/TEAMID/g" \
    -e "s/$(printf %s "$prefix" | sed 's/\./\\./g')/com.example/g" \
    -e 's/[0-9A-F]{8}-([0-9A-F]{16}|[0-9A-F]{4}-[0-9A-F-]{22})/DEVICE/g'
}

# Builds and signs for one destination. Xcode registers that device with the team if it is new.
sign_for() {
  # shellcheck disable=SC2086 # Several settings, or none.
  if ! xcodebuild build -project App.xcodeproj -scheme "$1" -configuration "$kind" -destination "$2" $fast \
    -derivedDataPath "$data" -jobs "${XCODE_JOBS:-4}" CURRENT_PROJECT_VERSION="$(cat "$number")" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration -authenticationKeyPath "$key_file" \
    -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer" >"$work/log" 2>&1; then
    grep -E 'error|FAILED' "$work/log" | sort -u | clean >&2
    return 1
  fi
}

if [ "$action" = build ]; then
  mkdir -p "$data"
  date -u +%Y%m%d%H%M >"$number"
  echo "Building the app, build $(cat "$number")"
  sign_for App 'generic/platform=iOS' || stop "The build failed."
  codesign --verify --deep --strict "$app" 2>/dev/null || stop "The signature is broken."
  echo "ok    ready to install"
  exit 0
fi

if [ ! -d "$app" ] || [ ! -f "$number" ]; then stop "Nothing to install yet. Run \`make device-build\` first."; fi

# "udid state developer-mode model" of each real device of a platform that this Mac knows.
devices() {
  xcrun devicectl list devices --quiet --json-output "$work/devices.json" >/dev/null 2>&1 || return 0
  python3 - "$work/devices.json" "$1" <<'PY'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, link, about = d.get("hardwareProperties", {}), d.get("connectionProperties", {}), d.get("deviceProperties", {})
    if hardware.get("reality") == "physical" and hardware.get("platform") == sys.argv[2] and hardware.get("udid"):
        if sys.argv[2] == "iOS" and hardware.get("deviceType") != "iPhone":
            continue
        print(hardware["udid"], link.get("pairingState", "unknown"), about.get("developerModeStatus", "unknown"),
              hardware.get("marketingName", "device"))
PY
}

# Waits until exactly one device is paired and in Developer Mode, and says once what is missing.
wait_for() {
  platform=$1 tries=$2 said=''
  while [ "$tries" -gt 0 ]; do
    devices "$platform" >"$work/found"
    count=$(grep -c . "$work/found" || true)
    udid='' paired='' mode='' model=''
    if [ "$count" -gt 1 ]; then
      say="More than one is known to this Mac. Unpair the others in Device Hub."
    elif [ "$count" = 0 ]; then
      say="Not seen yet. Unlock it and connect it, or pair it in Device Hub."
    else
      read -r udid paired mode model <"$work/found"
      if [ "$paired" != paired ]; then
        say="Tap Trust on it."
        xcrun devicectl manage pair --device "$udid" --timeout 60 >/dev/null 2>&1 || true
      elif [ "$mode" = disabled ]; then
        say="Turn on Developer Mode: Settings, Privacy & Security. It restarts."
      else
        return 0
      fi
    fi
    [ "$say" = "$said" ] || echo "wait  $platform: $say"
    said=$say tries=$((tries - 1))
    sleep 5
  done
  return 1
}

# The profile inside an app has to name the device, or the install is refused.
covers() {
  security cms -D -i "$1/embedded.mobileprovision" 2>/dev/null | grep -q "$2"
}

put() {
  xcrun devicectl device install app --device "$1" --timeout 300 "$2" >"$work/log" 2>&1 && return 0
  tail -12 "$work/log" | clean >&2
  return 1
}

wait_for iOS 120 || stop "No iPhone was ready after 10 minutes. Nothing was changed. Run it again."
phone=$udid
echo "ok    $model"
xcrun devicectl device info apps --device "$phone" --include-all-apps --bundle-id "$id" --quiet \
  --json-output "$work/apps.json" >/dev/null 2>&1 || stop "Can't read which apps are on the phone. Unlock it and run this again."
if grep -q '"bundleIdentifier"' "$work/apps.json"; then
  echo "ok    the app is there already, and this goes over it"
else
  echo "note  the app isn't on this phone yet, so this is a first install"
fi

# Before anything is signed, so one signature covers both. The phone doesn't wait for a watch that won't come.
watch=''
if wait_for watchOS "${WATCH_TRIES:-60}"; then
  watch=$udid
  echo "ok    $model"
  sign_for WatchApp "id=$watch" || stop "The watch app couldn't be signed for this watch. Nothing was installed."
else
  echo "note  no watch is ready, so only the phone is done now. Run this again for the watch."
fi
sign_for App "id=$phone" || stop "The app couldn't be signed for this phone. Nothing was installed."
covers "$app" "$phone" || stop "Apple's profile doesn't name this phone yet. Nothing was installed. Run it again in a few minutes."

put "$phone" "$app" || stop "The phone refused the app. The old one is still there."
echo "ok    installed on the phone, build $(cat "$number")"
[ -n "$watch" ] || exit 0

inside=$app/Watch/WatchApp.app
covers "$inside" "$watch" || stop "Apple's profile doesn't name this watch yet. Run it again in a few minutes."
put "$watch" "$inside" ||
  stop "The watch refused the app. Try the Watch app on the phone: scroll down to it and tap Install."
echo "ok    installed on the watch"
