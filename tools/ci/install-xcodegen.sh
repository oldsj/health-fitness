#!/bin/sh
# Puts a pinned XcodeGen on the PATH of a macOS GitHub runner.
# To update it, change the version and copy the SHA-256 from its release page.
set -eu

version=2.49.1
sum=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b

cd "$RUNNER_TEMP"
curl --fail --silent --show-error --location --retry 3 --output xcodegen.zip \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sum  xcodegen.zip" | shasum -a 256 --check --quiet
unzip -q xcodegen.zip
echo "$RUNNER_TEMP/xcodegen/bin" >>"$GITHUB_PATH"
