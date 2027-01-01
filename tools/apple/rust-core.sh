#!/bin/sh
# Builds core/crates/phone for the iPhone, its simulator and this Mac's tests, and writes its Swift side. Both go into
# apple/BarVideo, and git ignores them. XcodeGen runs this before it makes the project, so every build has them. When
# nothing changed it takes a moment.
set -eu
cd "$(dirname "$0")/../.."

package=$PWD/apple/BarVideo
framework=$package/RustCore.xcframework
swift=$package/Sources/BarVideo/RustCore.swift
stamp=$package/.rust-core

# What the result depends on. If none of it changed, there is nothing to do.
now=$(find core/Cargo.toml core/Cargo.lock core/rust-toolchain.toml core/crates/bar core/crates/phone core/crates/rules \
  core/crates/bindgen tools/apple/rust-core.sh -type f | LC_ALL=C sort | while read -r file; do shasum -a 256 "$file"; done | shasum -a 256)
if [ -d "$framework" ] && [ -f "$swift" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$now" ]; then exit 0; fi
rm -f "$stamp"

# rustup's Rust, which can build for the iPhone, before any other one.
for dir in "$HOME/.cargo/bin" /opt/homebrew/opt/rustup/bin; do
  if [ -x "$dir/rustup" ]; then PATH=$dir:$PATH; fi
done
command -v rustup >/dev/null || { echo "Install rustup first: https://rustup.rs" >&2 && exit 1; }
export IPHONEOS_DEPLOYMENT_TARGET=27.0 MACOSX_DEPLOYMENT_TARGET=27.0
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

cd core
set -- aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin
cargo build --quiet --release --locked --package phone --target "$1" --target "$2" --target "$3"

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
bindgen() {
  cargo run --quiet --locked --package bindgen -- "$@" target/aarch64-apple-darwin/release/libphone.a "$out/$part"
}
part=swift && bindgen --swift-sources
part=headers && bindgen --headers
part=headers && bindgen --modulemap --module-name phoneFFI --modulemap-filename module.modulemap

rm -rf "$framework"
for target; do
  set -- "$@" -library "target/$target/release/libphone.a" -headers "$out/headers"
  shift
done
xcodebuild -create-xcframework "$@" -output "$framework" >/dev/null
{ echo "// swift-format-ignore-file" && cat "$out/swift/phone.swift"; } >"$swift"
echo "$now" >"$stamp"
