#!/bin/sh
# Builds an app and its watch app for TestFlight. Called by `make testflight` and
# `make testflight-archive`. IDs come from Local.xcconfig, and none is printed.
#   testflight.sh archive probe|app   build and check the archive. Sends nothing, takes any IDs
#   testflight.sh upload probe|app    the same, then sign in Apple's cloud and upload
#   testflight.sh send probe|app      sign and upload the archive that is already built
#
# With an App Store Connect API key, signing and uploading need no login, login keychain or unlocked
# screen. docs/architecture.md says where the key goes. Without one, Xcode's own account is used.
#
# Xcode builds the archive unsigned, because signing it needs a development profile, and Apple makes
# none for a team without a registered device. The export reads the entitlements from the signature,
# so this script then adds one that holds them and names nobody ("ad hoc"). The export signs it all
# again for the App Store, which needs no device. For an archive that wasn't signed automatically,
# Xcode doesn't register or change an app ID, so the IDs must exist first.
set -eu
cd "$(dirname "$0")/../../apple"
# Apple's rsync first. The export copies files with it, and it starts a second one from the PATH. If that
# is Homebrew's, the export ends with "Copy failed".
PATH=/usr/bin:/bin:$PATH
export PATH

usage() {
  echo "usage: testflight.sh archive|upload|send probe|app" >&2
  exit 2
}
stop() {
  echo "$1" >&2
  exit 1
}

action=${1:-}
case $action in archive | upload | send) ;; *) usage ;; esac
case ${2:-} in
  probe) scheme=Probe watch=ProbeWatch ;;
  app) scheme=App watch=WatchApp ;;
  *) usage ;;
esac

if [ "$action" = upload ]; then
  [ -z "$(git status --porcelain)" ] || stop "There are uncommitted changes. Commit or remove them first."
  git fetch --quiet origin main || stop "Can't reach GitHub to see what is on main."
  git merge-base --is-ancestor HEAD origin/main || stop "This commit isn't on main. Merge it first."
fi

# The key, checked before a long build. Its two IDs are read as text, never run, and never printed.
keys=${ASC_KEY_DIR:-$HOME/.appstoreconnect/private_keys}
ids=${ASC_ENV_FILE:-$HOME/.config/health-fitness/app-store-connect.env}
key_id='' issuer='' key_file=''
if [ "$action" != archive ] && [ -f "$ids" ]; then
  from_ids() { sed -n "s/^$1=//p" "$ids" | head -1 | tr -d "\"' \r"; }
  key_id=$(from_ids ASC_KEY_ID)
  issuer=$(from_ids ASC_ISSUER_ID)
  case $key_id in "" | *[!A-Z0-9]*) stop "ASC_KEY_ID is missing or wrong in app-store-connect.env." ;; esac
  case $issuer in "" | *[!0-9a-fA-F-]*) stop "ASC_ISSUER_ID is missing or wrong in app-store-connect.env." ;; esac
  key_file=$keys/AuthKey_$key_id.p8
  [ -f "$key_file" ] || stop "The key file for ASC_KEY_ID isn't in the private_keys folder."
  [ "$(stat -f %Lp "$key_file")" = 600 ] || stop "Other users may read the key file. Set its mode to 600."
  [ "$(stat -f %Lp "$keys")" = 700 ] || stop "Other users may open the private_keys folder. Set its mode to 700."
fi

xcodebuild -version >/dev/null 2>&1 || stop "Xcode isn't ready. Install it, open it once, and accept the license."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Xcode reads the settings, so includes and overrides count as they do in the build.
xcodebuild -project App.xcodeproj -target "$scheme" -configuration Release -showBuildSettings \
  >"$work/settings" 2>"$work/log" || stop "Xcode can't read the project. Run \`make project\`."
setting() { sed -n "s/^ *$1 = //p" "$work/settings" | head -1; }
team=$(setting DEVELOPMENT_TEAM)
prefix=$(setting BUNDLE_ID_PREFIX)
id=$(setting PRODUCT_BUNDLE_IDENTIFIER)

if [ "$action" != archive ]; then
  case $team in "" | TEAMID) stop "The team is missing. Put it in apple/Config/Local.xcconfig." ;; esac
  case $prefix in "" | com.example*) stop "The bundle ID prefix is missing. Put it in apple/Config/Local.xcconfig." ;; esac
  case $id in "$prefix".*) ;; *) stop "The bundle ID doesn't start with the prefix in Local.xcconfig." ;; esac
fi

# Runs xcodebuild and shows its output only if it fails, with the real IDs taken out.
quietly() {
  if ! "$@" >"$work/log" 2>&1; then
    grep -E 'error|ITMS|FAILED' "$work/log" | sort -u |
      sed -e "s/${key_id:-no key}/KEYID/g" -e "s/${issuer:-no key}/ISSUERID/g" -e "s/$team/TEAMID/g" -e "s/$(printf %s "$prefix" | sed 's/\./\\./g')/com.example/g" >&2
    return 1
  fi
}

archive=DerivedData/TestFlight/$scheme.xcarchive
commit=DerivedData/TestFlight/$scheme.commit
app=$archive/Products/Applications/$scheme.app

# Adds the entitlements, then checks what App Store Connect would refuse, or what would be missing on
# the phone without a word.
finish() {
  name=$1 bundle=$2
  [ -d "$bundle" ] || stop "$name isn't in the archive."
  key() { plutil -extract "$1" raw "$bundle/Info.plist" 2>/dev/null || true; }
  [ "$(key CFBundleVersion)" = "$build" ] || stop "$name has another build number."
  [ -n "$(key CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName)" ] || stop "$name has no icon."
  [ "$(key ITSAppUsesNonExemptEncryption)" = false ] || stop "$name doesn't answer the encryption question."

  file=$(xcodebuild -project App.xcodeproj -target "$name" -configuration Release -showBuildSettings 2>/dev/null |
    sed -n 's/^ *CODE_SIGN_ENTITLEMENTS = //p')
  if [ -z "$file" ]; then
    codesign --force --sign - "$bundle" 2>"$work/log" || stop "$name can't be signed."
    return
  fi
  # shellcheck disable=SC2016
  if grep -q '\$(' "$file"; then stop "$file holds a build setting. Fill it in here before signing."; fi
  # Apple wants both texts, also from an app that only reads.
  if grep -q 'developer\.healthkit' "$file"; then
    for text in NSHealthShareUsageDescription NSHealthUpdateUsageDescription; do
      [ -n "$(key $text)" ] || stop "$name uses Health and has no $text."
    done
  fi
  codesign --force --sign - --entitlements "$file" --generate-entitlement-der "$bundle" 2>"$work/log" ||
    stop "$name can't be signed."
}

if [ "$action" = send ]; then
  [ -f "$commit" ] || stop "There is no archive that was built from a commit."
  git fetch --quiet origin main || stop "Can't reach GitHub to see what is on main."
  git merge-base --is-ancestor "$(cat "$commit")" origin/main || stop "The archive wasn't built from main."
  codesign --verify --deep --strict "$app" 2>"$work/log" || stop "The signature is broken."
  build=$(plutil -extract CFBundleVersion raw "$app/Info.plist")
else
  # The date and time in UTC. It always goes up, and the app counts the days left from it.
  build=$(date -u +%Y%m%d%H%M)
  rm -rf "$archive" "$commit"
  # What it is built from, for `send`. Nothing if there are uncommitted changes.
  from=''
  [ -n "$(git status --porcelain)" ] || from=$(git rev-parse HEAD)
  echo "Building $scheme, build $build"
  quietly xcodebuild archive -project App.xcodeproj -scheme "$scheme" -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath DerivedData -archivePath "$archive" \
    -jobs "${XCODE_JOBS:-4}" CURRENT_PROJECT_VERSION="$build" \
    CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=NO ||
    stop "The build failed."

  # The watch app first, because the signature of the phone app covers it.
  finish "$watch" "$app/Watch/$watch.app"
  finish "$scheme" "$app"
  codesign --verify --deep --strict "$app" 2>"$work/log" || stop "The signature is broken."
  echo "ok    archive in apple/$archive"
  [ -z "$from" ] || echo "$from" >"$commit"
fi
[ "$action" != archive ] || exit 0

# Only for the owner's own team in TestFlight: this build can't go to outside testers or the store.
options=$work/options.plist
plutil -create xml1 "$options"
plutil -insert method -string app-store-connect "$options"
plutil -insert destination -string upload "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert teamID -string "$team" "$options"
plutil -insert testFlightInternalTestingOnly -bool YES "$options"
plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
echo "Signing and uploading"
set -- -exportArchive -archivePath "$archive" -exportPath "$work/export" \
  -exportOptionsPlist "$options" -allowProvisioningUpdates
[ -z "$key_id" ] || set -- "$@" -authenticationKeyPath "$key_file" -authenticationKeyID "$key_id" \
  -authenticationKeyIssuerID "$issuer"
quietly xcodebuild "$@" ||
  stop "The upload failed. docs/architecture.md lists what must exist first."
echo "ok    uploaded build $build. Apple emails when it is ready in TestFlight."
